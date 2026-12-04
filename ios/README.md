# Vinyl — app iPhone / iPad

App SwiftUI (iOS 17+). La collection de chaque compte Apple est dans **son** iCloud
(base privée CloudKit), avec le même format que le site : les deux restent synchronisés.
Le VPS ne sert qu'à la recherche Discogs, la discographie, les recommandations et la
vérification de la connexion Apple.

## Mise en route (une fois)

1. Ouvrir `Vinyl.xcodeproj` dans Xcode.
2. Cible **Vinyl → Signing & Capabilities** : choisir ton équipe (compte Apple Developer).
   Si `com.clhv.vinyl` est déjà pris, change le Bundle Identifier.
3. Vérifier que les capacités sont actives : **Sign in with Apple**, **iCloud → CloudKit**
   avec le conteneur `iCloud.com.clhv.vinyl`, **Push Notifications** (utilisé par la synchro),
   **App Groups** avec `group.com.clhv.vinyl` (partagé avec le widget).
   Le conteneur doit être le même que `CLOUDKIT_CONTAINER` côté serveur.
   Faire de même pour la cible **VinylWidget** (même équipe, App Group `group.com.clhv.vinyl`).
   Si tu changes le Bundle Identifier, garde celui du widget comme suffixe (`….widget`).
4. **Build Settings → VINYL_API_BASE_URL** : l'adresse de l'API du site,
   par ex. `https://ton-domaine/vinyl-collection/api` (modifiable aussi dans l'app :
   Réglages → Serveur).
5. Côté serveur, ajouter le Bundle Identifier à `APPLE_CLIENT_IDS`
   (sinon la connexion Apple répond 401).
6. Dans **CloudKit Console → Import Schema…**, importer `CloudKit/schema.ckdb`
   (types `Vinyl` et `Wish`). Sans eux, le site ne peut rien enregistrer dans iCloud.

## Architecture

| Fichier | Rôle |
|---|---|
| `Model/Vinyl.swift` | Un vinyle et sa conversion en enregistrement CloudKit (`Vinyl`, zone `Collection`) |
| `Model/Release.swift` | Les albums renvoyés par le serveur (Discogs), décodage tolérant |
| `Services/CollectionStore.swift` | Copie locale (fichier JSON), source de vérité des écrans |
| `Services/CloudSync.swift` | Synchro iCloud avec `CKSyncEngine` (envoi, réception, conflits : la version iCloud gagne) |
| `Services/APIClient.swift` | Appels au VPS avec le jeton de session |
| `Services/AuthManager.swift` | Connexion Apple, mode découverte, révocation |
| `Model/Wish.swift` | Liste d'envies (`Wish`, même zone iCloud ; ignorée par le site) |
| `Views/` | Collection, Scanner (VisionKit), Recherche, Discographie, Pour toi, Réglages, Envies, Statistiques (Swift Charts) |
| `Intents/VinylIntents.swift` | Siri et Raccourcis : « Est-ce que j'ai … dans Vinyl ? », nombre de vinyles, un vinyle au hasard |
| `Shared/WidgetSnapshot.swift` | Titres et pochettes partagés avec le widget via l'App Group |
| `VinylWidget/` | Widget « Album du jour » (écran d'accueil petit/moyen, écran verrouillé) |

Un album est retiré de la liste d'envies dès qu'il est ajouté à la collection. Le widget ne lit
jamais iCloud : l'app lui écrit un instantané à chaque changement.

Mode **« Essayer sans compte »** : collection locale à l'iPhone, rien n'est envoyé dans iCloud.

## Tester dans le simulateur sans compte développeur

```bash
xcodebuild -project Vinyl.xcodeproj -scheme Vinyl \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  VINYL_API_BASE_URL=http://localhost:3001/api build
```

Sans compte développeur, la connexion Apple et iCloud ne fonctionnent pas : utiliser
« Essayer sans compte ». Le simulateur n'a pas de caméra : le scanner propose la saisie
du code-barres.
