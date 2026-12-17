//
//  WatchHistoryTarget.swift
//  Tracker
//

import Foundation

/// Ce dont on consulte l'historique : un média entier ou un épisode précis.
enum WatchHistoryTarget: Identifiable, Hashable {
    /// Les métadonnées servent au backend s'il doit créer le média à l'ajout.
    case media(tmdbId: Int, type: MediaType, posterPath: String?, runtime: Int?, title: String, genres: [TMDBGenre])
    case episode(showTmdbId: Int, season: Int, episode: Int)

    var id: String {
        switch self {
        case let .media(tmdbId, type, _, _, _, _): "\(type.rawValue)-\(tmdbId)"
        case let .episode(showTmdbId, season, episode): "tv-\(showTmdbId)-\(season)-\(episode)"
        }
    }
}
