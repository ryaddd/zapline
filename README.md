# Zapelio

Lecteur vidéo natif pour iPhone, iPad et Mac. L'app ne fournit aucune chaîne : chacun ajoute sa playlist ou son abonnement.

- **Sources** : lien M3U, fichier M3U, compte Xtream (un lien `get.php` est reconnu tout seul)
- **Accueil** : accès direct, films et séries, reprise, favoris, nouveautés
- **Direct** : catégories, favoris, chaînes récentes, programme en cours et suivant, zapping
- **Guide TV** : grille XMLTV, replay des jours passés si la chaîne le permet (Premium), rappels
- **Films et séries** : fiches, reprise de lecture
- **Lecteur** : moteur Apple et moteur VLC, avec bascule automatique ; pistes audio, sous-titres, enregistrement
- **Téléchargements** (Premium) : films, épisodes ou saisons entières à regarder hors ligne
- **Premium** : achat unique `fr.zapline.app.premium` ; la version gratuite se limite à une liste (`Sources/ZapUI/Premium.swift`)

## Organisation

| Dossier | Contenu |
|---|---|
| `Sources/ZapCore` | Playlists, Xtream, guide, replay, stockage. Sans interface, testé sous Linux |
| `Sources/ZapUI` | Interface SwiftUI et lecteurs |
| `App` | Point d'entrée, icône, réglages |
| `scripts/projet.rb` | Régénère `Zapline.xcodeproj` |

L'app s'est d'abord appelée Zapline : le dépôt, l'identifiant `fr.zapline.app` et les dossiers de données gardent ce nom, car les changer
ferait perdre l'abonnement et les favoris déjà enregistrés sur Mac.

## Compilation

Rien ne se compile sur un ordinateur personnel : chaque envoi sur `main` lance `.github/workflows/apps.yml`, qui teste le
moteur, compile les deux apps, prend des captures d'écran et met à jour
[Zapelio-Mac.zip](https://github.com/ryaddd/zapline/releases/download/mac/Zapelio-Mac.zip).

VLCKit est sous licence LGPL 2.1 ; il est intégré sous forme de framework dynamique.
