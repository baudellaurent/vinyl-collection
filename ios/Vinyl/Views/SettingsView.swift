import SwiftUI

struct SettingsView: View {
    /// Value-based pages, so album links inside them reach the album page.
    enum Route: Hashable {
        case importDiscogs, sharedWithMe
        case sharedCollection(String)
    }

    @Environment(AuthManager.self) private var auth
    @Environment(CollectionStore.self) private var store
    @State private var confirmSignOut = false
    @State private var sharing = false
    @State private var sharingError: String?
    @AppStorage("searchCountry") private var country: PressingCountry = .all
    @AppStorage("searchSort") private var sort: DiscogsSort = .relevance
    @AppStorage(ListenService.storageKey) private var listenService: ListenService = .spotify

    var body: some View {
        NavigationStack {
            Form {
                Section("Compte") {
                    if auth.mode == .apple {
                        Label("Connecté avec Apple", systemImage: "apple.logo")
                        Text("Ta collection est rangée dans ton iCloud. Elle est la même sur cet iPhone et sur le site.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("Mode découverte", systemImage: "person.crop.circle.badge.questionmark")
                        Text("La collection reste sur cet iPhone. Connecte-toi avec Apple pour la retrouver partout.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if auth.mode == .apple {
                    Section("iCloud") {
                        Label(store.syncStatus.label, systemImage: store.syncStatus.systemImage)
                        if let active = store.activeShared {
                            LabeledContent("Collection utilisée", value: active.isNamed ? "Collection de \(active.displayName)" : "Collection commune")
                        }
                        LabeledContent("Vinyles", value: "\(store.vinyls.count)")
                        Button("Synchroniser maintenant") {
                            Task { await store.syncNow() }
                        }
                    }
                }

                Section {
                    NavigationLink(value: Route.importDiscogs) {
                        Label("Importer depuis Discogs", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("Import")
                } footer: {
                    Text("Depuis ton profil Discogs public ou le fichier CSV exporté par Discogs.")
                }

                if auth.mode == .apple {
                    Section {
                        Button {
                            shareCollection()
                        } label: {
                            HStack {
                                Label("Partager ma collection", systemImage: "person.2.badge.plus")
                                if sharing { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(sharing)
                        NavigationLink(value: Route.sharedWithMe) {
                            Label("Collections partagées avec moi", systemImage: "person.2")
                        }
                        if let sharingError {
                            Text(sharingError).font(.footnote).foregroundStyle(.red)
                        }
                    } header: {
                        Text("Famille et amis")
                    } footer: {
                        Text("Pour chaque proche, tu choisis : voir ta collection et tes envies, ou les modifier avec toi (collection commune du foyer). Tout reste dans ton iCloud.")
                    }
                }

                Section {
                    Picker("Écouter avec", selection: $listenService) {
                        ForEach(ListenService.allCases) { Text($0.name).tag($0) }
                    }
                } header: {
                    Text("Écoute")
                } footer: {
                    Text("Le bouton « Écouter » d’un album ouvre ce service, dans son app si elle est installée.")
                }

                Section {
                    Picker("Pays d’édition", selection: $country) {
                        ForEach(PressingCountry.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Tri des résultats", selection: $sort) {
                        ForEach(DiscogsSort.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Recherche")
                } footer: {
                    Text("Le pays filtre les pressages trouvés sur Discogs. Popularité : les albums que le plus de collectionneurs veulent.")
                }

                Section {
                    LabeledContent("Version", value: AppConfig.version)
                    Text("CLHV-Solutions · Données musicales : Discogs")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button("Se déconnecter", role: .destructive) { confirmSignOut = true }
                }
            }
            .navigationTitle("Réglages")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .importDiscogs: DiscogsImportView()
                case .sharedWithMe: SharedCollectionsView()
                case .sharedCollection(let id): SharedCollectionDetailView(id: id)
                }
            }
            .libraryDestinations()
            .confirmationDialog(
                auth.mode == .apple
                    ? "Ta collection reste dans ton iCloud. La copie sur cet iPhone sera effacée."
                    : "La collection du mode découverte sera effacée.",
                isPresented: $confirmSignOut,
                titleVisibility: .visible
            ) {
                Button("Se déconnecter", role: .destructive) {
                    store.deactivate(wipe: true)
                    auth.signOut()
                }
            }
        }
    }
}

extension SettingsView {
    private func shareCollection() {
        sharing = true
        sharingError = nil
        Task {
            defer { sharing = false }
            do {
                CollectionSharing.present(try await CollectionSharing.share())
            } catch {
                sharingError = CollectionSharing.message(for: error)
            }
        }
    }
}
