import SwiftUI

struct SettingsView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(CollectionStore.self) private var store
    @State private var confirmSignOut = false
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
                        LabeledContent("Vinyles", value: "\(store.vinyls.count)")
                        Button("Synchroniser maintenant") {
                            Task { await store.syncNow() }
                        }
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

                Section("Serveur") {
                    NavigationLink("Adresse du serveur") { ServerSettingsView() }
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

/// Where the VPS API lives. Prefilled at build time, editable for tests.
struct ServerSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = AppConfig.apiBaseURL?.absoluteString ?? ""
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("https://exemple.fr/vinyl-collection/api", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("L’adresse de l’API du site, se terminant par /api.")
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .navigationTitle("Serveur")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") {
                    let trimmed = address.trimmingCharacters(in: .whitespaces)
                    guard let url = URL(string: trimmed), let scheme = url.scheme, ["https", "http"].contains(scheme), url.host != nil else {
                        error = "Adresse invalide."
                        return
                    }
                    AppConfig.apiBaseURL = url
                    dismiss()
                }
            }
        }
    }
}
