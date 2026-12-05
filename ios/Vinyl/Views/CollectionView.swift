import SwiftUI

struct CollectionView: View {
    enum Sort: String, CaseIterable, Identifiable {
        case artist, recent, originalYear, year
        var id: String { rawValue }
        var label: String {
            switch self {
            case .artist: return "Artiste"
            case .recent: return "Ajout récent"
            case .originalYear: return "Année de l’album original"
            case .year: return "Année du pressage"
            }
        }
    }

    /// Pages pushed from the toolbar. Value-based like the album pages, so
    /// links inside them find the album destination (a closure-based link
    /// there left the wishlist rows greyed out and inert).
    enum Route: Hashable {
        case wishlist, stats
    }

    enum Layout: String {
        case grid, list
    }

    @Environment(CollectionStore.self) private var store
    @Binding var selectedTab: AppTab
    @State private var shared = SharedCollections.shared
    @State private var query = ""
    @State private var genre: String?
    @State private var showSyncInfo = false
    @AppStorage("collectionSort") private var sort: Sort = .artist
    @AppStorage("collectionLayout") private var layout: Layout = .grid

    private var filtered: [Vinyl] {
        let term = query.trimmingCharacters(in: .whitespaces)
        return store.vinyls.filter { v in
            (genre == nil || v.genre == genre)
                && (term.isEmpty || v.artist.localizedCaseInsensitiveContains(term) || v.title.localizedCaseInsensitiveContains(term))
        }
    }

    private var sections: [(title: String, items: [Vinyl])] {
        switch sort {
        case .artist:
            let groups = Dictionary(grouping: filtered, by: \.artistInitial)
            return groups.keys.sorted { a, b in a == "#" ? false : b == "#" ? true : a < b }
                .map { ($0, groups[$0]!) }
        case .recent:
            let sorted = filtered.sorted { $0.addedAt > $1.addedAt }
            var result: [(String, [Vinyl])] = []
            for v in sorted {
                let title = v.addedAt.formatted(.dateTime.month(.wide).year()).capitalized
                if result.last?.0 == title { result[result.count - 1].1.append(v) } else { result.append((title, [v])) }
            }
            return result
        case .year:
            return decades(by: \.year)
        case .originalYear:
            return decades(by: \.sortYear)
        }
    }

    private func decades(by year: KeyPath<Vinyl, Int?>) -> [(title: String, items: [Vinyl])] {
        let groups = Dictionary(grouping: filtered) { v in v[keyPath: year].map { "Années \($0 / 10 * 10)" } ?? "Année inconnue" }
        return groups.keys.sorted { a, b in a == "Année inconnue" ? false : b == "Année inconnue" ? true : a < b }
            .map { key in
                (key, groups[key]!.sorted { a, b in
                    let ya = a[keyPath: year] ?? 0, yb = b[keyPath: year] ?? 0
                    if ya != yb { return ya < yb }
                    return a.artist.localizedStandardCompare(b.artist) == .orderedAscending
                })
            }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(store.activeShared == nil ? "Ma collection" : "Collection commune")
                .searchable(text: $query, prompt: "Artiste ou titre")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showSyncInfo = true } label: { SyncBadge(status: store.syncStatus) }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        NavigationLink(value: Route.wishlist) {
                            Image(systemName: store.wishes.isEmpty ? "heart" : "heart.fill")
                                .accessibilityLabel("Mes envies")
                        }
                        NavigationLink(value: Route.stats) {
                            Image(systemName: "chart.bar.xaxis")
                                .accessibilityLabel("Statistiques")
                        }
                        optionsMenu
                    }
                }
                .refreshable { await store.syncNow() }
                .task { await checkSharedCollections() }
                .alert(store.syncStatus.label, isPresented: $showSyncInfo) {
                    Button("Synchroniser maintenant") { Task { await store.syncNow() } }
                    Button("OK", role: .cancel) {}
                }
                .libraryDestinations()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .wishlist: WishlistView()
                    case .stats: StatsView()
                    }
                }
        }
    }

    private var editableShared: [SharedCollection] { shared.collections.filter(\.canEdit) }

    /// In the sort and filter menu: switch between the user's own collection
    /// and the ones shared with them that they co-own. (A title menu instead
    /// pushed the toolbar buttons into an overflow "…" button.)
    @ViewBuilder
    private var collectionPicker: some View {
        if !editableShared.isEmpty || store.activeShared != nil {
            Picker("Collection", selection: Binding(
                get: { store.activeShared?.ownerName },
                set: { owner in store.use(editableShared.first { $0.zoneID.ownerName == owner }?.asActive) }
            )) {
                Label("Ma collection", systemImage: "person").tag(String?.none)
                ForEach(editableShared) { collection in
                    Label(collection.menuTitle, systemImage: "person.2").tag(String?.some(collection.zoneID.ownerName))
                }
            }
        }
    }

    /// Lists the collections shared with the user, and drops the one in use
    /// if its owner stopped sharing it or no longer lets this user edit it.
    private func checkSharedCollections() async {
        guard store.syncStatus != .localOnly else { return }
        await shared.refresh()
        guard let active = store.activeShared, shared.errorMessage == nil else { return }
        let current = shared.collections.first { $0.zoneID.ownerName == active.ownerName }
        if current?.canEdit != true { store.sharedCollectionGone() }
    }

    @ViewBuilder
    private var content: some View {
        if !store.isLoaded {
            ProgressView()
        } else if store.vinyls.isEmpty {
            ContentUnavailableView {
                Label("Ta collection est vide", systemImage: "opticaldisc")
            } description: {
                Text("Scanne le code-barres d’un vinyle ou cherche-le par son nom.")
            } actions: {
                Button("Scanner un vinyle") { selectedTab = .scanner }
                    .buttonStyle(.borderedProminent)
                Button("Rechercher") { selectedTab = .search }
            }
        } else if filtered.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            ScrollViewReader { proxy in
            ScrollView {
                Text("\(filtered.count) vinyle\(filtered.count > 1 ? "s" : "")" + (genre.map { " · \($0)" } ?? "")
                     + (store.activeShared.map { $0.isNamed ? " · avec \($0.displayName)" : " · partagée" } ?? ""))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: .sectionHeaders) {
                    ForEach(sections, id: \.title) { section in
                        Section {
                            if layout == .grid {
                                grid(section.items)
                            } else {
                                list(section.items)
                            }
                        } header: {
                            Text(section.title)
                                .font(.headline)
                                .padding(.horizontal)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.bar)
                        }
                    }
                }
                .padding(.bottom)
            }
            .overlay(alignment: .trailing) {
                if showIndex {
                    SectionIndex(titles: sections.map(\.title), label: indexLabel) { title in
                        proxy.scrollTo(title, anchor: .top)
                    }
                    .padding(.trailing, 2)
                }
            }
            }
        }
    }

    /// The A–Z (or decade) scroller on the right edge; months are too many to index.
    private var showIndex: Bool { sort != .recent && sections.count > 3 }

    private func indexLabel(_ title: String) -> String {
        switch sort {
        case .year, .originalYear:
            if title == "Année inconnue" { return "?" }
            return "'" + String(title.suffix(2))
        default:
            return title
        }
    }

    private func grid(_ items: [Vinyl]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 18) {
            ForEach(items) { vinyl in
                NavigationLink(value: vinyl) {
                    VStack(alignment: .leading, spacing: 6) {
                        AlbumCover(url: vinyl.coverURL)
                            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                        Text(vinyl.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text([vinyl.artist, (sort == .originalYear ? vinyl.sortYear : vinyl.year).map(String.init)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { contextActions(vinyl) }
            }
        }
        .padding(.leading)
        .padding(.trailing, showIndex ? 30 : 16)
    }

    private func list(_ items: [Vinyl]) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { vinyl in
                NavigationLink(value: vinyl) {
                    ReleaseRow(release: Release(vinyl: vinyl), owned: false)
                        .padding(.leading)
                        .padding(.trailing, showIndex ? 30 : 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { contextActions(vinyl) }
                Divider().padding(.leading, 84)
            }
        }
    }

    @ViewBuilder
    private func contextActions(_ vinyl: Vinyl) -> some View {
        ListenMenuItem(artist: vinyl.artist, title: vinyl.title)
        NavigationLink(value: ArtistRoute(name: vinyl.artist)) {
            Label("Discographie de \(vinyl.artist)", systemImage: "music.mic")
        }
        Button(role: .destructive) { store.remove(vinyl) } label: {
            Label("Retirer de la collection", systemImage: "trash")
        }
    }

    private var optionsMenu: some View {
        Menu {
            collectionPicker
            Picker("Trier par", selection: $sort) {
                ForEach(Sort.allCases) { Text($0.label).tag($0) }
            }
            Picker("Affichage", selection: $layout) {
                Label("Pochettes", systemImage: "square.grid.2x2").tag(Layout.grid)
                Label("Liste", systemImage: "list.bullet").tag(Layout.list)
            }
            if !store.genres.isEmpty {
                Picker("Genre", selection: $genre) {
                    Text("Tous les genres").tag(String?.none)
                    ForEach(store.genres, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
        } label: {
            Image(systemName: genre == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .accessibilityLabel("Trier et filtrer")
        }
    }
}

/// A compact index on the right edge: tap or slide a finger to jump to a section.
private struct SectionIndex: View {
    let titles: [String]
    let label: (String) -> String
    let onSelect: (String) -> Void
    @State private var current: String?
    private let rowHeight: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            ForEach(titles, id: \.self) { title in
                Text(label(title))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(current == title ? Color.primary : Color.accentColor)
                    .frame(width: 22, height: rowHeight)
            }
        }
        .padding(.vertical, 4)
        .background(.ultraThinMaterial.opacity(current == nil ? 0 : 1), in: Capsule())
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let i = Int((drag.location.y - 4) / rowHeight)
                    let title = titles[min(max(i, 0), titles.count - 1)]
                    if title != current {
                        current = title
                        onSelect(title)
                    }
                }
                .onEnded { _ in current = nil }
        )
        .sensoryFeedback(.selection, trigger: current) { _, new in new != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Index")
        .accessibilityAdjustableAction { direction in
            let i = current.flatMap { titles.firstIndex(of: $0) } ?? -1
            let next = direction == .increment ? min(i + 1, titles.count - 1) : max(i - 1, 0)
            current = titles[next]
            onSelect(titles[next])
        }
    }
}
