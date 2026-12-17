//
//  PlaybackSession.swift
//  Tracker
//
//  Une lecture en streaming, commune à iOS et macOS : lien direct AllDebrid lu par
//  KSPlayer (AVPlayer d'abord, FFmpeg en secours pour MKV, HEVC, EAC3, DTS…), pistes
//  audio / sous-titres préférées, format d'image et envoi périodique de la position.
//  Chaque app ne fournit que l'interface du lecteur autour de `coordinator`.
//

import AVFoundation
import CoreAudioTypes
import Foundation
import KSPlayer
import SwiftUI

// MARK: - Session

/// Façon d'afficher l'image dans l'écran.
enum VideoFormat: String, CaseIterable, Identifiable {
    /// Image entière (bandes noires si besoin).
    case fit
    /// Remplit l'écran en rognant les bords.
    case fill
    /// Remplit l'écran en déformant l'image.
    case stretch
    /// Ratio forcé (fichier mal encodé) : l'image est déformée à ce ratio, centrée.
    case ratio16x9, ratio4x3, ratio21x9

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fit: "Ajuster (image entière)"
        case .fill: "Remplir l'écran (rogner)"
        case .stretch: "Étirer"
        case .ratio16x9: "16:9"
        case .ratio4x3: "4:3"
        case .ratio21x9: "21:9 (2,39:1)"
        }
    }

    var forcedRatio: CGFloat? {
        switch self {
        case .ratio16x9: 16.0 / 9.0
        case .ratio4x3: 4.0 / 3.0
        case .ratio21x9: 2.39
        default: nil
        }
    }

    var contentMode: UIViewContentMode {
        switch self {
        case .fit: .scaleAspectFit
        case .fill: .scaleAspectFill
        default: .scaleToFill
        }
    }

    /// Cadre de la vidéo dans `container` : tout l'écran, ou le plus grand rectangle au ratio forcé.
    func frame(in container: CGSize) -> CGSize {
        guard let ratio = forcedRatio, container.width > 0, container.height > 0 else { return container }
        return container.width / container.height > ratio
            ? CGSize(width: container.height * ratio, height: container.height)
            : CGSize(width: container.width, height: container.width / ratio)
    }
}

/// Une lecture : le lien direct, le lecteur et l'envoi périodique de la position.
@Observable
final class PlaybackSession: Identifiable {
    /// Intervalle d'enregistrement de la position pendant la lecture.
    private static let saveInterval: TimeInterval = 10
    /// Zone de fin (générique) : 4 % de la durée, entre 1 et 5 minutes. Même règle que le
    /// serveur (PlaybackService.EndWindowSeconds) : l'épisode y est marqué vu et le lecteur
    /// propose l'épisode suivant au même moment.
    static func endWindow(duration: TimeInterval) -> TimeInterval { min(max(duration * 0.04, 60), 300) }

    let id = UUID()
    let url: URL
    let target: StreamTarget
    let magnet: String
    let fileName: String
    let release: ReleaseInfo?
    @ObservationIgnored let coordinator = KSVideoPlayer.Coordinator()
    @ObservationIgnored let options: PreferredTrackOptions
    @ObservationIgnored private let preferences: TrackPreferences
    /// Le sous-titre préféré n'est appliqué qu'une fois, quand KSPlayer a listé les pistes intégrées.
    @ObservationIgnored private var subtitlePreferenceApplied = false

    /// Vrai sur la fin de la vidéo (ou une fois terminée).
    private(set) var isNearEnd = false
    /// Position et durée affichées par la barre de progression.
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isPlaying = false
    /// Chargement initial ou remplissage du tampon (indicateur au centre).
    private(set) var isBuffering = true
    /// Sous-titre affiché (identifiant KSPlayer), nil = désactivés.
    private(set) var selectedSubtitleID: String?
    /// Piste audio jouée (identifiant KSPlayer). Observée : `isEnabled` de KSPlayer ne l'est pas.
    private(set) var selectedAudioID: Int32?

    @ObservationIgnored private let onSaved: (SavePlaybackProgressResult) -> Void
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var stopped = false

    init(url: URL, target: StreamTarget, magnet: String, fileName: String, release: ReleaseInfo?,
         startAt: TimeInterval, preferences: TrackPreferences = .none,
         onSaved: @escaping (SavePlaybackProgressResult) -> Void) {
        self.url = url
        self.preferences = preferences
        options = PreferredTrackOptions(preferences: preferences)
        // Sous-titres préférés : on choisit nous-mêmes au lieu de la première piste activée par KSPlayer.
        if preferences.subtitle != nil { options.autoSelectEmbedSubtitle = false }
        self.target = target
        self.magnet = magnet
        self.fileName = fileName
        self.release = release
        self.onSaved = onSaved
        options.startPlayTime = startAt
        // Le lecteur peut appeler ces callbacks hors du thread principal : on y revient explicitement.
        coordinator.onPlay = { @Sendable [weak self] current, total in
            Task { @MainActor in self?.tick(current: current, total: total) }
        }
        coordinator.onStateChanged = { @Sendable [weak self] _, state in
            // KSPlayerState n'est pas Sendable : on n'en passe que des booléens.
            let playing = state.isPlaying
            let buffering = state == .preparing || state == .initialized || state == .buffering
            let paused = state == .paused
            let ready = state == .readyToPlay
            Task { @MainActor in
                // KSPlayer remet « ajuster » à chaque ouverture du fichier : on réapplique le format choisi.
                if ready {
                    self?.applyVideoFormat()
                    self?.applyAudioSettings()
                }
                self?.apply(playing: playing, buffering: buffering, paused: paused)
            }
        }
        coordinator.onFinish = { @Sendable [weak self] _, _ in
            Task { @MainActor in
                self?.isNearEnd = true
                self?.save()
            }
        }
    }

    /// Format d'image choisi (ajuster, remplir, étirer, ratio forcé).
    private(set) var videoFormat: VideoFormat = .fit

    func setVideoFormat(_ format: VideoFormat) {
        guard format != videoFormat else { return }
        videoFormat = format
        applyVideoFormat()
        Haptics.selection()
    }

    private func applyVideoFormat() {
        coordinator.playerLayer?.player.contentMode = videoFormat.contentMode
    }

    private func apply(playing: Bool, buffering: Bool, paused: Bool) {
        isPlaying = playing
        isBuffering = buffering
        if paused { save() }
    }

    // ── Commandes ─────────────────────────────────────────────────────────

    func togglePlay() {
        guard let layer = coordinator.playerLayer else { return }
        if coordinator.state.isPlaying { layer.pause() } else { layer.play() }
    }

    func seek(to time: TimeInterval) {
        position = time
        coordinator.seek(time: time)
    }

    // ── Volume et vitesse ──

    /// Volume (0…1), conservé d'une lecture à l'autre.
    private(set) var volume: Float = UserDefaults.standard.object(forKey: "player.volume") as? Float ?? 1
    private(set) var isMuted = false
    /// Vitesse de lecture (1 = normale).
    private(set) var rate: Float = 1

    func setVolume(_ value: Float) {
        volume = min(max(0, value), 1)
        UserDefaults.standard.set(volume, forKey: "player.volume")
        if isMuted && volume > 0 { isMuted = false }
        applyAudioSettings()
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        applyAudioSettings()
    }

    func setRate(_ value: Float) {
        rate = value
        coordinator.playerLayer?.player.playbackRate = value
    }

    /// Réapplique volume, sourdine et vitesse (le lecteur les réinitialise à l'ouverture du fichier).
    private func applyAudioSettings() {
        guard let player = coordinator.playerLayer?.player else { return }
        player.playbackVolume = volume
        player.isMuted = isMuted
        if player.playbackRate != rate { player.playbackRate = rate }
    }

    var audioTracks: [any MediaPlayerTrack] {
        coordinator.playerLayer?.player.tracks(mediaType: .audio) ?? []
    }

    func select(_ track: any MediaPlayerTrack) {
        coordinator.playerLayer?.player.select(track: track)
        selectedAudioID = track.trackID
    }

    /// Ce que montre le panneau d'informations : qualité du fichier et statistiques en direct de KSPlayer.
    struct InfoSnapshot {
        var engine: String
        var hardwareDecode: Bool
        var fileSize: Double
        var duration: TimeInterval
        var videoSize: CGSize
        var videoCodec: String?
        var bitDepth: Int32
        var dynamicRange: String?
        var frameRate: Float
        var audioName: String?
        var audioCodec: String?
        var audioChannels: Int
        /// Débits mesurés par KSPlayer (bits/s).
        var videoBitrate: Int
        var audioBitrate: Int
        var displayFPS: Double
        var droppedFrames: UInt32
        var avSyncDiff: Double
        /// Octets lus depuis l'ouverture (pour mesurer le débit reçu).
        var bytesRead: Int64
        var bufferAhead: TimeInterval
    }

    func infoSnapshot() -> InfoSnapshot? {
        // KSPlayer lit ces statistiques dans les structures FFmpeg, libérées à la fermeture ou en cas
        // d'erreur : on ne les interroge que lorsque le fichier est ouvert et la lecture en cours.
        let state = coordinator.state
        guard !stopped, state != .initialized, state != .preparing, state != .error,
              let player = coordinator.playerLayer?.player else { return nil }
        let videoTracks = player.tracks(mediaType: .video)
        let video = videoTracks.first(where: { $0.isEnabled }) ?? videoTracks.first
        let audio = player.tracks(mediaType: .audio).first(where: { $0.isEnabled })
        let info = player.dynamicInfo
        let size = video?.naturalSize ?? .zero
        return InfoSnapshot(
            engine: player is KSMEPlayer ? "KSPlayer (FFmpeg)" : "AVPlayer",
            hardwareDecode: options.hardwareDecode,
            fileSize: player.fileSize,
            duration: player.duration,
            videoSize: size == .zero ? player.naturalSize : size,
            videoCodec: video.map(Self.codecLabel),
            bitDepth: video?.bitDepth ?? 0,
            dynamicRange: video?.dynamicRange.flatMap(Self.rangeLabel),
            frameRate: video?.nominalFrameRate ?? 0,
            audioName: audio?.displayName,
            audioCodec: audio.map(Self.codecLabel),
            audioChannels: Int(audio?.audioStreamBasicDescription?.mChannelsPerFrame ?? 0),
            videoBitrate: info?.videoBitrate ?? 0,
            audioBitrate: info?.audioBitrate ?? 0,
            displayFPS: info?.displayFPS ?? 0,
            droppedFrames: info?.droppedVideoFrameCount ?? 0,
            avSyncDiff: info?.audioVideoSyncDiff ?? 0,
            bytesRead: info?.bytesRead ?? 0,
            bufferAhead: max(0, player.playableTime - player.currentPlaybackTime))
    }

    /// « hevc (Main 10) », « truehd »… ; à défaut le code FourCC de la piste.
    private static func codecLabel(_ track: any MediaPlayerTrack) -> String {
        if let ffmpeg = track as? FFmpegAssetTrack, !ffmpeg.codecName.isEmpty { return ffmpeg.codecName }
        let code = track.codecType
        let chars = [24, 16, 8, 0].compactMap { UnicodeScalar((code >> $0) & 0xFF).map(Character.init) }
        return String(chars).trimmingCharacters(in: .whitespaces)
    }

    private static func rangeLabel(_ range: DynamicRange) -> String? {
        switch range {
        case .sdr: nil
        case .hdr10: "HDR10"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        @unknown default: "HDR"
        }
    }

    /// Sous-titres disponibles (intégrés au fichier ou externes) : identifiant + nom affiché.
    var subtitleChoices: [(id: String, name: String)] {
        coordinator.subtitleModel.subtitleInfos.map { ($0.subtitleID, $0.name) }
    }

    func selectSubtitle(_ id: String?) {
        let model = coordinator.subtitleModel
        model.selectedSubtitleInfo = id.flatMap { id in model.subtitleInfos.first { $0.subtitleID == id } }
        selectedSubtitleID = model.selectedSubtitleInfo?.subtitleID
    }

    private func tick(current: TimeInterval, total: TimeInterval) {
        guard !stopped, current.isFinite, total.isFinite, total > 0 else { return }
        position = current
        duration = total
        // KSPlayer peut activer seul les sous-titres intégrés : la coche du menu doit le refléter.
        let subtitleID = coordinator.subtitleModel.selectedSubtitleInfo?.subtitleID
        if subtitleID != selectedSubtitleID { selectedSubtitleID = subtitleID }
        applySubtitlePreference()
        // Idem pour la piste audio choisie par défaut à l'ouverture du fichier.
        let audioID = audioTracks.first(where: { $0.isEnabled })?.trackID
        if audioID != selectedAudioID { selectedAudioID = audioID }
        let nearEnd = total - current <= Self.endWindow(duration: total)
        let enteredEnd = nearEnd && !isNearEnd
        if nearEnd != isNearEnd { isNearEnd = nearEnd }
        // Entrée dans la zone de fin : enregistrement immédiat, pour que « vu » arrive en
        // même temps que la proposition d'épisode suivant (et pas jusqu'à 10 s plus tard).
        if enteredEnd || Date().timeIntervalSince(lastSave) >= Self.saveInterval { save() }
    }

    /// Sélectionne le sous-titre préféré dès que les pistes intégrées sont connues.
    private func applySubtitlePreference() {
        guard !subtitlePreferenceApplied, preferences.subtitle != nil else { return }
        let infos = coordinator.subtitleModel.subtitleInfos
        guard !infos.isEmpty else { return }
        subtitlePreferenceApplied = true
        let tracks = infos.map { info in
            TrackPreferences.Track(language: (info as? any MediaPlayerTrack)?.languageCode, title: info.name)
        }
        let audio = audioTracks.first(where: { $0.isEnabled })
            .map { TrackPreferences.Track(language: $0.languageCode, title: $0.name) }
        guard case .some(let index) = preferences.subtitleIndex(in: tracks, audio: audio) else { return }
        selectSubtitle(index.map { infos[$0].subtitleID })
    }

    /// Fermeture du lecteur : dernier enregistrement de la position.
    func stop() {
        guard !stopped else { return }
        save()
        stopped = true
    }

    private func save() {
        guard !stopped, position >= 1, duration > 0 else { return }
        lastSave = Date()
        let payload = SavePlaybackProgressRequest(
            tmdbId: target.tmdbId, mediaType: target.mediaType,
            seasonNumber: target.seasonNumber, episodeNumber: target.episodeNumber,
            positionSeconds: position.rounded(.down), durationSeconds: duration.rounded(.down),
            magnet: magnet, fileName: fileName,
            title: target.title, posterPath: target.posterPath, runtime: target.runtime)
        let onSaved = onSaved
        Task {
            // Silencieux en cas d'échec : le prochain tick réessaiera.
            guard let result = try? await APIService.shared.savePlaybackProgress(payload) else { return }
            onSaved(result)
            if result.markedSeen { Haptics.success() }
        }
    }
}

/// Options KSPlayer qui choisissent la piste audio selon les réglages.
nonisolated final class PreferredTrackOptions: KSOptions, @unchecked Sendable {
    private let preferences: TrackPreferences

    init(preferences: TrackPreferences) {
        self.preferences = preferences
        super.init()
    }

    override func wantedAudio(tracks: [any MediaPlayerTrack]) -> Int? {
        preferences.audioIndex(in: tracks.map { TrackPreferences.Track(language: $0.languageCode, title: $0.name) })
    }
}

extension MediaPlayerTrack {
    /// « Français », « English (5.1) »… ; à défaut le nom brut de la piste.
    var displayName: String {
        if let code = languageCode, let language = Locale.current.localizedString(forLanguageCode: code) {
            let name = name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty || name.lowercased() == code.lowercased() ? language.capitalized : "\(language.capitalized) · \(name)"
        }
        return name.isEmpty ? "Piste \(trackID)" : name
    }
}
