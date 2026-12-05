import CloudKit
import Foundation

/// A record of the collection, as stored in the user's iCloud private database.
///
/// Same schema as the website (frontend/src/services/cloudStore.js):
/// zone "Collection", record type "Vinyl", record name "discogs-<id>" when the
/// Discogs id is known, else "vinyl-<uuid>" / "legacy-<id>".
struct Vinyl: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var artist: String
    /// Year of the pressing (Discogs release).
    var year: Int?
    /// Year the album first came out (Discogs master), filled in the background.
    var originalYear: Int?
    var genre: String?
    var coverURL: URL?
    var barcode: String?
    var discogsID: String?
    var masterID: String?
    var musicbrainzID: String?
    var discogsRating: Double?
    var discogsRatingCount: Int?
    var notes: String?
    var addedAt: Date
    var legacyID: Int?
    /// CloudKit system fields (change tag…), kept to avoid conflicts on save.
    var systemFields: Data?

    static let recordType = "Vinyl"
    static let zoneID = CKRecordZone.ID(zoneName: "Collection")

    static func recordName(discogsID: String?) -> String {
        if let discogsID, !discogsID.isEmpty {
            let safe = discogsID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            return "discogs-\(safe)"
        }
        return "vinyl-\(UUID().uuidString.lowercased())"
    }

    var recordID: CKRecord.ID { CKRecord.ID(recordName: id, zoneID: Self.zoneID) }

    /// The album's first release year when known, else the pressing's.
    var sortYear: Int? { originalYear ?? year }

    /// First letter used to group the collection by artist.
    var artistInitial: String {
        let cleaned = artist.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "^(the|les|le|la) ", with: "", options: [.regularExpression, .caseInsensitive])
        guard let first = cleaned.folding(options: .diacriticInsensitive, locale: .current).first else { return "#" }
        return first.isLetter ? String(first).uppercased() : "#"
    }
}

// MARK: - CloudKit mapping

extension Vinyl {
    init?(record: CKRecord) {
        guard record.recordType == Self.recordType else { return nil }
        id = record.recordID.recordName
        title = record["title"] as? String ?? ""
        artist = record["artist"] as? String ?? ""
        year = (record["year"] as? NSNumber)?.intValue
        originalYear = (record["originalYear"] as? NSNumber)?.intValue
        genre = record["genre"] as? String
        coverURL = (record["coverURL"] as? String).flatMap(URL.init(string:))
        barcode = record["barcode"] as? String
        discogsID = record["discogsID"] as? String
        masterID = record["masterID"] as? String
        musicbrainzID = record["musicbrainzID"] as? String
        discogsRating = (record["discogsRating"] as? NSNumber)?.doubleValue
        discogsRatingCount = (record["discogsRatingCount"] as? NSNumber)?.intValue
        notes = record["notes"] as? String
        addedAt = record["addedAt"] as? Date ?? record.creationDate ?? Date()
        legacyID = (record["legacyID"] as? NSNumber)?.intValue
        systemFields = Self.encodeSystemFields(of: record)
    }

    /// `zoneID`: the zone the record goes to when it is new (the user's own
    /// collection, or one shared with them they may edit).
    func makeRecord(in zoneID: CKRecordZone.ID = Vinyl.zoneID) -> CKRecord {
        let record = systemFields.flatMap(Self.decodeRecord(from:))
            ?? CKRecord(recordType: Self.recordType, recordID: CKRecord.ID(recordName: id, zoneID: zoneID))
        record["title"] = title as NSString
        record["artist"] = artist as NSString
        record["year"] = year.map { NSNumber(value: $0) }
        record["originalYear"] = originalYear.map { NSNumber(value: $0) }
        record["genre"] = genre.map { $0 as NSString }
        record["coverURL"] = coverURL.map { $0.absoluteString as NSString }
        record["barcode"] = barcode.map { $0 as NSString }
        record["discogsID"] = discogsID.map { $0 as NSString }
        record["masterID"] = masterID.map { $0 as NSString }
        record["musicbrainzID"] = musicbrainzID.map { $0 as NSString }
        record["discogsRating"] = discogsRating.map { NSNumber(value: $0) }
        record["discogsRatingCount"] = discogsRatingCount.map { NSNumber(value: $0) }
        record["notes"] = (notes?.isEmpty == false ? notes : nil).map { $0 as NSString }
        record["addedAt"] = addedAt as NSDate
        record["legacyID"] = legacyID.map { NSNumber(value: $0) }
        return record
    }

    static func encodeSystemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func decodeRecord(from data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}
