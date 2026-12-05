import SwiftUI
import WidgetKit

@main
struct VinylApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var auth = AuthManager()
    @State private var store = CollectionStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(store)
        }
    }
}

struct RootView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(CollectionStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var shared = SharedCollections.shared

    var body: some View {
        Group {
            if let mode = auth.mode {
                MainTabView()
                    .task(id: mode) {
                        store.onPersist = WidgetBridge.publish
                        store.activate(scope: mode)
                        WidgetBridge.publish(store.vinyls)
                        await auth.verifyAppleCredential()
                        await Enrichment.run(store: store)
                    }
            } else {
                LoginView()
            }
        }
        .alert(
            "Collection partagée",
            isPresented: Binding(get: { shared.justAccepted != nil }, set: { if !$0 { shared.justAccepted = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(shared.justAcceptedCanEdit
                 ? "\(shared.justAccepted ?? "") partage sa collection avec toi, et tu peux la modifier. Pour en faire ta collection principale, touche le bouton de tri (en haut à droite de ta collection) puis « Collection »."
                 : "\(shared.justAccepted ?? "") partage sa collection avec toi. Retrouve-la dans Réglages → Collections partagées avec moi.")
        }
        .onChange(of: scenePhase) { _, phase in
            // Back in the app: pick up what changed elsewhere (website, iPad…)
            if phase == .active, auth.mode == .apple { Task { await store.syncNow() } }
        }
        .onChange(of: auth.mode) { _, newMode in
            if newMode == nil {
                store.deactivate()
                WidgetBridge.clear()
            }
        }
    }
}

enum AppTab: Hashable {
    case collection, scanner, search, forYou, settings
}

struct MainTabView: View {
    @State private var tab: AppTab = .collection

    var body: some View {
        TabView(selection: $tab) {
            CollectionView(selectedTab: $tab)
                .tabItem { Label("Collection", systemImage: "square.grid.2x2") }
                .tag(AppTab.collection)

            ScannerView()
                .tabItem { Label("Scanner", systemImage: "barcode.viewfinder") }
                .tag(AppTab.scanner)

            SearchView()
                .tabItem { Label("Recherche", systemImage: "magnifyingglass") }
                .tag(AppTab.search)

            RecommendationsView()
                .tabItem { Label("Pour toi", systemImage: "sparkles") }
                .tag(AppTab.forYou)

            SettingsView()
                .tabItem { Label("Réglages", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
    }
}

extension View {
    /// Destinations reachable from any tab: album detail and artist discography.
    func libraryDestinations() -> some View {
        navigationDestination(for: Release.self) { AlbumDetailView(release: $0) }
            .navigationDestination(for: Vinyl.self) { AlbumDetailView(release: Release(vinyl: $0), barcode: $0.barcode) }
            .navigationDestination(for: ArtistRoute.self) { DiscographyView(artist: $0.name) }
    }
}

/// Keeps the "Album du jour" widget in step with the collection.
enum WidgetBridge {
    static func publish(_ vinyls: [Vinyl]) {
        let albums = vinyls.prefix(1000).map {
            WidgetSnapshot.Album(id: $0.id, title: $0.title, artist: $0.artist,
                                 year: $0.year, coverURL: $0.coverURL)
        }
        WidgetSnapshot(total: vinyls.count, albums: Array(albums)).write()
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func clear() {
        WidgetSnapshot.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
