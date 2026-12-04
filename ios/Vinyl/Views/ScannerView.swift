import SwiftUI
import VisionKit

struct ScannerView: View {
    enum Lookup: Equatable {
        case idle
        case loading(String)
        case found(Release, code: String)
        case notFound(String)
        case failed(String)
    }

    @Environment(CollectionStore.self) private var store
    @State private var lookup: Lookup = .idle
    @State private var lastCode: String?
    @State private var manualCode = ""
    @State private var batchMode = false
    @State private var batchCount = 0
    @State private var feedback = 0
    @State private var errorFeedback = 0
    @FocusState private var codeFieldFocused: Bool

    private var scannerAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if scannerAvailable {
                    BarcodeScanner(onCode: handle(code:))
                        .ignoresSafeArea(edges: .top)
                } else {
                    manualEntry
                }

                VStack(spacing: 12) {
                    if batchMode {
                        Label("Mode lot : \(batchCount) ajouté\(batchCount > 1 ? "s" : "")", systemImage: "square.stack.3d.up")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.thinMaterial, in: Capsule())
                    }
                    resultCard
                }
                .padding()
                .animation(.spring(duration: 0.3), value: lookup)
            }
            .navigationTitle("Scanner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle(isOn: $batchMode) {
                        Label("Mode lot", systemImage: "square.stack.3d.up")
                    }
                    .toggleStyle(.button)
                    .accessibilityHint("Ajoute automatiquement chaque disque scanné")
                }
            }
            .onChange(of: batchMode) { _, on in if on { batchCount = 0 } }
            .sensoryFeedback(.success, trigger: feedback)
            .sensoryFeedback(.error, trigger: errorFeedback)
            .libraryDestinations()
        }
    }

    // MARK: Result card

    @ViewBuilder
    private var resultCard: some View {
        switch lookup {
        case .idle:
            if scannerAvailable {
                Text("Vise le code-barres au dos de la pochette")
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.thinMaterial, in: Capsule())
            }
        case .loading(let code):
            card {
                HStack {
                    ProgressView()
                    Text("Recherche de \(code)…")
                    Spacer()
                }
            }
        case .found(let release, let code):
            card { foundContent(release, code: code) }
        case .notFound(let code):
            card {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Aucun album pour \(code)", systemImage: "questionmark.circle")
                        .font(.headline)
                    Text("Essaie la recherche par nom dans l’onglet Recherche.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Scanner un autre disque", action: reset)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .failed(let message):
            card {
                VStack(alignment: .leading, spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle").font(.subheadline)
                    Button("Réessayer", action: reset)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func foundContent(_ release: Release, code: String) -> some View {
        let owned = store.owned(release) ?? store.owned(barcode: code)
        return VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: release) {
                HStack(spacing: 12) {
                    AlbumCover(url: release.coverURL, cornerRadius: 8).frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(release.displayTitle).font(.headline).lineLimit(2)
                        Text([release.artist, release.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            if owned != nil {
                Label("Déjà dans ta collection", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline.weight(.semibold))
                Button("Scanner un autre disque", action: reset)
            } else {
                HStack {
                    Button {
                        add(release, code: code)
                    } label: {
                        Label("Ajouter", systemImage: "plus.circle.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Ignorer", action: reset).buttonStyle(.bordered)
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding()
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Manual entry (simulator, iPad without camera, damaged barcode)

    private var manualEntry: some View {
        VStack(spacing: 16) {
            Image(systemName: "barcode")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text(DataScannerViewController.isSupported
                 ? "Autorise l’accès à la caméra dans Réglages pour scanner."
                 : "Cet appareil ne peut pas scanner. Tape le code-barres :")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack {
                TextField("Code-barres (EAN)", text: $manualCode)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .focused($codeFieldFocused)
                    .onSubmit { handle(code: manualCode) }
                Button("Chercher") { handle(code: manualCode) }
                    .buttonStyle(.borderedProminent)
                    .disabled(manualCode.count < 6)
            }
            .frame(maxWidth: 420)
            Spacer()
        }
        .padding(.top, 60)
        .padding(.horizontal)
    }

    // MARK: Actions

    private func handle(code: String) {
        let code = code.trimmingCharacters(in: .whitespaces)
        guard code.count >= 6, code != lastCode else { return }
        if case .loading = lookup { return }
        lastCode = code
        codeFieldFocused = false
        lookup = .loading(code)
        Task {
            do {
                let result = try await APIClient.shared.lookup(barcode: code)
                guard let album = result.album, result.found else {
                    lookup = .notFound(code)
                    errorFeedback += 1
                    return
                }
                lookup = .found(album, code: code)
                if batchMode, store.owned(album) == nil, store.owned(barcode: code) == nil {
                    add(album, code: code)
                } else {
                    feedback += 1
                }
            } catch {
                lookup = .failed(error.localizedDescription)
                errorFeedback += 1
            }
        }
    }

    private func add(_ release: Release, code: String) {
        do {
            try Library.add(release, barcode: code, to: store)
            feedback += 1
            if batchMode {
                batchCount += 1
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    reset()
                }
            }
        } catch {
            lookup = .failed(error.localizedDescription)
            errorFeedback += 1
        }
    }

    private func reset() {
        lookup = .idle
        lastCode = nil
        manualCode = ""
    }
}

/// VisionKit live barcode scanner.
struct BarcodeScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if !controller.isScanning { try? controller.startScanning() }
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    onCode(value)
                    return
                }
            }
        }
    }
}
