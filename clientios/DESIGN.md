# Tracker — direction artistique

À relire avant chaque écran. Ce document prime sur les habitudes ; l'accessibilité,
les barres système et Liquid Glass priment sur lui.

## Identité

Le journal perso de films et de séries : le soir, sur le canapé, juste après un
épisode. **5 à 10 secondes** pour cocher « vu », parfois quelques minutes pour
choisir la suite.

## Émotion

**Calme.** La salle avant la séance : l'interface se tait, les affiches font le
spectacle.

## Références

- **App TV d'Apple** : le carrousel « à la une » bord à bord sous la barre,
  les étagères d'affiches seules (sans titre dessous), la fiche dont la grande
  image porte le titre et s'étire au-dessus d'un bandeau noir qui porte les
  actions, le sélecteur de saison en menu, la liste d'épisodes à
  photogramme.
- **Things** : la densité des listes (pas de cartes là où une ligne suffit) et la
  case à cocher nette, immédiate, sans célébration.

## Couleur

- Fonds, textes, séparateurs : couleurs **système** uniquement (`AppColors`).
- **Accent unique : ambre de salle** (`AccentColor` dans l'Asset Catalog), via
  `.tint` — actions et sélection seulement.
  - clair `#8A5A00` (5,9:1 sur blanc, 5,3:1 sur fond groupé) · sombre `#F2B552` (11,5:1 sur noir, 9,3:1 sur carte).
- **Vert « vu »** (`Color.appGreen`) : seule couleur d'état, toujours doublée de
  la coche (`checkmark`). Pas d'autre couleur sémantique (pas de cœur rose,
  d'étoile jaune, ni de couleur par section).
- Les couleurs vives viennent des **affiches**, jamais de l'interface.

## Typographie

- SF Pro (`fontDesign` par défaut) partout, styles sémantiques (Dynamic Type).
- **Signature : New York (`.fontDesign(.serif)`) pour les titres d'œuvres**, et
  seulement eux — voir ci-dessous.
- Hiérarchie par taille, graisse et `.primary`/`.secondary`/`.tertiary`.
  Pas de Light/Thin. Chiffres qui changent : `.monospacedDigit()` +
  `.contentTransition(.numericText())`.

## Densité et forme

- Densité moyenne à haute (Things) : `List`/`Form` pour tout ce qui est liste ;
  cartes seulement pour les vignettes d'affiches et de photogrammes.
- Rayons : `AppRadius.small` 8 (affiches) · `medium` 12 (groupes, photogrammes) ·
  `large` 20 (grandes surfaces encastrées). Imbriqué = rayon parent − marge.
- Marges système (`.padding()`, `.contentMargins`), grille de 4 pt sinon.
- Pas d'ombres portées sur le contenu : un filet `appStroke` suffit à détacher
  une affiche.

## Signature — titres en serif

Le titre d'un film ou d'une série s'écrit en New York, comme un générique :
- titre de la **fiche** (`DetailHeader`) ;
- titre des pages du **carrousel à la une** de l'accueil (`HeroCarousel`).

Nulle part ailleurs : pas sur les vignettes, les listes, la navigation ni les
réglages.

## Mouvement et retour

- Animer la structure (navigation zoom depuis l'affiche, insertion/suppression,
  changement de saison), jamais la décoration. Pas de boucle.
- Ressorts `.snappy` / `.smooth` ; pas de rebond.
- Haptique : succès « vu » et erreurs seulement.

## Verre

Liquid Glass uniquement sur la couche flottante (barres, onglets, menus
système). Les boutons de la fiche sont des `.bordered` /
`.borderedProminent` ; les pastilles posées sur une image utilisent un matériau
standard.

## Interdits propres à Tracker

- Tableaux de bord de cartes, icônes dans des pastilles colorées, arc-en-ciel.
- Dégradés décoratifs (un voile sombre sous un texte sur image est permis).
- Textes marketing (« Votre cinéma, vos séries, votre rythme »).
- Plus d'une action teintée par zone (la seule : « Marquer vu »).
