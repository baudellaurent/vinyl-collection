import AppIntents
import Foundation

/// "Dis Siri, est-ce que j'ai un vinyle dans Vinyl ?"
struct CheckOwnershipIntent: AppIntent {
    static var title: LocalizedStringResource = "Est-ce que j’ai ce vinyle ?"
    static var description = IntentDescription("Cherche un album ou un artiste dans ta collection.")

    @Parameter(title: "Album ou artiste", requestValueDialog: "Quel album ou quel artiste ?")
    var query: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let vinyls = CollectionStore.storedVinyls()
        let byTitle = vinyls.filter { $0.title.localizedStandardContains(term) }
        let byArtist = vinyls.filter { $0.artist.localizedStandardContains(term) }

        if let match = byTitle.first {
            let year = match.year.map { " (\($0))" } ?? ""
            let more = byTitle.count > 1 ? " et \(byTitle.count - 1) autre\(byTitle.count > 2 ? "s" : "") du même nom" : ""
            return .result(dialog: "Oui, tu as \(match.title) de \(match.artist)\(year)\(more).")
        }
        if !byArtist.isEmpty {
            let titles = byArtist.prefix(3).map(\.title).joined(separator: ", ")
            return .result(dialog: "Tu as \(byArtist.count) album\(byArtist.count > 1 ? "s" : "") de \(byArtist[0].artist) : \(titles)\(byArtist.count > 3 ? "…" : ".")")
        }
        return .result(dialog: "Non, « \(term) » n’est pas dans ta collection.")
    }
}

/// "Dis Siri, combien de vinyles dans Vinyl ?"
struct CollectionCountIntent: AppIntent {
    static var title: LocalizedStringResource = "Combien de vinyles ?"
    static var description = IntentDescription("Donne la taille de ta collection.")

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Int> {
        let vinyls = CollectionStore.storedVinyls()
        let artists = Set(vinyls.map(\.artist)).count
        return .result(value: vinyls.count,
                       dialog: "Tu as \(vinyls.count) vinyle\(vinyls.count > 1 ? "s" : "") de \(artists) artiste\(artists > 1 ? "s" : "").")
    }
}

/// "Dis Siri, qu'est-ce que j'écoute avec Vinyl ?"
struct PickRecordIntent: AppIntent {
    static var title: LocalizedStringResource = "Choisir un disque à écouter"
    static var description = IntentDescription("Tire au sort un vinyle de ta collection.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let pick = CollectionStore.storedVinyls().randomElement() else {
            return .result(dialog: "Ta collection est vide pour l’instant.")
        }
        let year = pick.year.map { ", sorti en \($0)" } ?? ""
        return .result(dialog: "Et si tu mettais \(pick.title) de \(pick.artist)\(year) ?")
    }
}

struct VinylShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckOwnershipIntent(),
            phrases: [
                "Est-ce que j’ai un vinyle dans \(.applicationName)",
                "Cherche dans ma collection \(.applicationName)",
            ],
            shortTitle: "Est-ce que je l’ai ?",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: CollectionCountIntent(),
            phrases: [
                "Combien de vinyles dans \(.applicationName)",
                "Taille de ma collection \(.applicationName)",
            ],
            shortTitle: "Combien de vinyles",
            systemImageName: "number"
        )
        AppShortcut(
            intent: PickRecordIntent(),
            phrases: [
                "Qu’est-ce que j’écoute avec \(.applicationName)",
                "Choisis un disque avec \(.applicationName)",
            ],
            shortTitle: "Choisir un disque",
            systemImageName: "shuffle"
        )
    }
}
