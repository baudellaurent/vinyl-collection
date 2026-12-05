# À faire

## Scan des pochettes sans texte (iPhone)
Aujourd’hui le scan lit le texte de la pochette (sur l’iPhone). Pour une pochette
sans artiste ni titre écrits (ex. *The Dark Side of the Moon*) :
- Si la lecture du texte ne trouve rien ou que Discogs ne confirme pas, envoyer la
  photo réduite au serveur, qui la passe à un service de reconnaissance d’image.
- Service retenu : Claude (API Anthropic), qui répond artiste + album ou « inconnu ».
  Alternative : Google Cloud Vision (web detection).
- Clé API sur le VPS uniquement, jamais dans l’app ; limite de scans par personne.
- Prévenir dans l’app que la photo part vers un service extérieur dans ce cas.
- À faire par Laurent : créer le compte et la clé API (moyen de paiement).

## Idées
- Site : modifier la collection commune (aujourd’hui en lecture seule sur le web).
- Site : liste d’envies (aujourd’hui seulement sur iPhone).
- Alerte quand un proche ajoute un disque à la collection commune.
- Journal d’écoute et envoi vers Last.fm.
- Export CSV et image « ma collection » à partager.
- Prêts (« prêté à… »), emplacement physique (étagère, bac).
- Alerte quand un album de la liste d’envies est en vente sur Discogs.
