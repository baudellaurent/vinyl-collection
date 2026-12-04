import SwiftUI

/// Streaming service the "Écouter" button opens. Each opens the service's own
/// app when it is installed (universal link or app scheme), else its website.
enum ListenService: String, CaseIterable, Identifiable {
    case spotify, appleMusic, deezer, youtubeMusic, amazonMusic, tidal, qobuz

    static let storageKey = "listenService"
    var id: String { rawValue }

    var name: String {
        switch self {
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .deezer: return "Deezer"
        case .youtubeMusic: return "YouTube Music"
        case .amazonMusic: return "Amazon Music"
        case .tidal: return "Tidal"
        case .qobuz: return "Qobuz"
        }
    }

    /// Opens the installed app directly; nil when the web link already does.
    func appURL(artist: String, title: String) -> URL? {
        switch self {
        case .spotify:
            return URL(string: "spotify:search:" + Self.encoded(Self.spotifyTerm(artist, title), pathStyle: true))
        default:
            return nil
        }
    }

    /// Search page on the service's website (a universal link for most of them).
    func webURL(artist: String, title: String) -> URL {
        let term = Self.term(artist, title)
        let path = Self.encoded(term, pathStyle: true)
        let query = Self.encoded(term, pathStyle: false)
        let string: String
        switch self {
        case .spotify:
            // Field filters so the album itself comes first, not the artist
            string = "https://open.spotify.com/search/\(Self.encoded(Self.spotifyTerm(artist, title), pathStyle: true))"
        case .appleMusic: string = "https://music.apple.com/search?term=\(query)"
        case .deezer: string = "https://www.deezer.com/search/\(path)"
        case .youtubeMusic: string = "https://music.youtube.com/search?q=\(query)"
        case .amazonMusic: string = "https://music.amazon.fr/search/\(path)"
        case .tidal: string = "https://listen.tidal.com/search?q=\(query)"
        case .qobuz: string = "https://play.qobuz.com/search?q=\(query)"
        }
        return URL(string: string)!
    }

    /// Spotify field filters: "album:The Wall artist:Pink Floyd".
    private static func spotifyTerm(_ artist: String, _ title: String) -> String {
        guard !title.isEmpty else { return term(artist, title) }
        return artist.isEmpty ? "album:\(title)" : "album:\(title) artist:\(artist)"
    }

    private static func term(_ artist: String, _ title: String) -> String {
        [artist, title].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func encoded(_ term: String, pathStyle: Bool) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        if !pathStyle { allowed.insert(" ") }
        let escaped = term.addingPercentEncoding(withAllowedCharacters: allowed) ?? term
        return pathStyle ? escaped : escaped.replacingOccurrences(of: " ", with: "+")
    }
}

extension ListenService {
    func open(artist: String, title: String, with openURL: OpenURLAction) {
        let web = webURL(artist: artist, title: title)
        guard let app = appURL(artist: artist, title: title) else { return openURL(web) }
        openURL(app) { accepted in
            if !accepted { openURL(web) }
        }
    }
}

/// "Écouter sur <service choisi>"; a long press offers the other services.
struct ListenButton: View {
    let artist: String
    let title: String
    @AppStorage(ListenService.storageKey) private var service: ListenService = .spotify
    @Environment(\.openURL) private var openURL

    var body: some View {
        Menu {
            ForEach(ListenService.allCases.filter { $0 != service }) { other in
                Button("Écouter sur \(other.name)") {
                    other.open(artist: artist, title: title, with: openURL)
                }
            }
        } label: {
            Label("Écouter sur \(service.name)", systemImage: "play.circle.fill")
                .frame(maxWidth: .infinity, minHeight: 44)
        } primaryAction: {
            service.open(artist: artist, title: title, with: openURL)
        }
        .buttonStyle(.bordered)
        .accessibilityHint("Appui long pour choisir un autre service")
    }
}

/// Context-menu entry for lists of albums.
struct ListenMenuItem: View {
    let artist: String
    let title: String
    @AppStorage(ListenService.storageKey) private var service: ListenService = .spotify
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            service.open(artist: artist, title: title, with: openURL)
        } label: {
            Label("Écouter sur \(service.name)", systemImage: "play.circle")
        }
    }
}
