# Tracker

Appli perso pour suivre les films et séries que je regarde (vu, envie de voir, listes, notifs de sortie...).

## Organisation du dépôt

```
server/TrackerApi/        API ASP.NET Core (Controllers, Data, Dtos, Models, Services, Migrations, Seed)
server/TrackerApi.Tests/  tests de régression de l'API (xUnit)
web/                      client web Angular
ios/                      client iOS SwiftUI : vues, lecteur KSPlayer (+ ios/Tests : régressions)
macos/                    client macOS SwiftUI : lecture en lien direct (KSPlayer), sans transcodage
TrackerKit/               code Swift commun iOS / macOS : Models, Services, ViewModels, Playback, Config
scripts/                  déploiement, scripts ponctuels, init de la base et de Prowlarr en dev
Dockerfile                image unique : build du web + de l'API
```

## Archi

- **Backend** : API ASP.NET Core (C#) + MySQL via EF Core. Sert aussi les fichiers statiques du client web, donc une seule appli à déployer.
- **Client web** (`web/`) : Angular + PrimeNG.
- **Client iOS** (`ios/`) : app SwiftUI. Le code hors vues (modèles, services, ViewModels) est dans `TrackerKit/`, compilé directement par les apps iOS et macOS. Elle appelle TMDB directement pour les métadonnées (affiches, titres...) et l'API pour l'état perso (vu / aimé / listes).
- **Client macOS** (`macos/`) : accueil, recherche, fiches et lecture. Le lien AllDebrid est lu tel quel par KSPlayer : son 5.1 (EAC3, DTS…), HEVC et HDR sans la conversion du lecteur web.
- **Base de données** : MySQL, tourne à part (pas dans le docker-compose).

## Intégrations externes

- TMDB : métadonnées films/séries
- JustWatch : dispo streaming
- Allociné : séances ciné
- Prowlarr / AllDebrid : recherche/téléchargement
- ffmpeg (inclus dans l'image Docker) : lecture web. Le navigateur ne sait lire ni le MKV, ni l'AC3/E-AC3/DTS,
  ni le HEVC : le serveur renvoie le fichier en MP4 fragmenté (vidéo copiée si H.264 8 bits, sinon
  transcodée ; piste audio choisie convertie en AAC) et extrait les sous-titres texte en WebVTT.
  Les sous-titres image (PGS/VobSub) ne sont pas disponibles sur le web. Sans ffmpeg, le web lit le lien direct.
- ntfy : notifs de sortie

## Lancer en local

1. Copier `.env.example` en `.env` et remplir les valeurs (clé TMDB, connexion DB...)
2. `docker compose up` pour l'API
3. `cd web && npm install && npm start` pour le front en dev

### Avec une base MySQL locale (dev)

`docker-compose.dev.yml` monte un MySQL 8.4 jetable avec deux bases : `tracker` (dev) et `tracker_test` (tests), utilisateur `tracker` / `tracker`.

- `docker compose -f docker-compose.dev.yml up -d db` : juste la base, exposée sur `localhost:3307`. Lancer ensuite l'API avec `dotnet run` depuis `server/TrackerApi/` en pointant dessus (`Server=localhost;Port=3307;Database=tracker;Uid=tracker;Pwd=tracker;`), et le front avec `npm start`.
- `docker compose -f docker-compose.dev.yml up` : base + API sur `http://localhost:5050` (le proxy Angular pointe déjà dessus). L'API tourne avec `dotnet watch` sur le code monté : les modifications C# sont rechargées à chaud, sans reconstruire d'image.
- `docker compose -f docker-compose.dev.yml down -v` : tout effacer, données comprises.

## Déploiement

`scripts/deploy.sh` build et push l'image Docker (arm & x86)

## Tests de l'API

`dotnet test` (depuis la racine, via `tracker.sln`)

Les tests de régression utilisent une base SQLite en mémoire et des réponses HTTP simulées : aucune base de production ni service externe n'est appelé. Ils couvrent notamment la restauration des sauvegardes, les visionnages concurrents, les notifications, les calendriers et la validation des entrées.
