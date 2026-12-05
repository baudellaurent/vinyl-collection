import SwiftUI

struct AlbumDetailView: View {
    @Environment(CollectionStore.self) private var store
    let release: Release
    var barcode: String? = nil

    @State private var notes = ""
    @State private var notesLoaded = false
    @State private var confirmRemove = false
    @State private var errorMessage: String?
    @State private var added = 0
    @State private var showTracks = false
    @State private var details: ReleaseDetails?
    @State private var tracksLoading = false
    @State private var tracksError: String?
    @State private var price: DiscogsPrice?
    @State private var priceState: PriceState = .loading

    enum PriceState { case loading, loaded, unavailable }
    @FocusState private var notesFocused: Bool

    private var owned: Vinyl? {
        store.owned(release) ?? barcode.flatMap(store.owned(barcode:))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                AlbumCover(url: release.coverURL, cornerRadius: 14)
                    .frame(maxWidth: 320)
                    .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
                    .padding(.top, 12)

                priceLine

                VStack(spacing: 6) {
                    Button(action: toggleTracks) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(release.displayTitle)
                                .font(.title2.bold())
                                .multilineTextAlignment(.center)
                            Image(systemName: showTracks ? "chevron.up.circle.fill" : "music.note.list")
                                .font(.callout)
                                .foregroundStyle(.tint)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(showTracks ? "Masquer les titres" : "Afficher les titres")
                    NavigationLink(value: ArtistRoute(name: release.artist)) {
                        HStack(spacing: 4) {
                            Text(release.artist)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .font(.title3)
                    }
                    .accessibilityHint("Voir la discographie")
                    facts
                }

                if showTracks {
                    tracksSection
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                actions

                if let owned {
                    ownedSection(owned)
                }

                ListenButton(artist: release.artist, title: release.displayTitle)
            }
            .padding()
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background {
            AlbumCover(url: release.coverURL, cornerRadius: 0)
                .scaledToFill()
                .blur(radius: 60)
                .opacity(0.35)
                .ignoresSafeArea()
        }
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: added)
        .confirmationDialog("Retirer ce vinyle de ta collection ?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Retirer", role: .destructive) {
                if let owned { store.remove(owned) }
            }
        }
        .alert("Impossible d’ajouter", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            if !notesLoaded { notes = owned?.notes ?? ""; notesLoaded = true }
        }
        .task { await loadPrice() }
        .onDisappear(perform: saveNotes)
        .onChange(of: notesFocused) { _, focused in if !focused { saveNotes() } }
    }

    private var originalYear: Int? {
        details?.originalYear ?? owned?.originalYear ?? release.originalYear
    }

    private var tracksSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Titres").font(.headline).padding(.bottom, 8)
            if tracksLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else if let tracksError {
                Text(tracksError).font(.callout).foregroundStyle(.secondary)
            } else if let tracks = details?.tracklist, !tracks.isEmpty {
                ForEach(tracks) { track in
                    if track.heading {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 10)
                            .padding(.bottom, 4)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(track.position)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .leading)
                            Text(track.title).font(.body)
                            Spacer(minLength: 8)
                            Text(track.duration)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                Text("Discogs ne donne pas la liste des titres de cet album.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func toggleTracks() {
        withAnimation(.snappy) { showTracks.toggle() }
        guard showTracks, details == nil, !tracksLoading else { return }
        let id = owned?.discogsID ?? release.id
        guard id.allSatisfy(\.isNumber) else {
            tracksError = "Cet album n’a pas de fiche Discogs."
            return
        }
        tracksLoading = true
        tracksError = nil
        Task {
            defer { tracksLoading = false }
            do {
                let found = try await APIClient.shared.details(id: id, type: owned == nil ? release.type : nil, title: release.displayTitle)
                details = found
                if var vinyl = owned, vinyl.originalYear == nil {
                    Enrichment.apply(found, to: &vinyl)
                    store.update(vinyl)
                }
            } catch {
                tracksError = error.localizedDescription
            }
        }
    }

    /// Market price under the cover: from the album's Discogs page, opens the
    /// copies for sale there.
    @ViewBuilder
    private var priceLine: some View {
        switch priceState {
        case .loading:
            Text("Prix Discogs…").font(.footnote).foregroundStyle(.secondary).redacted(reason: .placeholder)
        case .unavailable:
            EmptyView()
        case .loaded:
            if let summary = price?.summary {
                let label = Label(summary, systemImage: "eurosign.circle")
                    .font(.subheadline.weight(.medium))
                VStack(spacing: 2) {
                    if let url = price?.url {
                        Link(destination: url) { label }
                    } else {
                        label
                    }
                    Text(price?.scope == "main_release" ? "Prix Discogs de l’édition principale" : "Prix Discogs de ce pressage")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Label("Aucun exemplaire en vente sur Discogs", systemImage: "eurosign.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func loadPrice() async {
        guard price == nil else { return }
        let id = owned?.discogsID ?? release.id
        guard id.allSatisfy(\.isNumber), !id.isEmpty else {
            priceState = .unavailable
            return
        }
        do {
            price = try await APIClient.shared.price(id: id, type: owned == nil ? release.type : nil, title: release.displayTitle)
            priceState = .loaded
        } catch {
            priceState = .unavailable
        }
    }

    private var facts: some View {
        HStack(spacing: 12) {
            if let year = release.year { Text(String(year)) }
            if let originalYear, originalYear != release.year {
                Text("Original \(String(originalYear))")
            }
            if let genre = release.genre { Text(genre) }
            if let rating = release.rating, rating > 0 { RatingView(rating: rating, count: release.ratingCount) }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var actions: some View {
        if owned != nil {
            HStack {
                Label("Dans ta collection", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.headline)
                Spacer()
                Button(role: .destructive) { confirmRemove = true } label: {
                    Label("Retirer", systemImage: "trash")
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            Button {
                do {
                    try Library.add(release, barcode: barcode, to: store)
                    added += 1
                } catch {
                    errorMessage = error.localizedDescription
                }
            } label: {
                Label("Ajouter à ma collection", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)

            if let wish = store.wish(for: release) {
                Button {
                    store.removeWish(wish)
                } label: {
                    Label("Dans mes envies", systemImage: "heart.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Retire l’album de ta liste d’envies")
            } else {
                Button {
                    store.addWish(release)
                    added += 1
                } label: {
                    Label("Je le veux", systemImage: "heart")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func ownedSection(_ vinyl: Vinyl) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ajouté le \(vinyl.addedAt.formatted(date: .long, time: .omitted))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Mes notes").font(.headline)
            TextField("État, pressage, où je l’ai trouvé…", text: $notes, axis: .vertical)
                .lineLimit(3...8)
                .focused($notesFocused)
                .padding(10)
                .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func saveNotes() {
        guard notesLoaded, var vinyl = owned else { return }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (vinyl.notes ?? "") else { return }
        vinyl.notes = trimmed.isEmpty ? nil : trimmed
        store.update(vinyl)
    }
}
