//
//  PosterCard.swift
//  TrackerMac
//
//  Vignette d'affiche cliquable (grilles de l'accueil et de la recherche).
//

import SwiftUI

struct PosterImage: View {
    let path: String?
    var size = "w342"

    var body: some View {
        AsyncImage(url: TMDBService.posterURL(path, size: size)) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: .fill)
            default:
                Rectangle().fill(.quaternary)
                    .overlay { Image(systemName: "film").font(.title).foregroundStyle(.tertiary) }
            }
        }
        .aspectRatio(2 / 3, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 8))
    }
}

struct PosterCard: View {
    let result: TMDBSearchResult
    var seen = false

    @State private var hovering = false

    var body: some View {
        NavigationLink(value: MediaRoute(tmdbId: result.id, type: result.mediaType)) {
            VStack(alignment: .leading, spacing: 6) {
                PosterImage(path: result.posterPath)
                    .overlay(alignment: .topTrailing) {
                        if seen {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .green)
                                .padding(6)
                        }
                    }
                    .shadow(radius: hovering ? 8 : 2)
                    .scaleEffect(hovering ? 1.03 : 1)
                Text(result.displayTitle)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text([result.year, result.mediaType == .tv ? "Série" : "Film"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.15), value: hovering)
    }
}

/// Grille adaptative d'affiches.
struct PosterGrid: View {
    let results: [TMDBSearchResult]
    var isSeen: (TMDBSearchResult) -> Bool = { _ in false }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 180), spacing: 18)], spacing: 22) {
            ForEach(results, id: \.uniqueKey) { result in
                PosterCard(result: result, seen: isSeen(result))
            }
        }
    }
}
