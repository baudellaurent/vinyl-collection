import SwiftUI

/// An artist's albums ranked by Discogs community rating.
struct DiscographyView: View {
    @Environment(CollectionStore.self) private var store
    let artist: String

    @State private var releases: [Release] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var sort: DiscogsSort = .weighted

    private var ownedCount: Int {
        releases.filter { store.owned($0) != nil }.count
    }

    var body: some View {
        List {
            if !releases.isEmpty {
                Section {
                    Label("\(ownedCount) album\(ownedCount > 1 ? "s" : "") de cette liste dans ta collection", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(releases) { release in
                    NavigationLink(value: release) {
                        ReleaseRow(release: release, owned: store.owned(release) != nil, rank: release.rank)
                    }
                    .contextMenu { ListenMenuItem(artist: release.artist, title: release.displayTitle) }
                }
                if hasMore {
                    Button {
                        Task { await load(reset: false) }
                    } label: {
                        HStack {
                            Text("Voir plus")
                            if isLoading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isLoading)
                }
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .overlay {
            if isLoading && releases.isEmpty {
                ProgressView("Classement des albums…")
            } else if !isLoading && releases.isEmpty && errorMessage == nil {
                ContentUnavailableView("Aucun album trouvé", systemImage: "music.mic")
            }
        }
        .navigationTitle(artist)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Classer par", selection: $sort) {
                        Text("Popularité").tag(DiscogsSort.weighted)
                        Text("Date").tag(DiscogsSort.date)
                        Text("Pertinence").tag(DiscogsSort.relevance)
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .accessibilityLabel("Classer")
                }
            }
        }
        .task { if releases.isEmpty { await load(reset: true) } }
        .onChange(of: sort) { _, _ in Task { await load(reset: true) } }
        .refreshable { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let nextPage = reset ? 1 : page + 1
        do {
            let response = try await APIClient.shared.discography(artist: artist, page: nextPage, sort: sort.rawValue)
            releases = reset ? response.releases : releases + response.releases
            page = nextPage
            hasMore = response.hasMore ?? false
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
