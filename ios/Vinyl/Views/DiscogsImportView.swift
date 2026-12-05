import SwiftUI
import UniformTypeIdentifiers

/// Réglages → Importer depuis Discogs.
struct DiscogsImportView: View {
    @Environment(CollectionStore.self) private var store
    @AppStorage("discogsUsername") private var username = ""
    @State private var vinylOnly = true
    @State private var includeWants = true
    @State private var running = false
    @State private var progress = ""
    @State private var summary: String?
    @State private var errorMessage: String?
    @State private var pickingFile = false
    @State private var done = 0
    @FocusState private var usernameFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Nom d’utilisateur Discogs", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($usernameFocused)
                    .onSubmit(importProfile)
                Toggle("Aussi ma liste d’envies (wantlist)", isOn: $includeWants)
                Button(action: importProfile) {
                    Label("Importer ma collection Discogs", systemImage: "square.and.arrow.down")
                }
                .disabled(running || username.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text("Depuis ton profil")
            } footer: {
                Text("Ta collection doit être publique sur Discogs (Réglages Discogs → Confidentialité). Sinon, utilise le fichier CSV ci-dessous.")
            }

            Section {
                Button {
                    pickingFile = true
                } label: {
                    Label("Choisir le fichier CSV…", systemImage: "doc.text")
                }
                .disabled(running)
            } header: {
                Text("Depuis un fichier")
            } footer: {
                Text("Sur discogs.com : Collection → Exporter. Fonctionne aussi pour une collection privée. Les pochettes et les années d’origine arrivent ensuite petit à petit.")
            }

            Section {
                Toggle("Vinyles uniquement", isOn: $vinylOnly)
            } footer: {
                Text("Ignore les CD, cassettes et fichiers de ta collection Discogs. Les disques déjà présents sont ignorés : tu peux relancer l’import sans créer de doublons.")
            }

            if running {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(progress).foregroundStyle(.secondary)
                    }
                }
            }
            if let summary {
                Section {
                    Label(summary, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Importer depuis Discogs")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: done)
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
            importFile(result)
        }
    }

    private func importProfile() {
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !running else { return }
        start()
        Task {
            defer { running = false }
            do {
                let result = try await DiscogsImport.fromProfile(
                    username: name, vinylOnly: vinylOnly, includeWants: includeWants, store: store
                ) { progress = $0 }
                finish(result)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        start()
        defer { running = false }
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                throw DiscogsImport.ImportError.notDiscogsCSV
            }
            finish(try DiscogsImport.fromCSV(text, vinylOnly: vinylOnly, store: store))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func start() {
        usernameFocused = false
        running = true
        progress = "Import en cours…"
        summary = nil
        errorMessage = nil
    }

    private func finish(_ result: DiscogsImport.Result) {
        var parts = ["\(result.imported) vinyle\(result.imported > 1 ? "s" : "") ajouté\(result.imported > 1 ? "s" : "")"]
        if result.skipped > 0 { parts.append("\(result.skipped) déjà présent\(result.skipped > 1 ? "s" : "")") }
        if result.notVinyl > 0 { parts.append("\(result.notVinyl) hors vinyle ignoré\(result.notVinyl > 1 ? "s" : "")") }
        if result.wishes > 0 { parts.append("\(result.wishes) envie\(result.wishes > 1 ? "s" : "")") }
        summary = parts.joined(separator: " · ")
        done += 1
    }
}
