import SwiftUI

struct RecommendationsView: View {
    @Environment(CollectionStore.self) private var store
    @Environment(AuthManager.self) private var auth
    @State private var data: Recommendations?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var loadedFor: Int?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Pour toi")
                .refreshable { await load() }
                .task(id: store.vinyls.count) {
                    // Recompute when the collection changes
                    if loadedFor != store.vinyls.count { await load() }
                }
                .libraryDestinations()
        }
    }

    @ViewBuilder
    private var content: some View {
        if auth.mode == .guest {
            ContentUnavailableView(
                "Avec un compte Apple",
                systemImage: "sparkles",
                description: Text("Les recommandations s’appuient sur ta vraie collection. Connecte-toi avec Apple pour en profiter.")
            )
        } else if store.vinyls.isEmpty {
            ContentUnavailableView(
                "Ajoute quelques vinyles",
                systemImage: "sparkles",
                description: Text("Les suggestions apparaissent dès que ta collection contient des albums.")
            )
        } else if let data, !(data.byArtist.isEmpty && data.byGenre.isEmpty && data.byDiscovery.isEmpty) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let profile = data.profile { profileView(profile) }
                    shelf("Tes artistes", subtitle: "L’album qui te manque chez eux", data.byArtist)
                    shelf("Dans tes genres", subtitle: "Les classiques de ce que tu écoutes", data.byGenre)
                    shelf("À découvrir", subtitle: "De nouveaux artistes pour toi", data.byDiscovery)
                }
                .padding(.vertical)
            }
        } else if isLoading {
            ProgressView("On fouille les bacs…")
        } else if let errorMessage {
            ContentUnavailableView {
                Label("Pas de suggestions pour l’instant", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Réessayer") { Task { await load() } }
            }
        } else {
            ContentUnavailableView("Pas encore de suggestions", systemImage: "sparkles")
        }
    }

    private func profileView(_ profile: Recommendations.Profile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ton profil").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(profile.genres ?? [], id: \.self) { genre in
                        Text("\(genre.name) \(genre.pct) %")
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.tint.opacity(0.15), in: Capsule())
                    }
                    if let decade = profile.topDecade {
                        Text("Années \(String(decade))")
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.secondary.opacity(0.15), in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func shelf(_ title: String, subtitle: String, _ items: [Release]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.title3.bold())
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { release in
                            NavigationLink(value: release) {
                                card(release)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    private func card(_ release: Release) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AlbumCover(url: release.coverURL)
                .frame(width: 150, height: 150)
                .overlay(alignment: .topTrailing) {
                    if store.owned(release) != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.white, .green)
                            .font(.title3)
                            .padding(6)
                    }
                }
            Text(release.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(release.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if let reason = release.reason {
                Text(reason).font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
            }
        }
        .frame(width: 150)
    }

    private func load() async {
        guard auth.mode == .apple, !store.vinyls.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            data = try await APIClient.shared.recommendations(for: store.vinyls)
            loadedFor = store.vinyls.count
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
