import CloudKit
import Foundation
import Observation

enum CollectionError: LocalizedError {
    case duplicate(Vinyl)
    case missingFields

    var errorDescription: String? {
        switch self {
        case .duplicate: return "Ce vinyle est déjà dans ta collection."
        case .missingFields: return "Titre et artiste sont obligatoires."
        }
    }
}

enum SyncStatus: Equatable {
    case localOnly          // discovery mode: nothing leaves the device
    case idle
    case syncing
    case synced(Date)
    case unavailable(String) // iCloud off, not signed in…
    case failed(String)

    var label: String {
        switch self {
        case .localOnly: return "Sur cet appareil uniquement"
        case .idle: return "iCloud"
        case .syncing: return "Synchronisation…"
        case .synced: return "Synchronisé avec iCloud"
        case .unavailable(let reason): return reason
        case .failed(let reason): return reason
        }
    }

    var systemImage: String {
        switch self {
        case .localOnly: return "iphone"
        case .idle, .synced: return "checkmark.icloud"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .unavailable, .failed: return "exclamationmark.icloud"
        }
    }
}

/// A collection someone shared with the user that they may edit, used as
/// their working collection (co-owner). The records stay in the owner's iCloud.
struct ActiveSharedCollection: Codable, Equatable {
    /// iCloud name of the owner, which identifies their zone.
    var ownerName: String
    var displayName: String

    var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: Vinyl.zoneID.zoneName, ownerName: ownerName) }
    /// The owner's name is known (iCloud does not always give it).
    var isNamed: Bool { displayName != SharedCollection.unnamedOwner }
}

/// The collection on this device: a local copy, kept in sync with iCloud for
/// Apple accounts. Views read `vinyls`; every change is saved locally first,
/// then sent to iCloud by `CloudSync`. It is the user's own collection, or a
/// shared one they co-own (`activeShared`): scanning, adding, the wishlist all
/// go to that one.
@MainActor
@Observable
final class CollectionStore {
    private(set) var vinyls: [Vinyl] = []
    private(set) var wishes: [Wish] = []
    private(set) var syncStatus: SyncStatus = .localOnly
    private(set) var isLoaded = false
    /// nil: the user's own collection.
    private(set) var activeShared: ActiveSharedCollection?

    @ObservationIgnored private var byID: [String: Vinyl] = [:]
    @ObservationIgnored private var wishByID: [String: Wish] = [:]
    @ObservationIgnored private var cloud: CloudSync?
    @ObservationIgnored private var directory: URL?
    @ObservationIgnored private var scopeDirectory: URL?
    @ObservationIgnored private var scope: AuthManager.Mode?
    /// Called after each save (widget snapshot).
    @ObservationIgnored var onPersist: (([Vinyl]) -> Void)?

    // MARK: Lifecycle

    /// Open the collection for a session. `scope` separates the iCloud copy
    /// from the discovery-mode one.
    func activate(scope: AuthManager.Mode) {
        deactivate()
        self.scope = scope
        scopeDirectory = Self.baseDirectory.appendingPathComponent(scope.rawValue, isDirectory: true)
        activeShared = scope == .apple ? Self.storedActiveShared() : nil
        open()
    }

    /// Work on a shared collection the user may edit, or on their own (nil).
    func use(_ shared: ActiveSharedCollection?) {
        guard scope == .apple, shared?.ownerName != activeShared?.ownerName else { return }
        closeCollection()
        activeShared = shared
        Self.storeActiveShared(shared)
        open()
    }

    /// The shared collection in use is no longer reachable (sharing stopped,
    /// or the user left it): back to their own collection.
    func sharedCollectionGone() {
        guard let gone = activeShared else { return }
        let stale = directory
        // Called from inside the sync engine's callback: let it return before
        // that engine is released.
        Task { @MainActor in
            guard self.activeShared?.ownerName == gone.ownerName else { return }
            self.use(nil)
            if let stale { try? FileManager.default.removeItem(at: stale) }
            self.syncStatus = .failed(gone.isNamed
                ? "La collection de \(gone.displayName) n’est plus partagée avec toi."
                : "La collection commune n’est plus partagée avec toi.")
        }
    }

    /// Copy someone's collection into the user's own (a snapshot: later
    /// changes on either side are not carried over). Only while the user's
    /// own collection is the one in use.
    func copyToOwnCollection(_ list: [Vinyl]) -> (imported: Int, skipped: Int)? {
        guard activeShared == nil else { return nil }
        return importVinyls(list.map { vinyl in
            var copy = vinyl
            copy.systemFields = nil // a new record in the user's own zone
            return copy
        })
    }

    private func open() {
        guard let scope, let scopeDirectory else { return }
        var dir = scopeDirectory
        if let activeShared {
            let safe = activeShared.ownerName.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
            dir = dir.appendingPathComponent("shared", isDirectory: true).appendingPathComponent(safe, isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directory = dir
        load()
        isLoaded = true
        switch scope {
        case .guest:
            syncStatus = .localOnly
        case .apple:
            syncStatus = .idle
            cloud = CloudSync(containerID: AppConfig.cloudKitContainer, store: self, directory: dir,
                              sharedZone: activeShared?.zoneID)
        }
        onPersist?(vinyls)
    }

    /// Close the session; `wipe` also deletes the local copies (sign out).
    func deactivate(wipe: Bool = false) {
        closeCollection()
        if wipe {
            if let scopeDirectory { try? FileManager.default.removeItem(at: scopeDirectory) }
            Self.storeActiveShared(nil)
        }
        scopeDirectory = nil
        scope = nil
        activeShared = nil
    }

    private func closeCollection() {
        cloud = nil
        directory = nil
        byID = [:]
        wishByID = [:]
        vinyls = []
        wishes = []
        isLoaded = false
    }

    private var zoneID: CKRecordZone.ID { activeShared?.zoneID ?? Vinyl.zoneID }

    private func recordID(_ name: String) -> CKRecord.ID { CKRecord.ID(recordName: name, zoneID: zoneID) }

    func syncNow() async {
        await cloud?.syncNow()
    }

    // MARK: Queries

    func vinyl(id: String) -> Vinyl? { byID[id] }

    /// The owned copy of a Discogs release, matched by release or master id.
    func owned(_ release: Release) -> Vinyl? {
        vinyls.first { v in
            v.discogsID == release.id
                || (v.masterID != nil && (v.masterID == release.id || v.masterID == release.masterID))
        }
    }

    func owned(barcode: String) -> Vinyl? {
        vinyls.first { $0.barcode == barcode }
    }

    var genres: [String] {
        Array(Set(vinyls.compactMap(\.genre))).sorted()
    }

    // MARK: Changes

    @discardableResult
    func add(_ vinyl: Vinyl) throws -> Vinyl {
        guard !vinyl.title.isEmpty, !vinyl.artist.isEmpty else { throw CollectionError.missingFields }
        if let dup = duplicate(of: vinyl) { throw CollectionError.duplicate(dup) }
        upsertLocal(vinyl)
        // Bought it: it leaves the wishlist
        let fulfilled = wishes.filter { $0.matches(vinyl) }
        for wish in fulfilled { wishByID[wish.id] = nil }
        refreshList()
        persist()
        cloud?.enqueueSave([recordID(vinyl.id)])
        if !fulfilled.isEmpty { cloud?.enqueueDelete(fulfilled.map { recordID($0.id) }) }
        return vinyl
    }

    /// Add many vinyls at once (Discogs import). Ones already in the
    /// collection are skipped, so an import can be run again safely.
    func importVinyls(_ list: [Vinyl]) -> (imported: Int, skipped: Int) {
        var added: [Vinyl] = []
        var skipped = 0
        for vinyl in list {
            guard !vinyl.title.isEmpty, !vinyl.artist.isEmpty, duplicate(of: vinyl) == nil,
                  !added.contains(where: { $0.id == vinyl.id }) else {
                skipped += 1
                continue
            }
            byID[vinyl.id] = vinyl
            added.append(vinyl)
        }
        guard !added.isEmpty else { return (0, skipped) }
        let fulfilled = wishes.filter { wish in added.contains { wish.matches($0) } }
        for wish in fulfilled { wishByID[wish.id] = nil }
        refreshList()
        persist()
        cloud?.enqueueSave(added.map { recordID($0.id) })
        if !fulfilled.isEmpty { cloud?.enqueueDelete(fulfilled.map { recordID($0.id) }) }
        return (added.count, skipped)
    }

    /// Add many albums to the wishlist (Discogs wantlist import).
    func importWishes(_ releases: [Release]) -> Int {
        var added: [Wish] = []
        for release in releases where wish(for: release) == nil && owned(release) == nil {
            let wish = Wish(release: release)
            guard wishByID[wish.id] == nil else { continue }
            wishByID[wish.id] = wish
            added.append(wish)
        }
        guard !added.isEmpty else { return 0 }
        refreshList()
        persist()
        cloud?.enqueueSave(added.map { recordID($0.id) })
        return added.count
    }

    // MARK: Wishlist

    func wish(for release: Release) -> Wish? {
        wishes.first { $0.matches(release) }
    }

    func addWish(_ release: Release) {
        guard wish(for: release) == nil, owned(release) == nil else { return }
        let wish = Wish(release: release)
        wishByID[wish.id] = wish
        refreshList()
        persist()
        cloud?.enqueueSave([recordID(wish.id)])
    }

    func removeWish(_ wish: Wish) {
        wishByID[wish.id] = nil
        refreshList()
        persist()
        cloud?.enqueueDelete([recordID(wish.id)])
    }

    func update(_ vinyl: Vinyl) {
        guard byID[vinyl.id] != nil else { return }
        upsertLocal(vinyl)
        persist()
        cloud?.enqueueSave([recordID(vinyl.id)])
    }

    func remove(_ vinyl: Vinyl) {
        byID[vinyl.id] = nil
        refreshList()
        persist()
        cloud?.enqueueDelete([recordID(vinyl.id)])
    }

    private func duplicate(of vinyl: Vinyl) -> Vinyl? {
        if let existing = byID[vinyl.id] { return existing }
        return vinyls.first { v in
            (vinyl.barcode != nil && v.barcode == vinyl.barcode)
                || (vinyl.discogsID != nil && v.discogsID == vinyl.discogsID)
                || (vinyl.masterID != nil && v.masterID == vinyl.masterID)
        }
    }

    // MARK: Called by CloudSync

    func applyRemote(records: [CKRecord], deletions: [String]) {
        for record in records {
            if let vinyl = Vinyl(record: record) {
                byID[vinyl.id] = vinyl
            } else if let wish = Wish(record: record) {
                wishByID[wish.id] = wish
            }
        }
        for name in deletions {
            byID[name] = nil
            wishByID[name] = nil
        }
        refreshList()
        persist()
    }

    func markSaved(_ records: [CKRecord]) {
        for record in records {
            let name = record.recordID.recordName
            let fields = Vinyl.encodeSystemFields(of: record)
            if byID[name] != nil { byID[name]?.systemFields = fields }
            if wishByID[name] != nil { wishByID[name]?.systemFields = fields }
        }
        refreshList()
        persist()
    }

    func clearSystemFields(_ recordName: String) {
        byID[recordName]?.systemFields = nil
        wishByID[recordName]?.systemFields = nil
        persist()
    }

    /// The zone was deleted from iCloud (e.g. "Delete data" in Settings).
    func applyZoneDeleted() {
        byID = [:]
        wishByID = [:]
        refreshList()
        persist()
    }

    /// Another Apple ID signed in on this device: never mix collections.
    func resetAfterAccountChange() {
        byID = [:]
        wishByID = [:]
        refreshList()
        persist()
    }

    func records(for ids: [CKRecord.ID]) -> [CKRecord.ID: CKRecord] {
        var result: [CKRecord.ID: CKRecord] = [:]
        for id in ids {
            if let vinyl = byID[id.recordName] {
                result[id] = vinyl.makeRecord(in: zoneID)
            } else if let wish = wishByID[id.recordName] {
                result[id] = wish.makeRecord(in: zoneID)
            }
        }
        return result
    }

    func setSyncStatus(_ status: SyncStatus) {
        syncStatus = status
    }

    // MARK: Storage

    private func upsertLocal(_ vinyl: Vinyl) {
        byID[vinyl.id] = vinyl
        refreshList()
    }

    private func refreshList() {
        wishes = wishByID.values.sorted { $0.addedAt > $1.addedAt }
        vinyls = byID.values.sorted {
            let order = $0.artist.localizedStandardCompare($1.artist)
            if order != .orderedSame { return order == .orderedAscending }
            return ($0.year ?? 9999) < ($1.year ?? 9999)
        }
    }

    private var fileURL: URL? { directory?.appendingPathComponent("collection.json") }
    private var wishlistURL: URL? { directory?.appendingPathComponent("wishlist.json") }

    private func load() {
        if let wishlistURL, let data = try? Data(contentsOf: wishlistURL),
           let list = try? JSONDecoder().decode([Wish].self, from: data) {
            wishByID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        } else {
            wishByID = [:]
        }
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([Vinyl].self, from: data) else {
            byID = [:]
            refreshList()
            return
        }
        byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        refreshList()
    }

    private func persist() {
        guard let fileURL else { return }
        do {
            let data = try JSONEncoder().encode(Array(byID.values))
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            if let wishlistURL {
                try JSONEncoder().encode(Array(wishByID.values)).write(to: wishlistURL, options: [.atomic, .completeFileProtection])
            }
            onPersist?(vinyls)
        } catch {
            print("Collection save failed:", error)
        }
    }

    /// The saved collection of the current session, read straight from disk
    /// (Siri and Shortcuts run without the app's screens).
    nonisolated static func storedVinyls() -> [Vinyl] {
        guard let raw = UserDefaults.standard.string(forKey: "sessionMode") else { return [] }
        var dir = baseDirectory.appendingPathComponent(raw, isDirectory: true)
        if raw == AuthManager.Mode.apple.rawValue, let shared = storedActiveShared() {
            let safe = shared.ownerName.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
            dir = dir.appendingPathComponent("shared", isDirectory: true).appendingPathComponent(safe, isDirectory: true)
        }
        let url = dir.appendingPathComponent("collection.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Vinyl].self, from: data)) ?? []
    }

    nonisolated private static let activeSharedKey = "activeSharedCollection"

    nonisolated private static func storedActiveShared() -> ActiveSharedCollection? {
        UserDefaults.standard.data(forKey: activeSharedKey)
            .flatMap { try? JSONDecoder().decode(ActiveSharedCollection.self, from: $0) }
    }

    nonisolated private static func storeActiveShared(_ value: ActiveSharedCollection?) {
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: activeSharedKey)
        } else {
            UserDefaults.standard.removeObject(forKey: activeSharedKey)
        }
    }

    nonisolated private static var baseDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Collection", isDirectory: true)
    }
}
