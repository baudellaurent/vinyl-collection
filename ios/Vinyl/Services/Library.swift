import Foundation

/// Collection actions shared by every screen that can add a record.
@MainActor
enum Library {
    /// Add a Discogs release, then fill its master id (used to spot the same
    /// album in another pressing) and original year in the background.
    @discardableResult
    static func add(_ release: Release, barcode: String? = nil, to store: CollectionStore) throws -> Vinyl {
        let vinyl = try store.add(release.makeVinyl(barcode: barcode))
        if vinyl.masterID == nil || vinyl.originalYear == nil, let discogsID = vinyl.discogsID {
            Task {
                guard let details = try? await APIClient.shared.details(id: discogsID, type: release.type, title: vinyl.title),
                      var current = store.vinyl(id: vinyl.id) else { return }
                Enrichment.apply(details, to: &current)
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
