import CloudKit
import Foundation

/// An album the user wants: record type "Wish" in the same iCloud zone as the
/// collection. The website ignores this type for now.
struct Wish: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var artist: String
    var year: Int?
    var genre: String?
    var coverURL: URL?
    var discogsID: String?
    var masterID: String?
    var addedAt: Date
    var systemFields: Data?

    static let recordType = "Wish"

    init(release: Release) {
        let discogsID = release.id.allSatisfy(\.isNumber) ? release.id : nil
        id = "wish-" + (discogsID ?? UUID().uuidString.lowercased())
        title = release.displayTitle
        artist = release.artist
        year = release.year
        genre = release.genre
        coverURL = release.coverURL
        self.discogsID = discogsID
        masterID = release.masterID
        addedAt = Date()
    }

    var recordID: CKRecord.ID { CKRecord.ID(recordName: id, zoneID: Vinyl.zoneID) }

    var release: Release {
        var r = Release(vinyl: Vinyl(id: id, title: title, artist: artist, year: year, genre: genre,
                                     coverURL: coverURL, discogsID: discogsID, masterID: masterID, addedAt: addedAt))
        r.masterID = masterID
        return r
    }

    func matches(_ release: Release) -> Bool {
        (discogsID != nil && discogsID == release.id)
            || (masterID != nil && (masterID == release.id || masterID == release.masterID))
    }

    func matches(_ vinyl: Vinyl) -> Bool {
        (discogsID != nil && discogsID == vinyl.discogsID)
            || (masterID != nil && masterID == vinyl.masterID)
    }

    init?(record: CKRecord) {
        guard record.recordType == Self.recordType else { return nil }
        id = record.recordID.recordName
        title = record["title"] as? String ?? ""
        artist = record["artist"] as? String ?? ""
        year = (record["year"] as? NSNumber)?.intValue
        genre = record["genre"] as? String
        coverURL = (record["coverURL"] as? String).flatMap(URL.init(string:))
        discogsID = record["discogsID"] as? String
        masterID = record["masterID"] as? String
        addedAt = record["addedAt"] as? Date ?? record.creationDate ?? Date()
        systemFields = Vinyl.encodeSystemFields(of: record)
    }

    func makeRecord(in zoneID: CKRecordZone.ID = Vinyl.zoneID) -> CKRecord {
        let record = systemFields.flatMap(Vinyl.decodeRecord(from:))
            ?? CKRecord(recordType: Self.recordType, recordID: CKRecord.ID(recordName: id, zoneID: zoneID))
        record["title"] = title as NSString
        record["artist"] = artist as NSString
        record["year"] = year.map { NSNumber(value: $0) }
        record["genre"] = genre.map { $0 as NSString }
        record["coverURL"] = coverURL.map { $0.absoluteString as NSString }
        record["discogsID"] = discogsID.map { $0 as NSString }
        record["masterID"] = masterID.map { $0 as NSString }
        record["addedAt"] = addedAt as NSDate
        return record
    }
}
