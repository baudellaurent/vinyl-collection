import Foundation

/// An album as returned by the server's Discogs routes (search, discography,
/// recommendations). Discogs is loose with types, so decoding is lenient.
struct Release: Identifiable, Decodable, Hashable {
    let id: String
    /// "master" or "release" when the server knows it (Discogs ids of the two overlap).
    var type: String?
    var masterID: String?
    var title: String
    var artist: String
    var year: Int?
    var originalYear: Int?
    var genre: String?
    var coverURL: URL?
    var rating: Double?
    var ratingCount: Int?
    var want: Int?
    var rank: Int?
    var reason: String?
    var formats: String?

    enum CodingKeys: String, CodingKey {
        case id, type, title, artist, year, genre, rating, want, rank, reason, formats
        case masterID = "master_id"
        case originalYear = "original_year"
        case coverURL = "cover_url"
        case ratingCount = "rating_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexibleString(.id) ?? UUID().uuidString
        type = c.flexibleString(.type)
        originalYear = c.flexibleInt(.originalYear).flatMap { $0 > 0 ? $0 : nil }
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
        originalYear = vinyl.originalYear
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
            originalYear: originalYear,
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

/// Tracklist and original year of an album (GET search/details/:id).
struct ReleaseDetails: Decodable {
    struct Track: Decodable, Hashable, Identifiable {
        var position: String
        var title: String
        var duration: String
        var heading: Bool
        var id: String { position + "|" + title }
    }

    var id: String
    var type: String?
    var masterID: String?
    var year: Int?
    var originalYear: Int?
    var genre: String?
    var coverURL: URL?
    var tracklist: [Track]

    enum CodingKeys: String, CodingKey {
        case id, type, year, genre, tracklist
        case masterID = "master_id"
        case originalYear = "original_year"
        case coverURL = "cover_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexibleString(.id) ?? ""
        type = c.flexibleString(.type)
        masterID = c.flexibleString(.masterID)
        year = c.flexibleInt(.year).flatMap { $0 > 0 ? $0 : nil }
        originalYear = c.flexibleInt(.originalYear).flatMap { $0 > 0 ? $0 : nil }
        genre = c.flexibleString(.genre)
        coverURL = c.flexibleString(.coverURL).flatMap(URL.init(string:))
        tracklist = (try? c.decodeIfPresent([Track].self, forKey: .tracklist)) ?? []
    }
}

/// One page of a Discogs user's collection or wantlist (GET import/discogs/:username).
struct DiscogsListPage: Decodable {
    struct Item: Decodable {
        var release: Release
        var isVinyl: Bool
        var addedAt: Date?
        var notes: String?

        enum CodingKeys: String, CodingKey {
            case vinyl, notes
            case addedAt = "added_at"
        }

        init(from decoder: Decoder) throws {
            release = try Release(from: decoder)
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isVinyl = (try? c.decodeIfPresent(Bool.self, forKey: .vinyl)) ?? true
            notes = c.flexibleString(.notes)
            addedAt = c.flexibleString(.addedAt).flatMap(DiscogsDate.parse)
        }
    }

    var items: [Item]
    var page: Int
    var pages: Int
    var total: Int
}

/// Dates as Discogs writes them: ISO 8601 with offset ("2020-01-01T10:00:00-08:00")
/// or, in the CSV export, "2020-01-01 10:00:00".
enum DiscogsDate {
    static func parse(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: raw) { return date }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let date = f.date(from: raw) { return date }
        }
        return nil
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

/// Lowest price of an album on the Discogs marketplace (GET /api/search/price).
struct DiscogsPrice: Decodable {
    var lowestPrice: Double?
    var currency: String
    var numForSale: Int
    /// "release": this exact pressing; "main_release": the album's main pressing.
    var scope: String
    var url: URL?

    enum CodingKeys: String, CodingKey {
        case lowestPrice = "lowest_price", currency, numForSale = "num_for_sale", scope, url
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lowestPrice = try c.decodeIfPresent(Double.self, forKey: .lowestPrice)
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "EUR"
        numForSale = try c.decodeIfPresent(Int.self, forKey: .numForSale) ?? 0
        scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? "release"
        url = try c.decodeIfPresent(String.self, forKey: .url).flatMap(URL.init(string:))
    }

    /// "À partir de 24,50 € · 312 en vente", or nil when nothing is for sale.
    var summary: String? {
        guard let lowestPrice, numForSale > 0 else { return nil }
        let price = lowestPrice.formatted(.currency(code: currency).locale(Locale(identifier: "fr_FR")))
        return "À partir de \(price) · \(numForSale) en vente"
    }
}
