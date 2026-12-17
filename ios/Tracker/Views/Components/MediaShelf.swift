//
//  MediaShelf.swift
//  Tracker
//
//  Étagère d'affiches (Tendances, Films populaires, Similaires…) : un titre,
//  puis des affiches seules (comme l'app TV) qui s'ouvrent en zoom sur leur fiche.
//

import SwiftUI

struct MediaShelf: View {
    let title: String
    let items: [TMDBSearchResult]
    /// Clés `uniqueKey` des médias déjà vus, pour la coche sur l'affiche.
    let seenKeys: Set<String>
    /// Discriminant de la transition zoom : un même média peut apparaître dans
    /// plusieurs étagères d'une même pile (cf. `MediaRoute.source`).
    let source: String
    var cardWidth: CGFloat = 132

    @Environment(\.zoomNamespace) private var zoomNamespace

    var body: some View {
        Shelf(title) {
            ForEach(items) { item in
                let route = MediaRoute(tmdbId: item.id, type: item.mediaType, source: source)
                NavigationLink(value: route) {
                    MediaCard(posterPath: item.posterPath,
                              title: item.displayTitle,
                              subtitle: item.year,
                              seen: seenKeys.contains(item.uniqueKey),
                              showsCaption: false)
                        .frame(width: cardWidth)
                        .zoomSource(route, in: zoomNamespace)
                }
                .buttonStyle(.pressableCard)
            }
        }
    }
}
