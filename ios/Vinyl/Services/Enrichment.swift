import Foundation

/// Fills in, in the background, what Discogs knows and the collection lacks:
/// the album's original year (for the "Année originale" sort), and the cover,
/// genre and master id of records imported from a Discogs CSV file.
/// One album every few seconds, to stay well within Discogs' rate limit.
@MainActor
enum Enrichment {
    private static let skippedKey = "enrichmentSkipped"
    private static let pause: Duration = .seconds(4)

    static func run(store: CollectionStore) async {
        var skipped = Set(UserDefaults.standard.stringArray(forKey: skippedKey) ?? [])
        try? await Task.sleep(for: .seconds(5))
        while !Task.isCancelled {
            guard let vinyl = store.vinyls.first(where: {
                $0.originalYear == nil && $0.discogsID != nil && !skipped.contains($0.id)
            }), let discogsID = vinyl.discogsID else { return }

            do {
                let details = try await APIClient.shared.details(id: discogsID, type: nil, title: vinyl.title)
                if var current = store.vinyl(id: vinyl.id) {
                    apply(details, to: &current)
                    if current.originalYear == nil { skipped.insert(vinyl.id) }
                    store.update(current)
                }
            } catch APIError.server(429, _) {
                try? await Task.sleep(for: .seconds(60))
                continue
            } catch APIError.server(let status, _) where status == 404 || status == 400 {
                skipped.insert(vinyl.id)
            } catch {
                return // offline, signed out, server down: try again next launch
            }
            UserDefaults.standard.set(Array(skipped), forKey: skippedKey)
            try? await Task.sleep(for: pause)
        }
    }

    /// Copy what the vinyl is missing from Discogs' details.
    static func apply(_ details: ReleaseDetails, to vinyl: inout Vinyl) {
        vinyl.originalYear = details.originalYear ?? vinyl.year ?? details.year
        if vinyl.year == nil { vinyl.year = details.year }
        if vinyl.masterID == nil { vinyl.masterID = details.masterID }
        if vinyl.coverURL == nil { vinyl.coverURL = details.coverURL }
        if vinyl.genre == nil { vinyl.genre = details.genre }
    }
}
