//
//  PlaybackLauncher.swift
//  Tracker
//
//  Lance une lecture en streaming (en un clic, d'une source précise ou en reprise)
//  et expose son état aux écrans : chargement, échec, lecture en cours.
//
//  Commun à iOS et macOS (la session de lecture est dans TrackerKit/Playback) ; chaque
//  app présente son propre écran de lecteur quand `state` passe à `.playing`.
//

import Foundation
import Observation

// MARK: - Lanceur

/// Lecteur global de l'app (présenté depuis la racine) : n'importe quel écran lance une
/// lecture, le lecteur plein écran s'ouvre par-dessus avec un état de chargement.
@Observable
final class PlaybackLauncher {
    static let shared = PlaybackLauncher()

    enum State {
        case idle
        case loading(StreamTarget, message: String)
        case failed(StreamTarget, message: String)
        case playing(PlaybackSession)
    }

    private(set) var state: State = .idle
    /// Dernière position enregistrée ; `saveRevision` change à chaque enregistrement
    /// pour que les écrans l'observent (`onChange`) : barres de progression, état « vu ».
    private(set) var lastSaved: SavePlaybackProgressResult?
    private(set) var saveRevision = 0
    /// Change à chaque fermeture du lecteur (ex. rafraîchir « Continuer la lecture »).
    private(set) var closeRevision = 0

    /// Épisode suivant d'une cible, fourni par la fiche de série ouverte (seule à connaître les saisons).
    @ObservationIgnored private var nextEpisodeProvider: (owner: ObjectIdentifier, next: (StreamTarget) -> StreamTarget?)?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Invalide une fermeture en attente de la rotation (voir `close()`).
    @ObservationIgnored private var closeToken = 0

    func nextEpisode(after target: StreamTarget) -> StreamTarget? {
        nextEpisodeProvider?.next(target)
    }

    func setNextEpisodeProvider(owner: AnyObject, _ next: @escaping (StreamTarget) -> StreamTarget?) {
        nextEpisodeProvider = (ObjectIdentifier(owner), next)
    }

    func clearNextEpisodeProvider(owner: AnyObject) {
        if nextEpisodeProvider?.owner == ObjectIdentifier(owner) { nextEpisodeProvider = nil }
    }

    private func didSave(_ result: SavePlaybackProgressResult) {
        lastSaved = result
        saveRevision += 1
    }

    var isPresented: Bool {
        get { if case .idle = state { false } else { true } }
        set { if !newValue { close() } }
    }

    /// Lecture en un clic : le backend choisit la meilleure source en cache.
    func autoPlay(_ target: StreamTarget) {
        launch(target, message: "Recherche de la meilleure source…") {
            let result = try await APIService.shared.autoPlay(AutoPlayRequest(
                tmdbId: target.tmdbId, mediaType: target.mediaType, title: target.title, year: target.year,
                seasonNumber: target.seasonNumber, episodeNumber: target.episodeNumber,
                originalTitle: target.originalTitle))
            return (result.magnet, result.stream, 0, result.release)
        }
    }

    /// Lecture d'une source choisie, éventuellement d'un fichier précis du torrent.
    func playSource(_ target: StreamTarget, magnet: String, fileName: String? = nil,
                    startAt: Double = 0, release: ReleaseInfo? = nil) {
        launch(target, message: startAt > 0 ? "Reprise de la lecture…" : "Préparation de la lecture…") {
            let stream = try await APIService.shared.resolveStream(StreamResolveRequest(
                magnet: magnet, fileName: fileName,
                seasonNumber: target.seasonNumber, episodeNumber: target.episodeNumber))
            return (magnet, stream, startAt, release)
        }
    }

    /// Reprend exactement le fichier et la position enregistrés.
    func resume(_ target: StreamTarget, progress: PlaybackProgress, fromStart: Bool = false) {
        playSource(target, magnet: progress.magnet, fileName: progress.fileName,
                   startAt: fromStart ? 0 : progress.positionSeconds)
    }

    func close() {
        task?.cancel()
        if case .playing(let session) = state { session.stop() }
        closeToken += 1
        #if os(iOS)
        // Rotation en portrait d'abord, fermeture ensuite : l'app réapparaît directement à la bonne
        // taille. Une relance ou une autre fermeture pendant l'attente annule celle-ci.
        let token = closeToken
        OrientationLock.portrait { [weak self] in
            guard let self, self.closeToken == token else { return }
            self.finishClose()
        }
        #else
        finishClose()
        #endif
    }

    private func finishClose() {
        let wasOpen = isPresented
        state = .idle
        if wasOpen { closeRevision += 1 }
    }

    private func launch(_ target: StreamTarget, message: String,
                        resolve: @escaping () async throws -> (String, StreamResolveResult, Double, ReleaseInfo?)) {
        task?.cancel()
        closeToken += 1
        if case .playing(let session) = state { session.stop() }
        state = .loading(target, message: message)
        task = Task {
            do {
                // Réglages en parallèle de la résolution : pistes audio/sous-titres préférées.
                async let settings = try? APIService.shared.settings()
                let (magnet, stream, startAt, release) = try await resolve()
                let preferences = TrackPreferences(settings: await settings)
                guard !Task.isCancelled else { return }
                guard let url = URL(string: stream.directLink) else {
                    state = .failed(target, message: "Lien de lecture invalide.")
                    return
                }
                state = .playing(PlaybackSession(url: url, target: target, magnet: magnet,
                                                 fileName: stream.fileName, release: release, startAt: startAt,
                                                 preferences: preferences) { result in
                    // Le lanceur est un singleton : la capture forte est sans conséquence.
                    self.didSave(result)
                })
            } catch {
                guard !Task.isCancelled, !error.isCancellation else { return }
                state = .failed(target, message: error.localizedDescription)
                Haptics.error()
            }
        }
    }
}
