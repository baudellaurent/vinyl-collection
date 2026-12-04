import Charts
import SwiftUI

/// A look at the collection: size, decades, genres, artists, growth.
struct StatsView: View {
    @Environment(CollectionStore.self) private var store

    private struct Bucket: Identifiable {
        let label: String
        let count: Int
        var id: String { label }
    }

    private var vinyls: [Vinyl] { store.vinyls }

    private var decades: [Bucket] {
        let groups = Dictionary(grouping: vinyls.compactMap(\.year)) { $0 / 10 * 10 }
        return groups.keys.sorted().map { Bucket(label: "\(String($0).suffix(2))s", count: groups[$0]!.count) }
    }

    private var genres: [Bucket] {
        let groups = Dictionary(grouping: vinyls) { $0.genre ?? "Autre" }
        let sorted = groups.map { Bucket(label: $0.key, count: $0.value.count) }.sorted { $0.count > $1.count }
        guard sorted.count > 6 else { return sorted }
        let rest = sorted.dropFirst(5).reduce(0) { $0 + $1.count }
        return Array(sorted.prefix(5)) + [Bucket(label: "Autres", count: rest)]
    }

    private var topArtists: [Bucket] {
        Dictionary(grouping: vinyls, by: \.artist)
            .map { Bucket(label: $0.key, count: $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }
            .prefix(8)
            .map { $0 }
    }

    /// Cumulative size of the collection, month by month.
    private var growth: [(date: Date, total: Int)] {
        let calendar = Calendar.current
        let months = Dictionary(grouping: vinyls) {
            calendar.date(from: calendar.dateComponents([.year, .month], from: $0.addedAt))!
        }
        var total = 0
        return months.keys.sorted().map { month in
            total += months[month]!.count
            return (month, total)
        }
    }

    private var addedThisYear: Int {
        let year = Calendar.current.component(.year, from: Date())
        return vinyls.filter { Calendar.current.component(.year, from: $0.addedAt) == year }.count
    }

    var body: some View {
        ScrollView {
            if vinyls.isEmpty {
                ContentUnavailableView("Pas encore de statistiques", systemImage: "chart.bar",
                                       description: Text("Elles apparaissent dès le premier vinyle."))
                    .padding(.top, 80)
            } else {
                VStack(spacing: 16) {
                    HStack(spacing: 12) {
                        tile("\(vinyls.count)", "vinyles")
                        tile("\(Set(vinyls.map(\.artist)).count)", "artistes")
                        tile("\(addedThisYear)", "ajoutés cette année")
                    }

                    if growth.count > 1 {
                        card("La collection grandit") {
                            Chart(growth, id: \.date) { point in
                                AreaMark(x: .value("Mois", point.date), y: .value("Vinyles", point.total))
                                    .foregroundStyle(.tint.opacity(0.2))
                                LineMark(x: .value("Mois", point.date), y: .value("Vinyles", point.total))
                                    .foregroundStyle(.tint)
                            }
                            .frame(height: 160)
                        }
                    }

                    if !decades.isEmpty {
                        card("Par décennie") {
                            Chart(decades) { bucket in
                                BarMark(x: .value("Décennie", bucket.label), y: .value("Vinyles", bucket.count))
                                    .foregroundStyle(.tint)
                                    .annotation(position: .top) {
                                        Text("\(bucket.count)").font(.caption2).foregroundStyle(.secondary)
                                    }
                            }
                            .chartYAxis(.hidden)
                            .frame(height: 170)
                        }
                    }

                    card("Par genre") {
                        Chart(genres) { bucket in
                            BarMark(x: .value("Vinyles", bucket.count), y: .value("Genre", bucket.label))
                                .foregroundStyle(.tint)
                                .annotation(position: .trailing) {
                                    Text("\(bucket.count)").font(.caption2).foregroundStyle(.secondary)
                                }
                        }
                        .chartXAxis(.hidden)
                        .chartYAxis { AxisMarks { AxisValueLabel() } }
                        .frame(height: CGFloat(genres.count) * 32 + 10)
                    }

                    card("Artistes les plus présents") {
                        VStack(spacing: 10) {
                            ForEach(topArtists) { artist in
                                NavigationLink(value: ArtistRoute(name: artist.label)) {
                                    HStack {
                                        Text(artist.label).lineLimit(1)
                                        Spacer()
                                        Text("\(artist.count)").foregroundStyle(.secondary).monospacedDigit()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding()
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Statistiques")
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title.bold()).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
