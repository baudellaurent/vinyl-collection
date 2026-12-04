import Foundation

/// Collection actions shared by every screen that can add a record.
@MainActor
enum Library {
    /// Add a Discogs release, then fill its master id in the background
    /// (used to spot the same album in another pressing).
    @discardableResult
    static func add(_ release: Release, barcode: String? = nil, to store: CollectionStore) throws -> Vinyl {
        let vinyl = try store.add(release.makeVinyl(barcode: barcode))
        if vinyl.masterID == nil, let discogsID = vinyl.discogsID {
            Task {
                guard let masterID = try? await APIClient.shared.masterID(releaseID: discogsID),
                      var current = store.vinyl(id: vinyl.id) else { return }
                current.masterID = masterID
                store.update(current)
            }
        }
        return vinyl
    }
}

/// Navigation to an artist's ranked discography.
struct ArtistRoute: Hashable {
    let name: String
}
