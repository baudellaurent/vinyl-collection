import Foundation

enum APIError: LocalizedError {
    case notConfigured
    case unauthorized
    case server(Int, String)
    case offline

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Le service Vinyl n’est pas configuré dans cette version de l’app."
        case .unauthorized: return "Ta session a expiré. Reconnecte-toi."
        case .server(_, let message): return message
        case .offline: return "Pas de connexion internet."
        }
    }
}

/// Talks to the VPS: Discogs search, discography, recommendations, sign-in.
/// The collection itself never goes through here for Apple accounts.
@MainActor
final class APIClient {
    static let shared = APIClient()

    private let tokenKey = "sessionToken"
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    /// Called on 401. Returns true if the session was renewed and the request can be retried.
    var onUnauthorized: (() async -> Bool)?

    var token: String? {
        get { Keychain.get(tokenKey) }
        set { Keychain.set(newValue, for: tokenKey) }
    }

    // MARK: Endpoints

    func signInWithApple(identityToken: String) async throws -> SessionResponse {
        try await send("auth/apple", method: "POST", body: ["identityToken": identityToken], authenticated: false)
    }

    func startDiscoverySession() async throws -> SessionResponse {
        try await send("auth/test", method: "POST", authenticated: false)
    }

    func lookup(barcode: String) async throws -> BarcodeLookup {
        try await send("search/barcode/\(Self.segment(barcode))")
    }

    func search(artist: String, album: String, country: String = "", page: Int, sort: String) async throws -> SearchPage {
        try await send("search/query", query: [
            "artist": artist, "album": album, "country": country, "page": String(page), "sortOrder": sort,
        ])
    }

    func discography(artist: String, page: Int, sort: String) async throws -> DiscographyPage {
        try await send("discography/\(Self.segment(artist))", query: ["page": String(page), "sortOrder": sort])
    }

    func masterID(releaseID: String) async throws -> String? {
        let result: MasterLookup = try await send("search/master/\(Self.segment(releaseID))")
        return result.masterID
    }

    /// Tracklist and original year. `type` and `title` help tell a master from a release.
    func details(id: String, type: String?, title: String) async throws -> ReleaseDetails {
        try await send("search/details/\(Self.segment(id))", query: ["type": type ?? "", "title": title])
    }

    /// Lowest price on the Discogs marketplace, in euros. Same id rules as `details`.
    func price(id: String, type: String?, title: String) async throws -> DiscogsPrice {
        try await send("search/price/\(Self.segment(id))", query: ["type": type ?? "", "title": title])
    }

    /// One page (100 items) of a public Discogs collection ("collection") or wantlist ("wants").
    func discogsList(username: String, list: String, page: Int) async throws -> DiscogsListPage {
        try await send("import/discogs/\(Self.segment(username))", query: ["list": list, "page": String(page)])
    }

    func recommendations(for vinyls: [Vinyl]) async throws -> Recommendations {
        let iso = ISO8601DateFormatter()
        let payload: [[String: String?]] = vinyls.map { v in
            [
                "artist": v.artist,
                "title": v.title,
                "genre": v.genre,
                "year": v.year.map(String.init),
                "discogs_id": v.discogsID,
                "master_id": v.masterID,
                "discogs_rating_count": v.discogsRatingCount.map(String.init),
                "added_at": iso.string(from: v.addedAt),
            ]
        }
        return try await send("recommendations", method: "POST", body: ["vinyls": payload])
    }

    // MARK: Transport

    private func send<T: Decodable>(
        _ path: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: (any Encodable)? = nil,
        authenticated: Bool = true,
        isRetry: Bool = false
    ) async throws -> T {
        guard let base = AppConfig.apiBaseURL,
              var components = URLComponents(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + path)
        else { throw APIError.notConfigured }
        if !query.isEmpty {
            components.queryItems = query.filter { !$0.value.isEmpty }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { throw APIError.notConfigured }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        if authenticated, let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code) {
            throw APIError.offline
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, authenticated {
            if !isRetry, let renew = onUnauthorized, await renew() {
                return try await send(path, method: method, query: query, body: body, authenticated: true, isRetry: true)
            }
            throw APIError.unauthorized
        }
        guard (200..<300).contains(status) else {
            let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError.server(status, message ?? "Erreur du serveur (\(status)).")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Percent-encode one path segment (artist names may contain "/" or "?").
    private static func segment(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

private struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
