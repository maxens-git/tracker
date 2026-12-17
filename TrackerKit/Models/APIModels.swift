//
//  APIModels.swift
//  Tracker
//
//  Modèles échangés avec le backend Tracker (états utilisateur, listes, stats).
//  Correspondent aux DTO C# côté serveur.
//

import Foundation

/// État utilisateur d'un média (renvoyé par GET /Media/states).
struct UserState: Decodable, Identifiable, Equatable {
    let tmdbId: Int
    let seen: Bool
    /// Nombre de visionnages enregistrés (revisionnages inclus).
    let watchCount: Int
    let liked: Bool
    let listIds: [Int]

    var id: Int { tmdbId }

    init(tmdbId: Int, seen: Bool, watchCount: Int, liked: Bool, listIds: [Int]) {
        self.tmdbId = tmdbId
        self.seen = seen
        self.watchCount = watchCount
        self.liked = liked
        self.listIds = listIds
    }

    // Décodage tolérant : un backend antérieur à l'historique des visionnages
    // ne renvoie pas `watchCount` (on le déduit alors de `seen`).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tmdbId = try c.decode(Int.self, forKey: .tmdbId)
        seen = try c.decode(Bool.self, forKey: .seen)
        watchCount = try c.decodeIfPresent(Int.self, forKey: .watchCount) ?? (seen ? 1 : 0)
        liked = try c.decode(Bool.self, forKey: .liked)
        listIds = try c.decode([Int].self, forKey: .listIds)
    }

    private enum CodingKeys: String, CodingKey {
        case tmdbId, seen, watchCount, liked, listIds
    }
}

/// Un visionnage daté d'un film / d'une série ou d'un épisode (GET …/watches).
struct WatchEvent: Decodable, Identifiable, Hashable {
    let id: Int
    let watchedAt: Date
}

/// Résumé d'une liste (système ou personnalisée).
struct MediaListSummary: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let description: String?
    let isSystem: Bool
    let createdAt: Date?
    let updatedAt: Date?

    // La prod renvoie moviesCount/showsCount ; d'anciennes versions itemsCount.
    private let moviesCount: Int?
    private let showsCount: Int?
    private let itemsCountRaw: Int?

    /// Nombre total d'éléments, quel que soit le format renvoyé par le backend.
    var itemsCount: Int {
        itemsCountRaw ?? ((moviesCount ?? 0) + (showsCount ?? 0))
    }

    /// Identifiant à passer à l'API pour récupérer les éléments.
    /// Les listes système "Seen"/"J'aime" sont virtuelles côté backend (aucune ligne
    /// dans MediaListItems) et ne sont accessibles que via leurs alias dédiés.
    var routeId: String {
        guard isSystem else { return String(id) }
        switch name {
        case "Watchlist": return "watchlist"
        case "Seen": return "seen"
        case "J'aime": return "liked"
        default: return String(id)
        }
    }

    /// Libellé destiné à l'interface. Le backend conserve ses identifiants
    /// historiques en anglais, mais ils ne doivent pas remonter tels quels dans
    /// une app entièrement en français.
    var displayName: String {
        guard isSystem else { return name }
        return Self.localizedSystemName(name)
    }

    static func localizedSystemName(_ name: String) -> String {
        switch name {
        case "Watchlist": return "À voir"
        case "Seen": return "Vus"
        default: return name
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, description, isSystem, createdAt, updatedAt
        case moviesCount, showsCount
        case itemsCountRaw = "itemsCount"
    }
}

/// Élément d'une liste, enrichi de l'état utilisateur.
struct MediaListItem: Decodable, Identifiable, Hashable {
    let tmdbId: Int
    let mediaType: String
    let posterPath: String?
    let seen: Bool
    /// Nombre de visionnages (nil sur un backend antérieur à l'historique).
    let watchCount: Int?
    let liked: Bool
    let addedAt: Date?

    var id: String { "\(type.rawValue)-\(tmdbId)" }

    var type: MediaType { mediaType == "tv" ? .tv : .movie }
}

/// Résultat paginé générique du backend.
struct PaginatedResult<T: Decodable>: Decodable {
    let items: [T]
    let page: Int
    let pageSize: Int
    let totalCount: Int
    let totalPages: Int
}

/// État "vu" d'un épisode.
struct EpisodeSeen: Decodable, Hashable {
    let seasonNumber: Int
    let episodeNumber: Int
    let seen: Bool
    /// Nombre de visionnages de l'épisode (nil sur un backend antérieur à l'historique).
    let watchCount: Int?
}

/// Série « en cours » : au moins un épisode vu, série non terminée (section « Reprendre »).
struct InProgressShow: Decodable, Identifiable, Equatable {
    let showTmdbId: Int
    let posterPath: String?
    let seenEpisodeCount: Int
    let lastSeasonNumber: Int
    let lastEpisodeNumber: Int

    var id: Int { showTmdbId }
}

// ── Réglages & sorties ───────────────────────────────────────────────────

struct AppSettingsDTO: Codable {
    var ntfyEnabled: Bool
    var ntfyUrl: String?
    var ntfyTopic: String?
    var ntfyToken: String?
    var notifyDaysAhead: Int
    var notificationHour: Int
    var notificationMinute: Int
    // Recherche de torrents (Prowlarr) + débridage (AllDebrid).
    var torrentsEnabled: Bool
    var prowlarrUrl: String?
    var prowlarrApiKey: String?
    var allDebridApiKey: String?
    var tmdbApiKey: String?
    var tmdbBaseUrl: String?
    var tmdbLanguage: String?
    var updatedAt: Date?
    var iosLocalNotificationsEnabled: Bool? = nil
    /// Lecture en un clic : qualité (« 2160p » / « 1080p » / « 720p ») et langue
    /// (« VF » / « MULTI » / « VOSTFR ») préférées. "" = aucune préférence, nil = inchangé.
    var preferredQuality: String? = nil
    var preferredLanguage: String? = nil
    /// Lecteur : langue audio (code ISO 639-1 ou « original ») et des sous-titres
    /// (code ISO 639-1 ou « off ») choisies à l'ouverture. "" = automatique, nil = inchangé.
    var preferredAudioLanguage: String? = nil
    var preferredSubtitleLanguage: String? = nil
}

struct TrackedMedia: Codable, Identifiable, Hashable {
    let id: Int
    let tmdbId: Int
    let mediaType: String
    let title: String
    let posterPath: String?
    let addedAt: Date?

    var type: MediaType { mediaType == "tv" ? .tv : .movie }
}

/// URL d'abonnement au calendrier des sorties (flux .ics) fournie par le backend.
struct CalendarInfo: Decodable, Equatable {
    let webcalUrl: String
    let httpsUrl: String
}

// ── Activité ────────────────────────────────────────────────────────────────

/// Nature d'une action journalisée. Décodage tolérant : toute valeur inconnue → `.unknown`.
enum ActivityType: String, Decodable {
    case seen, unseen, liked, unliked, addedToList, removedFromList
    case seasonSeen, seasonUnseen, episodeSeen, episodeUnseen
    case rewatched, episodeRewatched
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ActivityType(rawValue: raw) ?? .unknown
    }
}

/// Entrée du journal d'activité (le titre est résolu via TMDB côté client).
struct Activity: Decodable, Identifiable, Equatable {
    let id: Int
    let type: ActivityType
    let tmdbId: Int
    let mediaType: String
    let posterPath: String?
    let listId: Int?
    let listName: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let createdAt: Date?

    var type2: MediaType { mediaType == "tv" ? .tv : .movie }
}

// ── Statistiques ──────────────────────────────────────────────────────────

struct Stats: Decodable, Equatable {
    let moviesSeenCount: Int
    let showsSeenCount: Int
    let episodesSeenCount: Int
    /// Visionnages de films (revisionnages inclus) — absent sur un backend antérieur.
    let moviesWatchCount: Int?
    /// Visionnages d'épisodes (revisionnages inclus) — absent sur un backend antérieur.
    let episodesWatchCount: Int?
    let totalRuntimeMinutes: Int
    let totalRuntimeHours: Double
    let moviesSeenByYear: [StatsYearBucket]
    let moviesSeenByMonth: [StatsMonthBucket]
    let episodesSeenByYear: [StatsYearBucket]
    let episodesSeenByMonth: [StatsMonthBucket]
    let favoriteGenres: [StatsGenreBucket]
    let mostRewatched: [MostRewatched]?
}

/// Film, série ou épisode revu au moins une fois (watchCount >= 2).
struct MostRewatched: Decodable, Identifiable, Hashable {
    let tmdbId: Int
    let mediaType: String
    let title: String?
    let posterPath: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let watchCount: Int

    var id: String { "\(mediaType)-\(tmdbId)-\(seasonNumber ?? 0)-\(episodeNumber ?? 0)" }
    // Contrairement aux autres DTO, le backend renvoie ici "movie" / "show".
    var type: MediaType { mediaType == "movie" ? .movie : .tv }
    var isEpisode: Bool { seasonNumber != nil && episodeNumber != nil }
}

struct StatsYearBucket: Decodable, Identifiable, Hashable {
    let year: Int
    let count: Int
    var id: Int { year }
}

struct StatsMonthBucket: Decodable, Identifiable, Hashable {
    let year: Int
    let month: Int
    let count: Int
    var id: String { "\(year)-\(month)" }
}

struct StatsGenreBucket: Decodable, Identifiable, Hashable {
    let name: String
    let count: Int
    let percentage: Int
    var id: String { name }
}

/// Répartition des genres d'une liste (Vu, J'aime, Watchlist, listes custom).
struct StatsListGenres: Decodable, Identifiable, Hashable {
    let listId: Int
    let name: String
    let isSystem: Bool
    let genres: [StatsGenreBucket]
    var id: Int { listId }
    var displayName: String { isSystem ? MediaListSummary.localizedSystemName(name) : name }
}

// ── Logs système ──────────────────────────────────────────────────────────

/// Une entrée du journal système (miroir de `SystemLogDto` côté backend).
struct SystemLog: Decodable, Identifiable, Hashable {
    let id: Int
    let createdAt: Date?
    let level: String
    let category: String
    let message: String
    let exception: String?
    let eventId: Int
    let traceId: String?
    let method: String?
    let path: String?
    let statusCode: Int?
    let elapsedMs: Double?
}
