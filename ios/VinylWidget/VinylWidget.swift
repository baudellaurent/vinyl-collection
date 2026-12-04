import SwiftUI
import WidgetKit

struct AlbumEntry: TimelineEntry {
    let date: Date
    let album: WidgetSnapshot.Album?
    let cover: UIImage?
    let total: Int

    static let sample = AlbumEntry(
        date: Date(),
        album: .init(id: "sample", title: "Kind of Blue", artist: "Miles Davis", year: 1959, coverURL: nil),
        cover: nil,
        total: 128
    )
}

struct AlbumProvider: TimelineProvider {
    func placeholder(in context: Context) -> AlbumEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (AlbumEntry) -> Void) {
        if context.isPreview, WidgetSnapshot.read()?.albums.isEmpty != false {
            completion(.sample)
            return
        }
        Task { completion(await entry(for: Date())) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AlbumEntry>) -> Void) {
        Task {
            let now = Date()
            let entry = await entry(for: now)
            let tomorrow = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
            completion(Timeline(entries: [entry], policy: .after(tomorrow)))
        }
    }

    private func entry(for date: Date) async -> AlbumEntry {
        let snapshot = WidgetSnapshot.read()
        let album = snapshot?.albumOfTheDay(date)
        let cover = await loadCover(album?.coverURL)
        return AlbumEntry(date: date, album: album, cover: cover, total: snapshot?.total ?? 0)
    }

    /// Widgets cannot load images while drawing: fetch the cover beforehand, small.
    private func loadCover(_ url: URL?) async -> UIImage? {
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let image = UIImage(data: data) else { return nil }
        let side: CGFloat = 400
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { _ in image.draw(in: CGRect(x: 0, y: 0, width: side, height: side)) }
    }
}

struct AlbumOfTheDayView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AlbumEntry

    private let accent = Color(red: 0.91, green: 0.27, blue: 0.38)

    var body: some View {
        Group {
            if let album = entry.album {
                switch family {
                case .accessoryInline:
                    Text("\(album.artist) – \(album.title)")
                case .accessoryRectangular:
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Album du jour").font(.caption2).widgetAccentable()
                        Text(album.title).font(.headline).lineLimit(1)
                        Text(album.artist).font(.caption).lineLimit(1)
                    }
                case .systemMedium:
                    HStack(spacing: 14) {
                        cover.frame(width: 120, height: 120)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ALBUM DU JOUR").font(.caption2.weight(.bold)).foregroundStyle(accent)
                            Text(album.title).font(.headline).lineLimit(2)
                            Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            if let year = album.year {
                                Text(String(year)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Text("\(entry.total) vinyles").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                default:
                    ZStack(alignment: .bottomLeading) {
                        cover
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(album.title).font(.caption.weight(.bold)).lineLimit(1)
                            Text(album.artist).font(.caption2).lineLimit(1).opacity(0.85)
                        }
                        .foregroundStyle(.white)
                        .padding(10)
                    }
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "opticaldisc").font(.title).foregroundStyle(accent)
                    Text("Ajoute des vinyles pour voir ton album du jour.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }

    @ViewBuilder
    private var cover: some View {
        if let image = entry.cover {
            Image(uiImage: image).resizable().scaledToFill()
                .clipShape(RoundedRectangle(cornerRadius: family == .systemSmall ? 0 : 10, style: .continuous))
        } else {
            ZStack {
                Color(white: 0.12)
                Circle().fill(Color(white: 0.04)).padding(10)
                Circle().fill(accent).scaleEffect(0.28)
            }
            .clipShape(RoundedRectangle(cornerRadius: family == .systemSmall ? 0 : 10, style: .continuous))
        }
    }
}

struct AlbumOfTheDayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AlbumOfTheDay", provider: AlbumProvider()) { entry in
            AlbumOfTheDayView(entry: entry)
        }
        .configurationDisplayName("Album du jour")
        .description("Un vinyle de ta collection, différent chaque jour.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

@main
struct VinylWidgetBundle: WidgetBundle {
    var body: some Widget {
        AlbumOfTheDayWidget()
    }
}
