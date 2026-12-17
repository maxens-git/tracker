//
//  MediaDetailViewModel.swift
//  Tracker
//

import Foundation

@Observable
@MainActor
final class MediaDetailViewModel {
    let tmdbId: Int
    let type: MediaType

    private(set) var movie: TMDBMovie?
    private(set) var show: TMDBShow?
    private(set) var state: UserState?
    /// Vrai dès que l'état utilisateur (vu / aimé / listes) a été lu une fois :
    /// avant, les boutons d'état ne savent pas ce qu'ils basculeraient.
    private(set) var hasLoadedState = false
    /// Identifiant de la liste système « Watchlist » (chargé une fois), nécessaire
    /// pour dériver l'appartenance depuis `state.listIds` et basculer add/remove.
    private(set) var watchlistId: Int?
    /// Toutes les listes (système + perso), chargées une fois.
    private(set) var allLists: [MediaListSummary] = []
    /// Liste dont l'ajout/retrait est en cours (pour désactiver la ligne correspondante).
    private(set) var listPendingId: Int?
    private(set) var similar: [TMDBSearchResult] = []
    /// Clés ("movie-123" / "tv-123") des médias similaires déjà vus.
    private(set) var similarSeenKeys: Set<String> = []
    private(set) var cast: [TMDBCastMember] = []
    private(set) var crew: [TMDBCrewMember] = []
    private(set) var trailers: [TMDBVideo] = []
    /// Notes IMDb, Rotten Tomatoes, Metacritic… (MDBList).
    private(set) var externalRatings: [ExternalRating] = []
    private(set) var isLoadingRatings = false
    private(set) var isLoading = false
    /// Requêtes en cours pour les actions principales (spinner + anti double-tap).
    private(set) var seenPending = false
    private(set) var watchlistPending = false
    private(set) var likedPending = false
    /// Ajout rapide d'un visionnage (« Revu aujourd'hui ») en cours.
    private(set) var quickWatchPending = false
    /// Chargement du contenu secondaire (distribution, équipe, bandes-annonces, similaires).
    private(set) var isLoadingExtras = false
    var errorMessage: String?

    // ── Saisons / épisodes (séries) ───────────────────────────────────────
    /// Clés "saison-épisode" des épisodes marqués vus.
    private(set) var episodesSeen: Set<String> = []
    /// Nombre de visionnages par épisode vu (clé "saison-épisode"). Un épisode vu
    /// absent du dictionnaire compte pour 1.
    private(set) var episodeWatchCounts: [String: Int] = [:]
    /// Épisodes chargés par numéro de saison (chargement paresseux).
    private(set) var seasonEpisodes: [Int: [TMDBEpisode]] = [:]
    private(set) var loadingSeasons: Set<Int> = []
    var expandedSeason: Int?
    /// Vrai dès que l'utilisateur a choisi une saison : on ne la change plus d'office.
    @ObservationIgnored private var seasonPickedByUser = false

    // ── Streaming ─────────────────────────────────────────────────────────
    /// Positions de lecture (film : 0 ou 1 ; série : une par épisode), plus récentes d'abord.
    private(set) var playback: [PlaybackProgress] = []
    /// Lecteur plein écran global de l'app.
    @ObservationIgnored let launcher = PlaybackLauncher.shared

    /// Saisons réelles (hors saison 0 = bonus / spéciaux).
    var seasons: [TMDBSeasonSummary] {
        (show?.seasons ?? []).filter { $0.seasonNumber > 0 }
    }

    private let tmdb = TMDBService.shared
    private let api = APIService.shared

    init(tmdbId: Int, type: MediaType) {
        self.tmdbId = tmdbId
        self.type = type
    }

    // ── Champs dérivés pour l'UI ──────────────────────────────────────────

    var title: String { movie?.title ?? show?.name ?? "" }
    var overview: String? { movie?.overview ?? show?.overview }
    var posterPath: String? { movie?.posterPath ?? show?.posterPath }
    var backdropPath: String? { movie?.backdropPath ?? show?.backdropPath }
    var rating: Double? { movie?.voteAverage ?? show?.voteAverage }
    var genres: [TMDBGenre] { movie?.genres ?? show?.genres ?? [] }
    var formattedBudget: String? { formatMoney(movie?.budget) }
    var formattedRevenue: String? { formatMoney(movie?.revenue) }

    /// Date de sortie du film, formatée en français (ex. « 14 mai 2026 »), si disponible.
    var releaseDateDisplay: String? {
        guard let raw = movie?.releaseDate, !raw.isEmpty else { return nil }
        return DateOnlyFormatter.display(raw)
    }

    /// Statut d'une série pour l'en-tête (« Terminée » / « En cours »), nil pour un film.
    var showStatusLabel: String? {
        guard type == .tv, show != nil else { return nil }
        return showIsEnded ? "Terminée" : "En cours"
    }

    /// Vrai si la série est marquée terminée par TMDB (Ended/Canceled).
    var showIsEnded: Bool { show?.isEnded ?? false }

    /// Lien vers la fiche IMDb : direct si l'identifiant IMDb du film est connu,
    /// sinon recherche IMDb par titre (cas des séries, dont TMDB ne fournit pas l'ID IMDb ici).
    var imdbURL: URL? {
        if let imdbId = movie?.imdbId, !imdbId.isEmpty {
            return URL(string: "https://www.imdb.com/title/\(imdbId)/")
        }
        guard !title.isEmpty else { return nil }
        var components = URLComponents(string: "https://www.imdb.com/find/")
        components?.queryItems = [URLQueryItem(name: "q", value: title)]
        return components?.url
    }

    var seen: Bool { state?.seen ?? false }
    var watchCount: Int { state?.watchCount ?? 0 }
    var liked: Bool { state?.liked ?? false }

    /// Vrai si le média figure dans la watchlist (dérivé de `state.listIds`).
    var inWatchlist: Bool {
        guard let watchlistId else { return false }
        return isInList(watchlistId)
    }

    /// Listes personnalisées (non système) proposées dans le sélecteur.
    var customLists: [MediaListSummary] { allLists.filter { !$0.isSystem } }

    /// Vrai si le média appartient à au moins une liste personnalisée (état actif du bouton).
    var isInAnyCustomList: Bool { customLists.contains { isInList($0.id) } }

    /// Vrai si le média figure dans la liste donnée (dérivé de `state.listIds`).
    func isInList(_ listId: Int) -> Bool {
        state?.listIds.contains(listId) ?? false
    }

    func isSimilarSeen(_ result: TMDBSearchResult) -> Bool {
        similarSeenKeys.contains(result.uniqueKey)
    }

    func load(forceRefresh: Bool = false) async {
        // Rafraîchissement forcé : on ignore le cache HTTP des requêtes de données
        // (sinon TMDB/backend resservent les mêmes réponses → "rien ne change").
        // Le contournement est ciblé par requête (cf. services) : on NE purge PAS le
        // cache global, sinon les images devraient se re-télécharger → toute la page
        // clignote (contenu effacé puis réaffiché). Le contenu déjà affiché est juste
        // remplacé en place par les nouvelles données.
        // Les notes ne dépendent que de l'ID TMDB : elles partent en parallèle
        // du reste pour s'afficher au plus tôt.
        async let ratingsLoaded: Void = loadRatings(forceRefresh: forceRefresh)
        async let playbackLoaded: Void = loadPlayback()
        await loadDetail(forceRefresh: forceRefresh)
        await loadExtras(forceRefresh: forceRefresh)
        await ratingsLoaded
        await playbackLoaded
        // Les positions de lecture arrivent en parallèle du détail : si un épisode est en
        // cours ailleurs que dans la saison ouverte d'office, on ouvre plutôt la sienne.
        if type == .tv, !seasonPickedByUser, let season = resumeEntry?.seasonNumber,
           season != expandedSeason, seasons.contains(where: { $0.seasonNumber == season }) {
            expandedSeason = season
            await loadSeasonIfNeeded(season)
        }
    }

    // ── Streaming ─────────────────────────────────────────────────────────

    /// Positions de lecture : optionnelles, un échec ne gêne pas la fiche.
    func loadPlayback() async {
        guard let list = try? await api.playbackProgress(tmdbId: tmdbId, type: type) else { return }
        playback = list
    }

    /// Dernière lecture en cours (film, ou épisode le plus récemment regardé).
    var resumeEntry: PlaybackProgress? {
        guard let latest = playback.first, latest.isResumable else { return nil }
        return latest
    }

    func episodeProgress(season: Int, episode: Int) -> PlaybackProgress? {
        playback.first { $0.seasonNumber == season && $0.episodeNumber == episode }
    }

    func progress(for target: StreamTarget) -> PlaybackProgress? {
        playback.first { target.matches($0) }
    }

    private var releaseYear: String? {
        let raw = movie?.releaseDate ?? show?.firstAirDate
        guard let raw, raw.count >= 4 else { return nil }
        return String(raw.prefix(4))
    }

    private func mediaTarget() -> StreamTarget {
        StreamTarget(tmdbId: tmdbId, mediaType: type, title: title, year: releaseYear,
                     posterPath: posterPath, runtime: type == .movie ? movie?.runtime : nil,
                     originalTitle: movie?.originalTitle ?? show?.originalName)
    }

    private func episodeTarget(season: Int, episode: Int) -> StreamTarget {
        let info = seasonEpisodes[season]?.first { $0.episodeNumber == episode }
        return StreamTarget(tmdbId: tmdbId, mediaType: type, title: title, year: releaseYear,
                            seasonNumber: season, episodeNumber: episode, episodeName: info?.name,
                            posterPath: posterPath, runtime: info?.runtime,
                            originalTitle: movie?.originalTitle ?? show?.originalName)
    }

    /// Cible de la section « Regarder » : le film, ou pour une série l'épisode en cours
    /// de lecture, à défaut celui qui suit le dernier épisode vu.
    var watchTarget: StreamTarget? {
        if type == .movie { return movie == nil ? nil : mediaTarget() }
        guard show != nil else { return nil }
        if let entry = resumeEntry, let season = entry.seasonNumber, let episode = entry.episodeNumber {
            return episodeTarget(season: season, episode: episode)
        }
        return nextEpisodeToWatch().map { episodeTarget(season: $0.season, episode: $0.episode) }
    }

    var watchProgress: PlaybackProgress? {
        watchTarget.flatMap { progress(for: $0) }
    }

    /// Saisons réelles avec des épisodes, dans l'ordre.
    private var orderedSeasons: [TMDBSeasonSummary] {
        seasons.filter { ($0.episodeCount ?? 0) > 0 }.sorted { $0.seasonNumber < $1.seasonNumber }
    }

    /// Épisode qui suit le dernier épisode vu (dans l'ordre de diffusion). Si rien n'a été
    /// vu, ou si le dernier épisode de la série l'a été, premier épisode non vu.
    private func nextEpisodeToWatch() -> (season: Int, episode: Int)? {
        let seasons = orderedSeasons
        let lastSeen = seasons.reversed().lazy.compactMap { season -> (Int, Int)? in
            let count = season.episodeCount ?? 0
            guard count > 0 else { return nil }
            return (1...count).reversed()
                .first { self.isEpisodeSeen(season: season.seasonNumber, episode: $0) }
                .map { (season.seasonNumber, $0) }
        }.first
        if let (season, episode) = lastSeen,
           let index = seasons.firstIndex(where: { $0.seasonNumber == season }) {
            if episode < (seasons[index].episodeCount ?? 0) { return (season, episode + 1) }
            if index + 1 < seasons.count { return (seasons[index + 1].seasonNumber, 1) }
        }
        return firstUnseenEpisode()
    }

    /// Premier épisode pas encore vu ; le tout premier si la série a été vue en entier.
    private func firstUnseenEpisode() -> (season: Int, episode: Int)? {
        for season in orderedSeasons {
            for episode in 1...(season.episodeCount ?? 1) where !isEpisodeSeen(season: season.seasonNumber, episode: episode) {
                return (season.seasonNumber, episode)
            }
        }
        return orderedSeasons.first.map { ($0.seasonNumber, 1) }
    }

    /// Épisode suivant (même saison, sinon début de la suivante) ; nil en fin de série.
    func nextEpisode(after target: StreamTarget) -> StreamTarget? {
        guard type == .tv, target.tmdbId == tmdbId, let episode = target.episodeNumber else { return nil }
        let seasons = orderedSeasons
        if let current = seasons.first(where: { $0.seasonNumber == target.seasonNumber }),
           episode < (current.episodeCount ?? 0) {
            return episodeTarget(season: current.seasonNumber, episode: episode + 1)
        }
        return seasons.first { $0.seasonNumber > (target.seasonNumber ?? 0) }
            .map { episodeTarget(season: $0.seasonNumber, episode: 1) }
    }

    /// Cible de lecture d'un épisode précis (choix d'une autre source, par exemple).
    func streamTarget(season: Int, episode: Int) -> StreamTarget {
        episodeTarget(season: season, episode: episode)
    }

    /// ▶ d'un épisode : reprise s'il est entamé, sinon lecture en un clic.
    func playEpisode(_ episode: TMDBEpisode) {
        let target = episodeTarget(season: episode.seasonNumber, episode: episode.episodeNumber)
        if let progress = progress(for: target), progress.isResumable {
            launcher.resume(target, progress: progress)
        } else {
            launcher.autoPlay(target)
        }
    }

    /// La fiche affichée fournit l'épisode suivant au lecteur global.
    func attachToPlayer() {
        launcher.setNextEpisodeProvider(owner: self) { [weak self] target in
            self?.nextEpisode(after: target)
        }
    }

    func detachFromPlayer() {
        launcher.clearNextEpisodeProvider(owner: self)
    }

    /// Point de sauvegarde du lecteur global, s'il concerne ce média.
    func applyLatestPlaybackSave() async {
        guard let result = launcher.lastSaved,
              result.progress.tmdbId == tmdbId, result.progress.mediaType == type else { return }
        await applyPlaybackSaved(result)
    }

    /// Répercute un point de sauvegarde du lecteur : barre de progression, et état « vu » à 90 %.
    func applyPlaybackSaved(_ result: SavePlaybackProgressResult) async {
        let progress = result.progress
        playback = [progress] + playback.filter { $0.id != progress.id }
        guard result.markedSeen else { return }
        if let season = progress.seasonNumber, let episode = progress.episodeNumber {
            applyEpisodeWatchCount(season: season, episode: episode,
                                   count: episodeWatchCount(season: season, episode: episode) + 1)
            await syncShowSeen()
        } else {
            applyLocalState(seen: true, watchCount: watchCount + 1, liked: liked)
        }
    }

    /// Notes externes (MDBList). Un échec au rafraîchissement ne doit pas
    /// effacer les notes déjà affichées.
    private func loadRatings(forceRefresh: Bool) async {
        isLoadingRatings = true
        let fetched = await MDBListService.shared.ratings(tmdbId: tmdbId, type: type, forceRefresh: forceRefresh)
        if !fetched.isEmpty || externalRatings.isEmpty {
            externalRatings = fetched
        }
        isLoadingRatings = false
    }

    /// Contenu principal : fiche TMDB, état utilisateur et épisodes vus.
    private func loadDetail(forceRefresh: Bool = false) async {
        isLoading = true
        errorMessage = nil
        do {
            switch type {
            case .movie: movie = try await tmdb.movie(tmdbId, forceRefresh: forceRefresh)
            case .tv: show = try await tmdb.show(tmdbId, forceRefresh: forceRefresh)
            }
            state = try await api.states(tmdbIds: [tmdbId], type: type, forceRefresh: forceRefresh).first
            hasLoadedState = true
            // Listes (système + perso), chargées une seule fois : sert à l'état actif
            // du bouton « À voir » (watchlist) et au sélecteur de listes personnalisées.
            if allLists.isEmpty {
                allLists = (try? await api.lists()) ?? []
                watchlistId = allLists.first { $0.isSystem && $0.name == "Watchlist" }?.id
            }
            if type == .tv {
                let seen = try await api.showEpisodes(showTmdbId: tmdbId, forceRefresh: forceRefresh)
                let seenEpisodes = seen.filter(\.seen)
                episodesSeen = Set(seenEpisodes.map { epKey($0.seasonNumber, $0.episodeNumber) })
                episodeWatchCounts = Dictionary(uniqueKeysWithValues: seenEpisodes.map {
                    (epKey($0.seasonNumber, $0.episodeNumber), max(1, $0.watchCount ?? 1))
                })
                // Ne PAS recalculer l'état "vu" global ici : une série peut être marquée
                // vue directement (bouton « Vu ») sans qu'aucun épisode soit enregistré.
                // On fait confiance à l'état persisté (state.seen). syncShowSeen() ne doit
                // tourner qu'après un toggle d'épisode/saison.

                // Une seule saison est affichée à la fois : on ouvre celle où
                // l'utilisateur en est, et on charge ses épisodes.
                if expandedSeason == nil, let number = defaultSeasonNumber() {
                    expandedSeason = number
                }
                if let number = expandedSeason { await loadSeasonIfNeeded(number) }
            }
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
        }
        isLoading = false
    }

    /// Contenus secondaires (similaires, distribution, bandes-annonces) : un échec
    /// ne doit ni masquer le détail, ni vider le contenu déjà affiché.
    private func loadExtras(forceRefresh: Bool = false) async {
        isLoadingExtras = true
        async let similar = tmdb.similar(tmdbId, type: type, forceRefresh: forceRefresh)
        async let credits = tmdb.credits(tmdbId, type: type, forceRefresh: forceRefresh)
        async let videos = tmdb.videos(tmdbId, type: type, forceRefresh: forceRefresh)

        if let similarResults = try? await similar {
            self.similar = similarResults
            similarSeenKeys = await api.seenStateKeys(for: similarResults)
        }
        if let credits = try? await credits {
            cast = Array(credits.cast.prefix(12))
            crew = topCrew(from: credits.crew)
        }
        if let videos = try? await videos {
            trailers = filterTrailers(videos.results)
        }
        isLoadingExtras = false
    }

    /// Sélectionne les bandes-annonces : YouTube, type Trailer/Teaser,
    /// langue française d'abord puis anglaise (max 6), comme le client web.
    private func filterTrailers(_ videos: [TMDBVideo]) -> [TMDBVideo] {
        func matches(_ v: TMDBVideo, lang: String) -> Bool {
            v.language == lang && v.site == "YouTube" && (v.type == "Trailer" || v.type == "Teaser")
        }
        let fr = videos.filter { matches($0, lang: "fr") }
        let en = videos.filter { matches($0, lang: "en") }
        return Array((fr + en).prefix(6))
    }

    /// Garde les membres clés de l'équipe (réalisation, scénario, production…),
    /// sans doublon de personne.
    private func topCrew(from crew: [TMDBCrewMember]) -> [TMDBCrewMember] {
        let priorityJobs = ["Director", "Creator", "Writer", "Screenplay", "Story", "Producer", "Executive Producer", "Original Music Composer", "Composer", "Director of Photography", "Editor"]
        let filtered = crew.filter { priorityJobs.contains($0.job ?? "") }
        var seen = Set<Int>()
        var result: [TMDBCrewMember] = []
        for member in filtered where !seen.contains(member.id) {
            seen.insert(member.id)
            result.append(member)
        }
        return Array(result.prefix(10))
    }

    // ── Actions (optimistes) ──────────────────────────────────────────────

    func toggleSeen() async {
        guard !seenPending else { return }
        let newValue = !seen
        seenPending = true
        defer { seenPending = false }

        // Séries : marquer la série « vue » doit propager à toutes ses saisons/épisodes
        // (et inversement pour « non vue »), via l'endpoint dédié /Shows/{id}/seen.
        if type == .tv {
            await toggleShowSeen(newValue)
            return
        }

        let previousState = state
        applyLocalState(seen: newValue, liked: liked)
        do {
            try await api.markSeen(tmdbId: tmdbId, type: type, seen: newValue,
                                   posterPath: posterPath, runtime: movie?.runtime,
                                   genres: movie?.genres ?? [])
            if newValue { Haptics.success() }
        } catch {
            state = previousState
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
    }

    /// Marque la série entière vue / non vue et propage à toutes ses saisons/épisodes.
    private func toggleShowSeen(_ newValue: Bool) async {
        // Toutes les saisons réelles avec leurs numéros d'épisodes (1...episodeCount).
        let allSeasons: [(seasonNumber: Int, episodeNumbers: [Int])] = seasons.compactMap { season in
            let count = season.episodeCount ?? 0
            guard count > 0 else { return nil }
            return (season.seasonNumber, Array(1...count))
        }

        // Sauvegarde pour rollback.
        let previousState = state
        let previousEpisodes = episodesSeen
        let previousCounts = episodeWatchCounts

        // Mise à jour optimiste : état global + set d'épisodes.
        applyLocalState(seen: newValue, liked: liked)
        if newValue {
            for season in allSeasons {
                setEpisodesSeen(season: season.seasonNumber, episodes: season.episodeNumbers, seen: true)
            }
        } else {
            episodesSeen.removeAll()
            episodeWatchCounts.removeAll()
        }

        do {
            try await api.markShowSeen(showTmdbId: tmdbId, seen: newValue, seasons: allSeasons,
                                       posterPath: posterPath, genres: show?.genres ?? [])
            if newValue { Haptics.success() }
        } catch {
            state = previousState
            episodesSeen = previousEpisodes
            episodeWatchCounts = previousCounts
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
    }

    func toggleLiked() async {
        guard !likedPending else { return }
        let newValue = !liked
        likedPending = true
        defer { likedPending = false }
        applyLocalState(seen: seen, liked: newValue)
        do {
            try await api.markLiked(tmdbId: tmdbId, type: type, liked: newValue, posterPath: posterPath)
        } catch {
            applyLocalState(seen: seen, liked: !newValue)
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
    }

    /// Ajoute / retire le média de la watchlist (mise à jour optimiste).
    func toggleWatchlist() async {
        guard !watchlistPending else { return }
        let adding = !inWatchlist
        let previous = state
        watchlistPending = true
        defer { watchlistPending = false }
        setWatchlistMembership(adding)
        do {
            if adding {
                try await api.addToWatchlist(tmdbId: tmdbId, type: type,
                                             posterPath: posterPath, runtime: movie?.runtime,
                                             genres: movie?.genres ?? show?.genres ?? [])
            } else {
                try await api.removeFromWatchlist(tmdbId: tmdbId, type: type)
            }
            await syncReleaseNotifications(adding: adding)
        } catch {
            state = previous
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
    }

    /// Met à jour localement l'appartenance à la watchlist dans `state.listIds`.
    private func setWatchlistMembership(_ member: Bool) {
        guard let watchlistId else { return }
        setListMembership(watchlistId, member: member)
    }

    /// Ajoute / retire le média d'une liste personnalisée (mise à jour optimiste).
    func toggleList(_ listId: Int) async {
        guard listPendingId == nil else { return }
        let adding = !isInList(listId)
        let previous = state
        listPendingId = listId
        setListMembership(listId, member: adding)
        do {
            if adding {
                try await api.addItemToList(listId: listId, tmdbId: tmdbId, type: type, posterPath: posterPath, genres: genres)
            } else {
                try await api.removeItemFromList(listId: listId, tmdbId: tmdbId, type: type)
            }
        } catch {
            state = previous
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
        listPendingId = nil
    }

    /// Le suivi des sorties découle de la watchlist (côté serveur) : on répercute
    /// l'ajout / le retrait sur les notifications locales.
    private func syncReleaseNotifications(adding: Bool) async {
        guard NotificationPreferences.delivery == .tracker else { return }
        if adding {
            // La reconstruction complète découvre immédiatement les sorties du média
            // ajouté (s'il n'est pas encore sorti, le serveur le suit déjà).
            Task { try? await NotificationSyncService.shared.sync(forceRefresh: true) }
        } else {
            await LocalNotificationService.shared.cancel(tmdbId: tmdbId, type: type)
        }
    }

    /// Met à jour localement l'appartenance à une liste dans `state.listIds`.
    private func setListMembership(_ listId: Int, member: Bool) {
        guard let current = state else { return }
        var ids = current.listIds
        if member {
            if !ids.contains(listId) { ids.append(listId) }
        } else {
            ids.removeAll { $0 == listId }
        }
        state = UserState(tmdbId: current.tmdbId, seen: current.seen, watchCount: current.watchCount,
                          liked: current.liked, listIds: ids)
    }

    // ── Saisons / épisodes ────────────────────────────────────────────────

    func epKey(_ season: Int, _ episode: Int) -> String { "\(season)-\(episode)" }

    func isEpisodeSeen(season: Int, episode: Int) -> Bool {
        episodesSeen.contains(epKey(season, episode))
    }

    /// Nombre d'épisodes vus d'une saison, dérivé du set (sans charger les épisodes).
    func seenCount(inSeason season: Int) -> Int {
        let prefix = "\(season)-"
        return episodesSeen.filter { $0.hasPrefix(prefix) }.count
    }

    /// Saison entièrement vue, dérivé du set + episodeCount (sans charger les épisodes).
    func isSeasonFullySeen(_ season: Int, episodeCount: Int) -> Bool {
        episodeCount > 0 && seenCount(inSeason: season) >= episodeCount
    }

    /// Sélectionne une saison dans le menu et charge ses épisodes au besoin.
    func selectSeason(_ number: Int) async {
        seasonPickedByUser = true
        guard expandedSeason != number else { return }
        expandedSeason = number
        await loadSeasonIfNeeded(number)
    }

    /// Saison ouverte par défaut : la première non terminée (là où on en est),
    /// sinon la dernière — comme la reprise de lecture des apps vidéo.
    /// Saison ouverte par défaut : celle de la lecture en cours, sinon celle du prochain
    /// épisode à regarder (après le dernier vu), sinon la première.
    private func defaultSeasonNumber() -> Int? {
        if let season = resumeEntry?.seasonNumber, seasons.contains(where: { $0.seasonNumber == season }) {
            return season
        }
        return (nextEpisodeToWatch()?.season ?? orderedSeasons.first?.seasonNumber ?? seasons.first?.seasonNumber)
    }

    private func loadSeasonIfNeeded(_ number: Int) async {
        guard seasonEpisodes[number] == nil, let showId = show?.id else { return }
        loadingSeasons.insert(number)
        if let detail = try? await tmdb.season(showId: showId, seasonNumber: number) {
            seasonEpisodes[number] = detail.episodes
        }
        loadingSeasons.remove(number)
    }

    func toggleEpisodeSeen(season: Int, episode: Int) async {
        guard let showId = show?.id else { return }
        let newSeen = !isEpisodeSeen(season: season, episode: episode)

        setEpisodesSeen(season: season, episodes: [episode], seen: newSeen)

        do {
            try await api.markEpisodeSeen(showTmdbId: showId, season: season, episode: episode, seen: newSeen)
        } catch {
            setEpisodesSeen(season: season, episodes: [episode], seen: !newSeen)
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
        await syncShowSeen()
    }

    func toggleSeasonSeen(_ season: Int, episodeCount: Int) async {
        guard let showId = show?.id else { return }
        let newSeen = !isSeasonFullySeen(season, episodeCount: episodeCount)
        // Si les épisodes ne sont pas chargés, on utilise 1...episodeCount (comme le bouton série).
        let numbers = seasonEpisodes[season]?.map(\.episodeNumber)
            ?? (episodeCount > 0 ? Array(1...episodeCount) : [])
        guard !numbers.isEmpty else { return }
        let previous = episodesSeen
        let previousCounts = episodeWatchCounts

        setEpisodesSeen(season: season, episodes: numbers, seen: newSeen)

        do {
            try await api.markSeasonSeen(showTmdbId: showId, season: season, seen: newSeen, episodeNumbers: numbers)
            if newSeen { Haptics.success() }
        } catch {
            episodesSeen = previous
            episodeWatchCounts = previousCounts
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
        await syncShowSeen()
    }

    /// Recalcule l'état "vu" global de la série à partir des épisodes (vue quand toutes
    /// ses saisons réelles le sont) et le persiste si la valeur a changé.
    private func syncShowSeen() async {
        let derived = computeShowSeen()
        guard derived != seen else { return }

        applyLocalState(seen: derived, liked: liked)
        do {
            try await api.markSeen(tmdbId: tmdbId, type: type, seen: derived,
                                   posterPath: posterPath, runtime: movie?.runtime,
                                   genres: show?.genres ?? [])
        } catch {
            // Optimiste : réconcilié au prochain reload.
        }
    }

    /// Vrai si toutes les saisons réelles (épisodes connus) sont vues.
    private func computeShowSeen() -> Bool {
        let real = seasons.filter { ($0.episodeCount ?? 0) > 0 }
        guard !real.isEmpty else { return false }
        return real.allSatisfy { isSeasonFullySeen($0.seasonNumber, episodeCount: $0.episodeCount ?? 0) }
    }

    /// Ajoute / retire d'un coup plusieurs épisodes d'une saison du set des épisodes vus.
    /// Comme côté backend, passer à « non vu » efface l'historique de l'épisode.
    private func setEpisodesSeen(season: Int, episodes: [Int], seen: Bool) {
        for episode in episodes {
            let key = epKey(season, episode)
            if seen {
                episodesSeen.insert(key)
            } else {
                episodesSeen.remove(key)
                episodeWatchCounts[key] = nil
            }
        }
    }

    /// Met à jour l'état local en reproduisant la bascule du backend : passer à vu
    /// crée un premier visionnage, repasser à non vu efface tout l'historique.
    private func applyLocalState(seen: Bool, liked: Bool) {
        let count = seen ? max(1, watchCount) : 0
        applyLocalState(seen: seen, watchCount: count, liked: liked)
    }

    private func applyLocalState(seen: Bool, watchCount: Int, liked: Bool) {
        state = UserState(tmdbId: tmdbId, seen: seen, watchCount: watchCount,
                          liked: liked, listIds: state?.listIds ?? [])
    }

    // ── Historique des visionnages ────────────────────────────────────────

    /// Nombre de visionnages d'un épisode (0 s'il n'est pas vu).
    func episodeWatchCount(season: Int, episode: Int) -> Int {
        let key = epKey(season, episode)
        guard episodesSeen.contains(key) else { return 0 }
        return episodeWatchCounts[key] ?? 1
    }

    /// Cible « film / série » de la feuille d'historique, avec les métadonnées
    /// nécessaires si le backend doit créer le média à l'ajout d'un visionnage.
    var mediaWatchTarget: WatchHistoryTarget {
        .media(tmdbId: tmdbId, type: type, posterPath: posterPath,
               runtime: movie?.runtime, title: title, genres: genres)
    }

    func episodeWatchTarget(season: Int, episode: Int) -> WatchHistoryTarget? {
        guard let showId = show?.id else { return nil }
        return .episode(showTmdbId: showId, season: season, episode: episode)
    }

    /// « Revu aujourd'hui » : ajoute un visionnage daté de maintenant au film / à la série.
    func addWatchNow() async {
        guard !quickWatchPending else { return }
        quickWatchPending = true
        defer { quickWatchPending = false }
        do {
            _ = try await api.addWatch(tmdbId: tmdbId, type: type, watchedAt: Date(),
                                       posterPath: posterPath, runtime: movie?.runtime,
                                       title: title, genres: genres)
            applyLocalState(seen: true, watchCount: watchCount + 1, liked: liked)
            Haptics.success()
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
    }

    /// « Revu aujourd'hui » pour un épisode.
    func addEpisodeWatchNow(season: Int, episode: Int) async {
        guard let showId = show?.id else { return }
        let count = episodeWatchCount(season: season, episode: episode)
        do {
            _ = try await api.addEpisodeWatch(showTmdbId: showId, season: season, episode: episode, watchedAt: Date())
            applyEpisodeWatchCount(season: season, episode: episode, count: count + 1)
            Haptics.success()
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
        await syncShowSeen()
    }

    /// Répercute un changement fait dans la feuille d'historique (ajout / suppression).
    func applyWatchCount(_ count: Int, for target: WatchHistoryTarget) async {
        switch target {
        case .media:
            applyLocalState(seen: count > 0, watchCount: count, liked: liked)
        case let .episode(_, season, episode):
            applyEpisodeWatchCount(season: season, episode: episode, count: count)
            await syncShowSeen()
        }
    }

    private func applyEpisodeWatchCount(season: Int, episode: Int, count: Int) {
        let key = epKey(season, episode)
        if count > 0 {
            episodesSeen.insert(key)
            episodeWatchCounts[key] = count
        } else {
            episodesSeen.remove(key)
            episodeWatchCounts[key] = nil
        }
    }

    private func formatMoney(_ amount: Int?) -> String? {
        guard let amount, amount > 0 else { return nil }
        return Self.moneyFormatter.string(from: NSNumber(value: amount))
    }

    private static let moneyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = 0
        return formatter
    }()
}
