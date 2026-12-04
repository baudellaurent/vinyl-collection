import SwiftUI

/// Square album cover with a record placeholder while loading or when missing.
struct AlbumCover: View {
    let url: URL?
    var cornerRadius: CGFloat = 10

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        CoverPlaceholder()
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct CoverPlaceholder: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.22), Color(white: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(Color(white: 0.05)).padding(14)
            Circle().fill(Color.accentColor.opacity(0.85)).scaleEffect(0.28)
        }
    }
}

/// One line for a Discogs result: cover, title, artist · year, owned mark.
struct ReleaseRow: View {
    let release: Release
    var owned: Bool
    var rank: Int? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let rank {
                Text("\(rank)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 24)
            }
            AlbumCover(url: release.coverURL, cornerRadius: 6)
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(release.displayTitle)
                    .font(.headline)
                    .lineLimit(2)
                Text([release.artist, release.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let rating = release.rating, rating > 0 {
                    RatingView(rating: rating, count: release.ratingCount)
                }
            }
            Spacer(minLength: 0)
            if owned {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Dans ta collection")
            }
        }
        .padding(.vertical, 2)
    }
}

struct RatingView: View {
    let rating: Double
    var count: Int?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "star.fill").foregroundStyle(.yellow)
            Text(rating.formatted(.number.precision(.fractionLength(1))))
            if let count, count > 0 {
                Text("(\(count.formatted()))").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Note Discogs \(rating.formatted(.number.precision(.fractionLength(1)))) sur 5")
    }
}

/// Small iCloud status shown in the collection toolbar.
struct SyncBadge: View {
    let status: SyncStatus

    var body: some View {
        Image(systemName: status.systemImage)
            .symbolEffect(.pulse, isActive: status == .syncing)
            .foregroundStyle(color)
            .accessibilityLabel(status.label)
            .help(status.label)
    }

    private var color: Color {
        switch status {
        case .unavailable, .failed: return .orange
        case .localOnly: return .secondary
        default: return .accentColor
        }
    }
}
