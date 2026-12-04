import SwiftUI

/// Sort orders understood by the server (search and discography).
enum DiscogsSort: String, CaseIterable, Identifiable {
    case relevance, date, weighted
    var id: String { rawValue }
    var label: String {
        switch self {
        case .relevance: return "Pertinence"
        case .date: return "Date"
        case .weighted: return "Popularité"
        }
    }
}

struct SearchView: View {
    @Environment(CollectionStore.self) private var store
    @State private var artist = ""
    @State private var album = ""
    @AppStorage("searchSort") private var sort: DiscogsSort = .relevance
    @State private var results: [Release] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searched = false
    @FocusState private var focus: Field?

    enum Field { case artist, album }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Artiste", text: $artist)
                        .focused($focus, equals: .artist)
                        .submitLabel(.next)
                        .onSubmit { focus = .album }
                    TextField("Album", text: $album)
                        .focused($focus, equals: .album)
                        .submitLabel(.search)
                        .onSubmit { Task { await run(reset: true) } }
                    Picker("Tri", selection: $sort) {
                        ForEach(DiscogsSort.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Button {
                        Task { await run(reset: true) }
                    } label: {
                        Label("Rechercher sur Discogs", systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(artist.isEmpty && album.isEmpty)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }

                if !results.isEmpty {
                    Section("Résultats") {
                        ForEach(results) { release in
                            NavigationLink(value: release) {
                                ReleaseRow(release: release, owned: store.owned(release) != nil)
                            }
                        }
                        if hasMore {
                            Button {
                                Task { await run(reset: false) }
                            } label: {
                                HStack {
                                    Text("Plus de résultats")
                                    if isLoading { Spacer(); ProgressView() }
                                }
                            }
                            .disabled(isLoading)
                        }
                    }
                } else if searched && !isLoading && errorMessage == nil {
                    ContentUnavailableView("Aucun résultat", systemImage: "magnifyingglass", description: Text("Vérifie l’orthographe ou essaie avec moins de mots."))
                }

                if isLoading && results.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
            }
            .navigationTitle("Recherche")
            .onChange(of: sort) { _, _ in
                if searched { Task { await run(reset: true) } }
            }
            .libraryDestinations()
        }
    }

    private func run(reset: Bool) async {
        guard !(artist.isEmpty && album.isEmpty), !isLoading else { return }
        focus = nil
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let nextPage = reset ? 1 : page + 1
        do {
            let response = try await APIClient.shared.search(artist: artist, album: album, page: nextPage, sort: sort.rawValue)
            results = reset ? response.results : results + response.results
            page = nextPage
            hasMore = response.hasMore ?? false
            searched = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
