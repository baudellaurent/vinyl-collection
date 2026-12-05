import Foundation

/// Bringing a Discogs collection into Vinyl: from a public profile (through
/// the server, which only relays Discogs) or from the CSV file Discogs exports
/// (Collection → Export), which works for private collections too.
@MainActor
enum DiscogsImport {
    struct Result {
        var imported = 0
        var skipped = 0
        var notVinyl = 0
        var wishes = 0
    }

    /// Reads every page of the user's public collection (and wantlist).
    static func fromProfile(
        username: String,
        vinylOnly: Bool,
        includeWants: Bool,
        store: CollectionStore,
        progress: @escaping (String) -> Void
    ) async throws -> Result {
        var result = Result()
        var vinyls: [Vinyl] = []
        var page = 1
        var pages = 1
        repeat {
            progress("Lecture de la collection… page \(page)/\(pages)")
            let list = try await APIClient.shared.discogsList(username: username, list: "collection", page: page)
            pages = max(list.pages, 1)
            for item in list.items {
                if vinylOnly && !item.isVinyl {
                    result.notVinyl += 1
                    continue
                }
                var vinyl = item.release.makeVinyl()
                if let addedAt = item.addedAt { vinyl.addedAt = addedAt }
                vinyl.notes = item.notes
                vinyls.append(vinyl)
            }
            page += 1
        } while page <= pages && !Task.isCancelled

        let counts = store.importVinyls(vinyls)
        result.imported = counts.imported
        result.skipped = counts.skipped

        if includeWants {
            var wants: [Release] = []
            page = 1
            pages = 1
            repeat {
                progress("Lecture de la liste d’envies… page \(page)/\(pages)")
                let list = try await APIClient.shared.discogsList(username: username, list: "wants", page: page)
                pages = max(list.pages, 1)
                wants += list.items.filter { !vinylOnly || $0.isVinyl }.map(\.release)
                page += 1
            } while page <= pages && !Task.isCancelled
            result.wishes = store.importWishes(wants)
        }
        return result
    }

    /// Imports the CSV file Discogs exports from Collection → Export.
    /// Covers and original years are filled afterwards by `Enrichment`.
    static func fromCSV(_ text: String, vinylOnly: Bool, store: CollectionStore) throws -> Result {
        let rows = CSV.parse(text)
        guard let header = rows.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }),
              let idColumn = header.firstIndex(of: "release_id"),
              let artistColumn = header.firstIndex(of: "artist"),
              let titleColumn = header.firstIndex(of: "title")
        else { throw ImportError.notDiscogsCSV }

        func column(_ name: String) -> Int? { header.firstIndex(of: name) }
        let format = column("format"), released = column("released"), added = column("date added")
        let notes = column("collection notes"), media = column("collection media condition"),
            sleeve = column("collection sleeve condition")

        var result = Result()
        var vinyls: [Vinyl] = []
        for row in rows.dropFirst() where row.count > max(idColumn, artistColumn, titleColumn) {
            func value(_ index: Int?) -> String? {
                guard let index, index < row.count else { return nil }
                let v = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : v
            }
            guard let releaseID = value(idColumn), releaseID.allSatisfy(\.isNumber),
                  let artist = value(artistColumn), let title = value(titleColumn) else { continue }
            if vinylOnly, let f = value(format), !isVinyl(format: f) {
                result.notVinyl += 1
                continue
            }
            let note = [
                value(media).map { "Disque : \($0)" },
                value(sleeve).map { "Pochette : \($0)" },
                value(notes),
            ].compactMap { $0 }.joined(separator: " · ")
            vinyls.append(Vinyl(
                id: Vinyl.recordName(discogsID: releaseID),
                title: title,
                artist: cleanArtist(artist),
                year: value(released).flatMap { Int($0.prefix(4)) }.flatMap { $0 > 0 ? $0 : nil },
                discogsID: releaseID,
                notes: note.isEmpty ? nil : note,
                addedAt: value(added).flatMap(DiscogsDate.parse) ?? Date()
            ))
        }
        guard !vinyls.isEmpty || result.notVinyl > 0 else { throw ImportError.empty }
        let counts = store.importVinyls(vinyls)
        result.imported = counts.imported
        result.skipped = counts.skipped
        return result
    }

    /// Discogs format descriptions: "2xLP, Album, RE", "12\", 33 ⅓ RPM", "CD, Album"…
    static func isVinyl(format: String) -> Bool {
        format.range(of: #"(LP|Vinyl|12"|10"|7"|Flexi|Lathe|Acetate|\b(33|45|78) RPM)"#,
                     options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// "Nirvana (2)" → "Nirvana" (Discogs numbers artists who share a name).
    static func cleanArtist(_ name: String) -> String {
        name.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    enum ImportError: LocalizedError {
        case notDiscogsCSV, empty
        var errorDescription: String? {
            switch self {
            case .notDiscogsCSV: return "Ce fichier ne ressemble pas à un export de collection Discogs (colonnes release_id, Artist, Title)."
            case .empty: return "Aucun disque trouvé dans ce fichier."
            }
        }
    }
}

/// RFC 4180 CSV: quoted fields, doubled quotes, line breaks inside quotes.
enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = chars.next()
        if pending == "\u{FEFF}" { pending = chars.next() } // byte order mark
        while let c = pending {
            pending = chars.next()
            if inQuotes {
                if c == "\"" {
                    if pending == "\"" { field.unicodeScalars.append("\""); pending = chars.next() } else { inQuotes = false }
                } else {
                    field.unicodeScalars.append(c)
                }
                continue
            }
            switch c {
            case "\"": inQuotes = true
            case ",": row.append(field); field = ""
            case "\r": break
            case "\n":
                row.append(field); field = ""
                if row.count > 1 || !(row.first ?? "").isEmpty { rows.append(row) }
                row = []
            default: field.unicodeScalars.append(c)
            }
        }
        row.append(field)
        if row.count > 1 || !(row.first ?? "").isEmpty { rows.append(row) }
        return rows
    }
}
