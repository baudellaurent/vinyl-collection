import Foundation

/// An album as returned by the server's Discogs routes (search, discography,
/// recommendations). Discogs is loose with types, so decoding is lenient.
struct Release: Identifiable, Decodable, Hashable {
    let id: String
    var masterID: String?
    var title: String
    var artist: String
    var year: Int?
    var genre: String?
    var coverURL: URL?
    var rating: Double?
    var ratingCount: Int?
    var want: Int?
    var rank: Int?
    var reason: String?
    var formats: String?

    enum CodingKeys: String, CodingKey {
        case id, title, artist, year, genre, rating, want, rank, reason, formats
        case masterID = "master_id"
        case coverURL = "cover_url"
        case ratingCount = "rating_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexibleString(.id) ?? UUID().uuidString
        masterID = c.flexibleString(.masterID)
        title = c.flexibleString(.title) ?? ""
        artist = c.flexibleString(.artist) ?? ""
        year = c.flexibleInt(.year).flatMap { $0 > 0 ? $0 : nil }
        genre = c.flexibleString(.genre)
        coverURL = c.flexibleString(.coverURL).flatMap(URL.init(string:))
        rating = c.flexibleDouble(.rating)
        ratingCount = c.flexibleInt(.ratingCount)
        want = c.flexibleInt(.want)
        rank = c.flexibleInt(.rank)
        reason = c.flexibleString(.reason)
        formats = c.flexibleString(.formats)
    }

    init(vinyl: Vinyl) {
        id = vinyl.discogsID ?? vinyl.id
        masterID = vinyl.masterID
        title = vinyl.title
        artist = vinyl.artist
        year = vinyl.year
        genre = vinyl.genre
        coverURL = vinyl.coverURL
        rating = vinyl.discogsRating
        ratingCount = vinyl.discogsRatingCount
    }

    /// Discogs search results often read "Artist - Title".
    var displayTitle: String {
        let prefix = "\(artist) - "
        return title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
    }

    func makeVinyl(barcode: String? = nil) -> Vinyl {
        let discogsID = id.allSatisfy(\.isNumber) ? id : nil
        return Vinyl(
            id: Vinyl.recordName(discogsID: discogsID),
            title: displayTitle,
            artist: artist,
            year: year,
            genre: genre,
            coverURL: coverURL,
            barcode: barcode,
            discogsID: discogsID,
            masterID: masterID,
            discogsRating: rating,
            discogsRatingCount: ratingCount,
            addedAt: Date()
        )
    }
}

struct BarcodeLookup: Decodable {
    var found: Bool
    var album: Release?
}

struct SearchPage: Decodable {
    var results: [Release]
    var hasMore: Bool?
}

struct DiscographyPage: Decodable {
    var releases: [Release]
    var hasMore: Bool?
    var total: Int?
}

struct Recommendations: Decodable {
    struct GenreShare: Decodable, Hashable {
        var name: String
        var pct: Int
    }
    struct Profile: Decodable {
        var genres: [GenreShare]?
        var topDecade: Int?
        var popularityTier: String?
    }
    var profile: Profile?
    var byArtist: [Release]
    var byGenre: [Release]
    var byDiscovery: [Release]
}

struct MasterLookup: Decodable {
    var masterID: String?

    enum CodingKeys: String, CodingKey { case masterID = "master_id" }

    init(from decoder: Decoder) throws {
        masterID = try decoder.container(keyedBy: CodingKeys.self).flexibleString(.masterID)
    }
}

struct SessionResponse: Decodable {
    var token: String
    var mode: String
}

// MARK: - Lenient decoding

extension KeyedDecodingContainer {
    func flexibleString(_ key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s.isEmpty ? nil : s }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return String(d) }
        return nil
    }

    func flexibleInt(_ key: Key) -> Int? {
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int(s) }
        return nil
    }

    func flexibleDouble(_ key: Key) -> Double? {
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Double(s) }
        return nil
    }
}
