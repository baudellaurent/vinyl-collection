import CloudKit
import Observation
import UIKit

/// Sharing the collection with family and friends through iCloud.
///
/// The whole "Collection" zone is shared (zone-wide CKShare): the vinyls and
/// the wishlist. Per person, the owner chooses in Apple's sheet: view only
/// (handy for gift ideas) or edit, for a household sharing one collection
/// (co-owner: they can make it their working collection). People invited open
/// the link on their iPhone, Vinyl accepts it and shows the collection in
/// Réglages → Collections partagées avec moi. Nothing goes through the VPS.
@MainActor
enum CollectionSharing {
    private static let delegate = SharingDelegate()

    static var container: CKContainer { CKContainer(identifier: AppConfig.cloudKitContainer) }

    /// The share of the collection zone, created on first use.
    static func share() async throws -> CKShare {
        let database = container.privateCloudDatabase
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: Vinyl.zoneID)
        do {
            if let existing = try await database.record(for: shareID) as? CKShare { return existing }
        } catch let error as CKError where error.code == .unknownItem {
            // not shared yet
        }
        let share = CKShare(recordZoneID: Vinyl.zoneID)
        share[CKShare.SystemFieldKey.title] = "Ma collection de vinyles" as CKRecordValue
        share.publicPermission = .none
        // A refused save is reported per record, not thrown: surface it, or
        // Apple's sheet opens on an unsaved share and only says no link could be made.
        let (saved, _) = try await database.modifyRecords(saving: [share], deleting: [])
        switch saved[share.recordID] {
        case .success(let record)?:
            return record as? CKShare ?? share
        case .failure(let error)?:
            throw error
        case nil:
            throw CKError(.internalError)
        }
    }

    /// Apple's sharing sheet: invite people, see who joined, stop sharing.
    static func present(_ share: CKShare) {
        guard share.url != nil else { return }
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowReadOnly, .allowReadWrite, .allowPrivate]
        controller.delegate = delegate
        topViewController()?.present(controller, animated: true)
    }

    static func message(for error: Error) -> String {
        guard let ck = error as? CKError else { return error.localizedDescription }
        switch ck.code {
        case .notAuthenticated: return "Connecte-toi à iCloud dans les Réglages de l’iPhone."
        case .networkFailure, .networkUnavailable: return "Pas de connexion internet."
        case .zoneNotFound: return "Ta collection n’est pas encore dans iCloud : synchronise-la d’abord."
        default:
            // Production schema without the share type (see TESTFLIGHT.md)
            if ck.localizedDescription.localizedCaseInsensitiveContains("cloudkit.share")
                || ck.code == .serverRejectedRequest || ck.code == .invalidArguments {
                return "Le partage n’est pas encore activé dans la base iCloud de l’app. (\(ck.localizedDescription))"
            }
            return ck.localizedDescription
        }
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var controller = scene?.keyWindow?.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        return controller
    }
}

private final class SharingDelegate: NSObject, UICloudSharingControllerDelegate {
    func itemTitle(for csc: UICloudSharingController) -> String? { "Ma collection de vinyles" }

    func itemThumbnailData(for csc: UICloudSharingController) -> Data? {
        UIImage(named: "AppIcon")?.pngData()
    }

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        print("Sharing failed:", error)
    }
}

/// A collection someone shared with this user.
struct SharedCollection: Identifiable, Hashable {
    var id: String { zoneID.ownerName + "/" + zoneID.zoneName }
    var zoneID: CKRecordZone.ID
    var ownerName: String
    var vinyls: [Vinyl]
    var wishes: [Wish]
    /// The owner lets this user edit it (co-owner).
    var canEdit: Bool

    static let unnamedOwner = "Collection partagée"

    /// Label in the collection picker.
    var menuTitle: String {
        ownerName == Self.unnamedOwner ? "Collection commune" : "Collection de \(ownerName)"
    }

    var asActive: ActiveSharedCollection {
        ActiveSharedCollection(ownerName: zoneID.ownerName, displayName: ownerName)
    }
}

/// Collections shared with this user (iCloud shared database), read-only.
@MainActor
@Observable
final class SharedCollections {
    static let shared = SharedCollections()

    private(set) var collections: [SharedCollection] = []
    private(set) var isLoading = false
    var errorMessage: String?
    /// Set when an invitation was just accepted, to greet the user.
    var justAccepted: String?
    /// The invitation lets the user edit the collection (co-owner).
    var justAcceptedCanEdit = false

    private var database: CKDatabase { CollectionSharing.container.sharedCloudDatabase }

    func collection(id: String) -> SharedCollection? { collections.first { $0.id == id } }

    /// Called when the user opens an invitation link.
    func accept(_ metadata: CKShare.Metadata) async {
        do {
            _ = try await CKContainer(identifier: metadata.containerIdentifier).accept(metadata)
            justAcceptedCanEdit = metadata.participantPermission == .readWrite
            let owner = Self.name(of: metadata.ownerIdentity) ?? Self.name(of: metadata.share.owner.userIdentity)
            if let owner { Self.knownOwnerNames[metadata.share.recordID.zoneID.ownerName] = owner }
            justAccepted = owner ?? "Un proche"
            await refresh()
        } catch {
            errorMessage = CollectionSharing.message(for: error)
        }
    }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            var result: [SharedCollection] = []
            for zone in try await database.allRecordZones() {
                result.append(try await load(zone.zoneID))
            }
            collections = result.sorted { $0.ownerName.localizedStandardCompare($1.ownerName) == .orderedAscending }
            errorMessage = nil
        } catch {
            errorMessage = CollectionSharing.message(for: error)
        }
    }

    /// Stop seeing a collection (removes this user from the share).
    func leave(_ collection: SharedCollection) async {
        do {
            try await database.deleteRecordZone(withID: collection.zoneID)
            collections.removeAll { $0.id == collection.id }
        } catch {
            errorMessage = CollectionSharing.message(for: error)
        }
    }

    private func load(_ zoneID: CKRecordZone.ID) async throws -> SharedCollection {
        var records: [CKRecord] = []
        var token: CKServerChangeToken?
        var more = true
        while more {
            let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            for case .success(let modification) in changes.modificationResultsByID.values {
                records.append(modification.record)
            }
            token = changes.changeToken
            more = changes.moreComing
        }
        let share = records.lazy.compactMap { $0 as? CKShare }.first
        let owner = share.flatMap { Self.name(of: $0.owner.userIdentity) }
            ?? Self.knownOwnerNames[zoneID.ownerName] ?? SharedCollection.unnamedOwner
        let vinyls = records.compactMap(Vinyl.init(record:)).sorted {
            let order = $0.artist.localizedStandardCompare($1.artist)
            return order != .orderedSame ? order == .orderedAscending : ($0.sortYear ?? 9999) < ($1.sortYear ?? 9999)
        }
        let wishes = records.compactMap(Wish.init(record:)).sorted { $0.addedAt > $1.addedAt }
        let canEdit = share?.currentUserParticipant?.permission == .readWrite
        return SharedCollection(zoneID: zoneID, ownerName: owner, vinyls: vinyls, wishes: wishes, canEdit: canEdit)
    }

    /// Owner names seen when accepting invitations: the shared database
    /// does not always give them back afterwards.
    private static var knownOwnerNames: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "sharedOwnerNames") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "sharedOwnerNames") }
    }

    private static func name(of identity: CKUserIdentity) -> String? {
        guard let components = identity.nameComponents else { return nil }
        let name = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
        return name.isEmpty ? nil : name
    }
}

// MARK: - Accepting invitations

/// Opening an iCloud invitation link delivers it to the scene delegate.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata { accept(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        accept(metadata)
    }

    private func accept(_ metadata: CKShare.Metadata) {
        Task { @MainActor in await SharedCollections.shared.accept(metadata) }
    }
}
