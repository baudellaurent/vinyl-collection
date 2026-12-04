import SwiftUI

/// Albums the user wants. Adding one to the collection removes it from here.
struct WishlistView: View {
    @Environment(CollectionStore.self) private var store
    @State private var added = 0

    var body: some View {
        List {
            ForEach(store.wishes) { wish in
                NavigationLink(value: wish.release) {
                    ReleaseRow(release: wish.release, owned: false)
                }
                .swipeActions(edge: .leading) {
                    Button {
                        if (try? Library.add(wish.release, to: store)) != nil { added += 1 }
                    } label: {
                        Label("Je l’ai", systemImage: "checkmark.circle")
                    }
                    .tint(.green)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { store.removeWish(wish) } label: {
                        Label("Retirer", systemImage: "heart.slash")
                    }
                }
            }
        }
        .overlay {
            if store.wishes.isEmpty {
                ContentUnavailableView(
                    "Aucune envie pour l’instant",
                    systemImage: "heart",
                    description: Text("Touche « Je le veux » sur la fiche d’un album pour le garder en tête chez le disquaire.")
                )
            }
        }
        .navigationTitle("Mes envies")
        .sensoryFeedback(.success, trigger: added)
    }
}
