# Envoyer Vinyl sur TestFlight

L'app est prête à être archivée : manifeste de confidentialité (`Vinyl/PrivacyInfo.xcprivacy`),
déclaration « pas de chiffrement propriétaire » (`ITSAppUsesNonExemptEncryption = NO`, plus de
question à chaque envoi), widget à la même version que l'app.

## Important : TestFlight utilise la base iCloud *Production*

Les versions installées depuis Xcode utilisent l'environnement **Development** de CloudKit.
Les versions TestFlight et App Store utilisent toujours **Production**, une base séparée et vide.
Le site et l'app doivent viser le même environnement, sinon ils ne voient pas les mêmes vinyles.
À faire **avant** d'inviter des testeurs :

1. **CloudKit Console** → conteneur `iCloud.com.clhv.vinyl` → **Deploy Schema Changes…** →
   déployer vers Production (types `Vinyl` et `Wish`).
2. Basculer sur l'environnement **Production** (en haut), puis **Tokens & Keys → New API Token** :
   Post Message, domaine `clhv-solutions.com` (et `www.clhv-solutions.com`).
3. Sur le VPS, dans `/home/vinyl-collection/.env` :
   `CLOUDKIT_ENVIRONMENT=production` et `CLOUDKIT_API_TOKEN=<jeton Production>`, puis `./deploy.sh`.
4. Sur le site : se reconnecter avec Apple, puis **Réglages → Compte → Importer ma collection
   existante** (les données Development ne passent pas en Production).

**Partage de la collection** (« Famille et amis ») : il lui faut le type d'enregistrement
système `cloudkit.share`, qu'iCloud ne crée tout seul qu'en Development. Une fois :
lancer l'app depuis Xcode sur un iPhone (Development), Réglages → Partager ma collection
(la feuille d'Apple doit s'ouvrir), puis CloudKit Console → **Deploy Schema Changes…** vers
Production (il apparaît dans la liste). Sans ça, en TestFlight : « Aucun lien n'a pu être créé ».

Après ça, l'app lancée depuis Xcode verra une base vide (Development) : c'est normal,
la vraie collection est maintenant dans la version TestFlight.

## 1. Créer l'app dans App Store Connect (une fois)

**Apps → + → Nouvelle app** :
- Plateforme : iOS
- Nom : unique sur l'App Store (« Vinyl » est sûrement pris), par ex. *Ma Collection Vinyl*
- Langue principale : Français
- Identifiant de lot : `com.clhv.vinyl`
- SKU : libre, par ex. `vinyl-2026`

Le nom et l'icône de cette fiche sont aussi ceux qu'Apple affiche dans la fenêtre de connexion iCloud du site.

## 2. Archiver et envoyer (à chaque version)

1. Dans Xcode, en haut, choisir la destination **Any iOS Device (arm64)** (pas un simulateur).
2. **Product → Archive**. À la fin, la fenêtre *Organizer* s'ouvre.
3. **Distribute App → TestFlight & App Store** (ou *App Store Connect*) → **Distribute**.
   Xcode crée le profil de distribution et passe les notifications en production tout seul.
4. Après ~10 à 30 min de traitement, la version apparaît dans **App Store Connect → TestFlight**.

Avant chaque nouvel envoi, augmenter le **Build** (cible Vinyl → General → Identity, ex. 1 → 2).
Le widget suit tout seul s'il a la même valeur : changer `CURRENT_PROJECT_VERSION` pour les deux
cibles (Build Settings, en sélectionnant le projet).

## 3. Inviter des testeurs

- **Testeurs internes** (membres de ton équipe App Store Connect, jusqu'à 100) : disponibles
  tout de suite, sans relecture d'Apple. TestFlight → *Internal Testing* → **+** → ajouter.
- **Testeurs externes** (n'importe qui, par e-mail ou lien public) : la première version passe
  une courte relecture d'Apple (souvent < 24 h). Il faut renseigner *Test Information* :
  - e-mail de contact
  - **Sign-in required** : non (le testeur se connecte avec son propre compte Apple)
  - *What to Test*, par exemple :

    > Connecte-toi avec ton compte Apple : ta collection est dans ton iCloud, privée.
    > Scanne le code-barres d'un vinyle (onglet Scanner), cherche un album, ajoute-le.
    > Essaie la liste d'envies (cœur sur la fiche d'un album), les statistiques et le widget
    > « Album du jour ». La même collection est visible sur https://clhv-solutions.com/vinyl-collection

Chaque testeur installe l'app **TestFlight** depuis l'App Store, puis accepte l'invitation.
