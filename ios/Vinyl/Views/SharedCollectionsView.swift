import SwiftUI

/// Réglages → Collections partagées avec moi.
struct SharedCollectionsView: View {
    @Environment(CollectionStore.self) private var store
    @State private var shared = SharedCollections.shared

    var body: some View {
        List {
            ForEach(shared.collections) { collection in
                NavigationLink(value: SettingsView.Route.sharedCollection(collection.id)) {
                    HStack(spacing: 12) {
                        AlbumCover(url: collection.vinyls.first?.coverURL, cornerRadius: 6)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(collection.ownerName).font(.headline)
                            Text("\(collection.vinyls.count) vinyle\(collection.vinyls.count > 1 ? "s" : "")"
                                 + (collection.wishes.isEmpty ? "" : " · \(collection.wishes.count) envie\(collection.wishes.count > 1 ? "s" : "")")
                                 + (collection.canEdit ? " · modifiable" : ""))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button(role: .destructive) {
                        if store.activeShared?.ownerName == collection.zoneID.ownerName { store.use(nil) }
                        Task { await shared.leave(collection) }
                    } label: {
                        Label("Ne plus voir", systemImage: "person.crop.circle.badge.minus")
                    }
                }
            }
            if let error = shared.errorMessage {
                Label(error, systemImage: "exclamationmark.icloud").foregroundStyle(.orange)
            }
        }
        .overlay {
            if shared.collections.isEmpty && !shared.isLoading && shared.errorMessage == nil {
                ContentUnavailableView(
                    "Aucune collection partagée",
                    systemImage: "person.2",
                    description: Text("Quand un proche partage sa collection Vinyl avec toi, ouvre le lien de l’invitation sur cet iPhone : elle apparaîtra ici.")
                )
            } else if shared.isLoading && shared.collections.isEmpty {
                ProgressView()
            }
        }
        .navigationTitle("Partagées avec moi")
        .refreshable { await shared.refresh() }
        .task { await shared.refresh() }
    }
}

/// Someone else's collection, read-only, with their wishlist for gift ideas.
struct SharedCollectionDetailView: View {
    let id: String
    @Environment(CollectionStore.self) private var store
    @State private var shared = SharedCollections.shared
    @State private var showWishes = false
    @State private var copyResult: String?

    var body: some View {
        if let collection = shared.collection(id: id) {
            ScrollView {
                Picker("Afficher", selection: $showWishes) {
                    Text("Collection (\(collection.vinyls.count))").tag(false)
                    Text("Envies (\(collection.wishes.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 18) {
                    if showWishes {
                        ForEach(collection.wishes) { wish in
                            NavigationLink(value: wish.release) { tile(wish.release) }.buttonStyle(.plain)
                        }
                    } else {
                        ForEach(collection.vinyls) { vinyl in
                            NavigationLink(value: Release(vinyl: vinyl)) { tile(Release(vinyl: vinyl)) }.buttonStyle(.plain)
                        }
                    }
                }
                .padding()

                if showWishes && collection.wishes.isEmpty {
                    Text("Aucune envie pour l’instant.").foregroundStyle(.secondary).padding()
                }
            }
            .navigationTitle(collection.ownerName)
            .refreshable { await shared.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { actions(collection) }
            }
            .alert("Copie terminée", isPresented: Binding(get: { copyResult != nil }, set: { if !$0 { copyResult = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(copyResult ?? "")
            }
        } else {
            ContentUnavailableView("Collection introuvable", systemImage: "person.crop.circle.badge.xmark")
        }
    }

    private func actions(_ collection: SharedCollection) -> some View {
        let inUse = store.activeShared?.ownerName == collection.zoneID.ownerName
        return Menu {
            if collection.canEdit {
                if inUse {
                    Button { store.use(nil) } label: {
                        Label("Revenir à ma collection", systemImage: "person")
                    }
                } else {
                    Button { store.use(collection.asActive) } label: {
                        Label("Utiliser comme collection principale", systemImage: "person.2")
                    }
                }
            }
            Button {
                if let result = store.copyToOwnCollection(collection.vinyls) {
                    copyResult = "\(result.imported) vinyle\(result.imported > 1 ? "s" : "") copié\(result.imported > 1 ? "s" : "") dans ta collection"
                        + (result.skipped > 0 ? ", \(result.skipped) déjà présent\(result.skipped > 1 ? "s" : "")." : ".")
                }
            } label: {
                Label("Copier dans ma collection", systemImage: "square.on.square")
            }
            .disabled(store.activeShared != nil)
        } label: {
            Image(systemName: "ellipsis.circle").accessibilityLabel("Options")
        }
    }

    private func tile(_ release: Release) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AlbumCover(url: release.coverURL)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            Text(release.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text([release.artist, (release.originalYear ?? release.year).map(String.init)].compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}
