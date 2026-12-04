import Foundation

/// What the app shares with its widget, through the app group container.
/// Only titles and cover links: the widget never sees iCloud directly.
struct WidgetSnapshot: Codable {
    struct Album: Codable, Hashable {
        var id: String
        var title: String
        var artist: String
        var year: Int?
        var coverURL: URL?
    }

    var total: Int
    var albums: [Album]

    static let appGroup = "group.com.clhv.vinyl"

    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("widget-snapshot.json")
    }

    static func read() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func write() {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func clear() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// The same album all day long, a different one each day.
    func albumOfTheDay(_ date: Date = Date()) -> Album? {
        guard !albums.isEmpty else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        // Spread consecutive days across the collection
        let index = (day &* 2_654_435_761) % albums.count
        return albums[abs(index) % albums.count]
    }
}
