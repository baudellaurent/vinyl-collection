import CloudKit
import Foundation

/// Keeps the local collection in step with iCloud, using CKSyncEngine
/// (fetches, sends, retries and push notifications are handled by the
/// system). The user's own collection lives in their private database, where
/// the website reads and writes the same records; a collection someone shares
/// with them as co-owner lives in their shared database, in the owner's zone.
final class CloudSync: CKSyncEngineDelegate {
    private let container: CKContainer
    /// The zone synced: the user's "Collection" zone, or the owner's when shared.
    private let zoneID: CKRecordZone.ID
    private let isShared: Bool
    /// Set once in init, only read afterwards (on the main actor).
    nonisolated(unsafe) private weak var store: CollectionStore?
    private let stateURL: URL
    private var engine: CKSyncEngine?

    init(containerID: String, store: CollectionStore, directory: URL, sharedZone: CKRecordZone.ID? = nil) {
        container = CKContainer(identifier: containerID)
        self.store = store
        zoneID = sharedZone ?? Vinyl.zoneID
        isShared = sharedZone != nil
        stateURL = directory.appendingPathComponent("sync-state.json")

        var configuration = CKSyncEngine.Configuration(
            database: isShared ? container.sharedCloudDatabase : container.privateCloudDatabase,
            stateSerialization: Self.loadState(from: stateURL),
            delegate: self
        )
        configuration.automaticallySync = true
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        // Idempotent: makes sure the "Collection" zone exists before the first
        // save. A shared zone belongs to its owner: never create it.
        if !isShared {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Vinyl.zoneID))])
        }

        Task {
            // Fetch what is already in iCloud (records added by the website or
            // another device before this one signed in), then send local changes.
            // Done here, never from handleEvent: CKSyncEngine traps if asked to
            // sync from inside one of its own delegate callbacks.
            if await self.checkAccount() { await self.syncNow() }
        }
    }

    func enqueueSave(_ ids: [CKRecord.ID]) {
        engine?.state.add(pendingRecordZoneChanges: ids.map { .saveRecord($0) })
    }

    func enqueueDelete(_ ids: [CKRecord.ID]) {
        engine?.state.add(pendingRecordZoneChanges: ids.map { .deleteRecord($0) })
    }

    func syncNow() async {
        guard let engine else { return }
        await setStatus(.syncing)
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
            await setStatus(.synced(Date()))
        } catch {
            await setStatus(Self.status(for: error))
        }
    }

    // MARK: CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            Self.saveState(update.stateSerialization, to: stateURL)

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                await checkAccount()
            case .signOut, .switchAccounts:
                await store?.resetAfterAccountChange()
                await checkAccount()
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            if changes.deletions.contains(where: { $0.zoneID == zoneID }) {
                // Shared: the owner stopped sharing, or this user left
                if isShared { await store?.sharedCollectionGone() } else { await store?.applyZoneDeleted() }
            }

        case .fetchedRecordZoneChanges(let changes):
            // The shared database holds every collection shared with the user: keep ours
            let records = changes.modifications.map(\.record).filter { $0.recordID.zoneID == zoneID }
            let deletions = changes.deletions.map(\.recordID).filter { $0.zoneID == zoneID }.map(\.recordName)
            await store?.applyRemote(records: records, deletions: deletions)

        case .sentRecordZoneChanges(let sent):
            await store?.markSaved(sent.savedRecords)
            var resend: [CKRecord.ID] = []
            var zoneMissing = false
            for failure in sent.failedRecordSaves {
                let id = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    // Changed elsewhere (web, another device): the iCloud version wins
                    if let server = failure.error.serverRecord {
                        await store?.applyRemote(records: [server], deletions: [])
                    }
                case .zoneNotFound where isShared:
                    await store?.sharedCollectionGone()
                    return
                case .zoneNotFound:
                    zoneMissing = true
                    resend.append(id)
                case .permissionFailure:
                    await setStatus(.failed("Tu peux voir cette collection, mais pas la modifier."))
                case .unknownItem:
                    // Deleted on the server meanwhile: save it again as a new record
                    await store?.clearSystemFields(id.recordName)
                    resend.append(id)
                case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                     .requestRateLimited, .notAuthenticated, .operationCancelled:
                    break // CKSyncEngine retries on its own
                case .quotaExceeded:
                    await setStatus(.failed("Ton stockage iCloud est plein."))
                default:
                    await setStatus(.failed(failure.error.localizedDescription))
                }
            }
            if zoneMissing {
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }
            if !resend.isEmpty {
                syncEngine.state.add(pendingRecordZoneChanges: resend.map { .saveRecord($0) })
            }

        case .willFetchChanges, .willSendChanges:
            await setStatus(.syncing)

        case .didFetchChanges, .didSendChanges:
            await setStatus(.synced(Date()))

        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        let ids: [CKRecord.ID] = pending.compactMap {
            if case .saveRecord(let id) = $0 { return id }
            return nil
        }
        let records = await store?.records(for: ids) ?? [:]
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { records[$0] }
    }

    // MARK: Helpers

    /// Updates the status shown to the user. Returns true when iCloud is usable.
    @discardableResult
    private func checkAccount() async -> Bool {
        do {
            let status = try await container.accountStatus()
            switch status {
            case .available:
                await setStatus(.idle)
                return true
            case .noAccount:
                await setStatus(.unavailable("Connecte-toi à iCloud dans les Réglages de l’iPhone."))
            case .restricted, .temporarilyUnavailable:
                await setStatus(.unavailable("iCloud est momentanément indisponible."))
            case .couldNotDetermine:
                await setStatus(.unavailable("iCloud est injoignable."))
            @unknown default:
                await setStatus(.unavailable("iCloud est injoignable."))
            }
        } catch {
            await setStatus(Self.status(for: error))
        }
        return false
    }

    private func setStatus(_ status: SyncStatus) async {
        await store?.setSyncStatus(status)
    }

    private static func status(for error: Error) -> SyncStatus {
        guard let ck = error as? CKError else { return .failed(error.localizedDescription) }
        switch ck.code {
        case .notAuthenticated: return .unavailable("Connecte-toi à iCloud dans les Réglages de l’iPhone.")
        case .networkFailure, .networkUnavailable: return .unavailable("Hors ligne : les changements partiront plus tard.")
        case .quotaExceeded: return .failed("Ton stockage iCloud est plein.")
        default: return .failed(ck.localizedDescription)
        }
    }

    private static func loadState(from url: URL) -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private static func saveState(_ state: CKSyncEngine.State.Serialization, to url: URL) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
