//
//  MDBListService.swift
//  Tracker
//
//  Notes externes agrégées par MDBList (IMDb, Rotten Tomatoes, Metacritic,
//  Letterboxd…) à partir de l'identifiant TMDB. Strictement optionnel :
//  toute erreur donne une liste vide, la fiche s'affiche sans.
//

import Foundation

/// Une note externe, déjà mise en forme dans l'échelle native de sa source.
struct ExternalRating: Identifiable, Hashable {
    let source: String
    /// Nom complet de la source (« Rotten Tomatoes », « Metacritic Public »).
    let label: String
    /// Nom court affiché sous le logo (« Critiques », « Public »).
    let shortLabel: String
    /// Note seule (« 9,3 », « 94 ») et son échelle (« /10 », « % »).
    let value: String
    let unit: String
    /// Phrase complète pour VoiceOver (« IMDb : 8,8 sur 10 »).
    let accessibilityValue: String
    let votes: Int?
    let url: URL?
    /// Logo monochrome de la source (asset `rating-…`), nil si aucun.
    let iconName: String?

    var id: String { source }

    /// « 2,7 M votes », « 250 votes » ; nil si le nombre est inconnu.
    var votesDisplay: String? {
        guard let votes, votes > 0 else { return nil }
        let number = votes.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
        return "\(number) vote\(votes > 1 ? "s" : "")"
    }
}

struct MDBListService {
    static let shared = MDBListService()

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func ratings(tmdbId: Int, type: MediaType, forceRefresh: Bool = false) async -> [ExternalRating] {
        guard !AppConfig.mdblistApiKey.isEmpty else { return [] }
        let kind = type == .movie ? "movie" : "show"
        var components = URLComponents(string: "\(AppConfig.mdblistBaseURL)/tmdb/\(kind)/\(tmdbId)")
        components?.queryItems = [URLQueryItem(name: "apikey", value: AppConfig.mdblistApiKey)]
        guard let url = components?.url else { return [] }

        var request = URLRequest(url: url)
        if forceRefresh { request.cachePolicy = .reloadIgnoringLocalCacheData }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return [] }
            let decoded = try JSONDecoder().decode(MDBListResponse.self, from: data)
            return Self.ratings(from: decoded, type: type)
        } catch {
            return []
        }
    }

    // ── Mise en forme ─────────────────────────────────────────────────────

    private struct SourceDef {
        let source: String
        let label: String
        let shortLabel: String
        /// Échelle native : 10, 100 (%), 5 (Letterboxd), 4 (Ebert)…
        let scale: Double
        let percent: Bool
        let fractionDigits: Int
        let link: (MDBListRating, MDBListResponse.IDs?, MediaType) -> URL?
    }

    private static func path(_ base: String, _ r: MDBListRating) -> URL? {
        guard let p = r.path, !p.isEmpty else { return nil }
        return URL(string: base + p)
    }

    private static let sources: [SourceDef] = [
        SourceDef(source: "imdb", label: "IMDb", shortLabel: "IMDb", scale: 10, percent: false, fractionDigits: 1) { _, ids, _ in
            ids?.imdb.flatMap { URL(string: "https://www.imdb.com/title/\($0)/") }
        },
        SourceDef(source: "tomatoes", label: "Rotten Tomatoes", shortLabel: "Critiques", scale: 100, percent: true, fractionDigits: 0) { r, _, _ in
            path("https://www.rottentomatoes.com", r)
        },
        SourceDef(source: "popcorn", label: "Rotten Tomatoes Public", shortLabel: "Public", scale: 100, percent: true, fractionDigits: 0) { r, _, _ in
            path("https://www.rottentomatoes.com", r)
        },
        SourceDef(source: "metacritic", label: "Metacritic", shortLabel: "Metascore", scale: 100, percent: false, fractionDigits: 0) { r, _, type in
            path("https://www.metacritic.com/\(type == .movie ? "movie" : "tv")", r)
        },
        SourceDef(source: "metacriticuser", label: "Metacritic Public", shortLabel: "Public", scale: 10, percent: false, fractionDigits: 1) { r, _, type in
            path("https://www.metacritic.com/\(type == .movie ? "movie" : "tv")", r)
        },
        SourceDef(source: "letterboxd", label: "Letterboxd", shortLabel: "Letterboxd", scale: 5, percent: false, fractionDigits: 1) { r, _, _ in
            path("https://letterboxd.com", r)
        },
        SourceDef(source: "trakt", label: "Trakt", shortLabel: "Trakt", scale: 100, percent: true, fractionDigits: 0) { _, ids, type in
            ids?.trakt.flatMap { URL(string: "https://trakt.tv/\(type == .movie ? "movies" : "shows")/\($0)") }
        },
        SourceDef(source: "rogerebert", label: "Roger Ebert", shortLabel: "Ebert", scale: 4, percent: false, fractionDigits: 1) { r, _, _ in
            path("https://www.rogerebert.com/reviews/", r)
        },
        SourceDef(source: "myanimelist", label: "MyAnimeList", shortLabel: "MAL", scale: 10, percent: false, fractionDigits: 2) { _, _, _ in nil },
    ]

    /// Logos Simple Icons du catalogue d'assets (pas de logo pour Roger Ebert).
    private static let icons: [String: String] = [
        "imdb": "rating-imdb", "tomatoes": "rating-rottentomatoes", "popcorn": "rating-rottentomatoes",
        "metacritic": "rating-metacritic", "metacriticuser": "rating-metacritic",
        "letterboxd": "rating-letterboxd", "trakt": "rating-trakt", "myanimelist": "rating-myanimelist",
    ]

    static func ratings(from response: MDBListResponse, type: MediaType) -> [ExternalRating] {
        let bySource = Dictionary((response.ratings ?? []).map { ($0.source, $0) }, uniquingKeysWith: { a, _ in a })
        return sources.compactMap { def in
            guard let r = bySource[def.source], let value = r.value, value > 0 else { return nil }
            let number = value.formatted(.number.precision(.fractionLength(def.fractionDigits)))
            let unit = def.percent ? "%" : "/\(Int(def.scale))"
            let spoken = def.percent ? "\(number) pour cent" : "\(number) sur \(Int(def.scale))"
            return ExternalRating(source: def.source, label: def.label, shortLabel: def.shortLabel,
                                  value: number, unit: unit,
                                  accessibilityValue: "\(def.label) : \(spoken)",
                                  votes: r.votes, url: def.link(r, response.ids, type),
                                  iconName: icons[def.source])
        }
    }
}

// MARK: - Modèles de réponse

struct MDBListResponse: Decodable {
    struct IDs: Decodable {
        let imdb: String?
        let trakt: Int?
    }

    let ids: IDs?
    let ratings: [MDBListRating]?
}

struct MDBListRating: Decodable {
    let source: String
    let value: Double?
    let votes: Int?
    /// Chemin relatif sur le site de la source. MDBList renvoie parfois un
    /// nombre à la place (IMDb) : on ne garde que les chaînes.
    let path: String?

    private enum CodingKeys: String, CodingKey { case source, value, votes, url }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(String.self, forKey: .source)
        value = try? c.decodeIfPresent(Double.self, forKey: .value)
        votes = try? c.decodeIfPresent(Int.self, forKey: .votes)
        path = try? c.decodeIfPresent(String.self, forKey: .url)
    }
}
