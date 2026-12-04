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

                VStack(spacing: 6) {
                    Text(release.displayTitle)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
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

                actions

                if let owned {
                    ownedSection(owned)
                }

                Link(destination: appleMusicURL) {
                    Label("Écouter sur Apple Music", systemImage: "music.note")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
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
        .onDisappear(perform: saveNotes)
        .onChange(of: notesFocused) { _, focused in if !focused { saveNotes() } }
    }

    private var facts: some View {
        HStack(spacing: 12) {
            if let year = release.year { Text(String(year)) }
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

    private var appleMusicURL: URL {
        let term = "\(release.artist) \(release.displayTitle)"
        var components = URLComponents(string: "https://music.apple.com/search")!
        components.queryItems = [URLQueryItem(name: "term", value: term)]
        return components.url!
    }
}
