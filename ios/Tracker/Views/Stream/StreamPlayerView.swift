//
//  StreamPlayerView.swift
//  Tracker
//
//  Lecture en streaming : `PlaybackLauncher` lance une lecture (en un clic, d'une
//  source précise ou en reprise) et l'écran plein écran affiche le chargement,
//  la vidéo (KSPlayer : AVPlayer d'abord, FFmpeg en secours pour MKV, HEVC, DTS…)
//  puis « Épisode suivant » en fin d'épisode. La position est envoyée au backend
//  toutes les 10 s et à la fermeture, pour reprendre depuis le web ou l'app.
//

import AVFoundation
import KSPlayer
import SwiftUI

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

    func nextEpisode(after target: StreamTarget) -> StreamTarget? {
        nextEpisodeProvider?.next(target)
    }

    func setNextEpisodeProvider(owner: AnyObject, _ next: @escaping (StreamTarget) -> StreamTarget?) {
        nextEpisodeProvider = (ObjectIdentifier(owner), next)
    }

    func clearNextEpisodeProvider(owner: AnyObject) {
        if nextEpisodeProvider?.owner == ObjectIdentifier(owner) { nextEpisodeProvider = nil }
    }

    fileprivate func didSave(_ result: SavePlaybackProgressResult) {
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
        // Avant la fermeture : l'app réapparaît directement en portrait, à la bonne largeur.
        OrientationLock.portrait()
        let wasOpen = isPresented
        state = .idle
        if wasOpen { closeRevision += 1 }
    }

    private func launch(_ target: StreamTarget, message: String,
                        resolve: @escaping () async throws -> (String, StreamResolveResult, Double, ReleaseInfo?)) {
        task?.cancel()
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

extension View {
    /// Présente le lecteur plein écran piloté par `launcher`.
    func playbackPresenter(_ launcher: PlaybackLauncher) -> some View {
        modifier(PlaybackPresenter(launcher: launcher))
    }
}

private struct PlaybackPresenter: ViewModifier {
    @Bindable var launcher: PlaybackLauncher

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $launcher.isPresented) {
            PlayerScreen(launcher: launcher)
        }
    }
}

// MARK: - Écran du lecteur

private struct PlayerScreen: View {
    let launcher: PlaybackLauncher

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch launcher.state {
            case .idle:
                EmptyView()
            case let .loading(target, message):
                StatusView(title: target.displayTitle, systemImage: nil, message: message,
                           buttonTitle: "Annuler") { launcher.close() }
            case let .failed(target, message):
                StatusView(title: target.displayTitle, systemImage: "exclamationmark.circle", message: message,
                           buttonTitle: "Fermer") { launcher.close() }
            case let .playing(session):
                GlassPlayerView(session: session, next: launcher.nextEpisode(after: session.target),
                                close: { launcher.close() },
                                playNext: { launcher.autoPlay($0) })
                    .id(session.id)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { OrientationLock.allowLandscape() }
        // Filet de sécurité si le lecteur disparaît sans passer par `close()`.
        .onDisappear { OrientationLock.portrait() }
    }
}

/// Chargement / échec : titre, message et un bouton de verre pour sortir.
private struct StatusView: View {
    let title: String
    let systemImage: String?
    let message: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if let systemImage {
                Image(systemName: systemImage).font(.largeTitle).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }
            Text(title).font(.headline).multilineTextAlignment(.center)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(buttonTitle, action: action)
                .buttonStyle(.glass)
                .controlSize(.large)
        }
        .padding(32)
        .foregroundStyle(.white)
    }
}

// MARK: - Lecteur Liquid Glass

/// Vidéo KSPlayer (moteur seul) + contrôles maison en Liquid Glass, à la manière du lecteur
/// de l'app TV : fermer / titre / AirPlay / options en haut, ±10 s et lecture au centre,
/// barre de progression en bas. Un toucher affiche ou masque les contrôles ; ils se
/// masquent seuls après quelques secondes de lecture.
private struct GlassPlayerView: View {
    let session: PlaybackSession
    let next: StreamTarget?
    let close: () -> Void
    let playNext: (StreamTarget) -> Void

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    /// Feuille « Audio et sous-titres » ouverte : les contrôles ne se masquent pas pendant le choix.
    @State private var showTracks = false
    /// Panneau d'informations sur le flux (mémorisé d'une lecture à l'autre).
    @AppStorage("player.streamInfo") private var showInfo = false
    @Namespace private var glass

    var body: some View {
        ZStack {
            // Toujours la même vue (un changement de structure recréerait le lecteur et couperait la lecture) :
            // seul son cadre change, pour un ratio forcé.
            GeometryReader { geometry in
                let size = session.videoFormat.frame(in: geometry.size)
                KSVideoPlayer(coordinator: session.coordinator, url: session.url, options: session.options)
                    .frame(width: size.width, height: size.height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .clipped()
            }
            .ignoresSafeArea()
            .animation(.smooth(duration: 0.25), value: session.videoFormat)

            SubtitleOverlay(model: session.coordinator.subtitleModel)
                .allowsHitTesting(false)
                .padding(.bottom, controlsVisible ? 96 : 24)
                .animation(.smooth, value: controlsVisible)

            // Zone de toucher plein écran sous les contrôles.
            Color.clear
                .contentShape(.rect)
                .onTapGesture { toggleControls() }
                // Pincer pour remplir l'écran, écarter… à l'inverse pour revenir à l'image entière (comme l'app TV).
                .simultaneousGesture(
                    MagnifyGesture().onEnded { value in
                        if value.magnification > 1.1 { session.setVideoFormat(.fill) }
                        else if value.magnification < 0.9 { session.setVideoFormat(.fit) }
                    }
                )

            if session.isBuffering {
                ProgressView().controlSize(.large).tint(.white)
                    .allowsHitTesting(false)
            }

            if controlsVisible {
                controls
                    .transition(.opacity)
            }

            if showInfo {
                GeometryReader { geometry in
                    StreamInfoPanel(session: session, maxHeight: max(140, geometry.size.height - 12)) {
                        withAnimation(.smooth) { showInfo = false }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                .padding(.top, 76)
                .padding(.trailing, 20)
                .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topTrailing)))
            }

            if let next, session.isNearEnd {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            playNext(next)
                        } label: {
                            Label("Épisode suivant · \(next.episodeCode ?? "")", systemImage: "forward.end.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, controlsVisible ? 96 : 28)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.25), value: controlsVisible)
        .animation(.smooth, value: session.isNearEnd)
        // Attachée à la racine (et non aux contrôles) : masquer les contrôles ne ferme pas la feuille.
        .sheet(isPresented: $showTracks, onDismiss: { scheduleHide() }) {
            TrackPickerSheet(session: session)
                .presentationDetents([.medium, .large])
        }
        .onAppear { scheduleHide() }
        .onChange(of: session.isPlaying) { _, playing in
            // En pause, les contrôles restent affichés ; à la reprise, ils se masquent.
            if playing { scheduleHide() } else { hideTask?.cancel(); controlsVisible = true }
        }
        .onDisappear {
            hideTask?.cancel()
            session.stop()
        }
    }

    // ── Contrôles ─────────────────────────────────────────────────────────

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            centerButtons
            Spacer()
            bottomBar
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .foregroundStyle(.white)
        .background {
            // Léger voile en haut et en bas pour la lisibilité, sans assombrir l'image.
            LinearGradient(colors: [.black.opacity(0.55), .clear, .clear, .black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var topBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass(.clear))
                .buttonBorderShape(.circle)
                .accessibilityLabel("Fermer le lecteur")

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.target.title)
                        .font(.headline)
                        .lineLimit(1)
                    if let subtitle = episodeSubtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }
                .shadow(color: .black.opacity(0.4), radius: 4)

                Spacer(minLength: 0)

                Button {
                    withAnimation(.smooth) { showInfo.toggle() }
                    scheduleHide()
                } label: {
                    Image(systemName: showInfo ? "info.circle.fill" : "info.circle")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass(.clear))
                .buttonBorderShape(.circle)
                .accessibilityLabel("Informations de lecture")
                .accessibilityAddTraits(showInfo ? .isSelected : [])

                AirPlayView()
                    .frame(width: 44, height: 44)
                    // Le sélecteur AirPlay gère lui-même le toucher : verre non interactif.
                    .glassEffect(.clear, in: .circle)
                    .accessibilityLabel("AirPlay")

                optionsMenu
            }
        }
    }

    private var episodeSubtitle: String? {
        let parts = [session.target.episodeCode, session.target.episodeName].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Ouvre le choix des pistes audio et sous-titres. Une feuille plutôt qu'un `Menu` : un menu se fermait
    /// quand les contrôles se masquaient, et était reconstruit à chaque tic de lecture (touchers perdus).
    private var optionsMenu: some View {
        Button {
            hideTask?.cancel()
            showTracks = true
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass(.clear))
        .buttonBorderShape(.circle)
        .accessibilityLabel("Audio, sous-titres et format d'image")
    }

    private var centerButtons: some View {
        GlassEffectContainer(spacing: 28) {
            HStack(spacing: 28) {
                Button { skip(-10) } label: {
                    Image(systemName: "gobackward.10")
                        .font(.title2.weight(.semibold))
                        .frame(width: 60, height: 60)
                }
                .buttonStyle(.glass(.clear))
                .buttonBorderShape(.circle)
                .accessibilityLabel("Reculer de 10 secondes")

                Button { togglePlay() } label: {
                    Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 84, height: 84)
                }
                .buttonStyle(.glass(.clear))
                .buttonBorderShape(.circle)
                .accessibilityLabel(session.isPlaying ? "Pause" : "Lecture")

                Button { skip(10) } label: {
                    Image(systemName: "goforward.10")
                        .font(.title2.weight(.semibold))
                        .frame(width: 60, height: 60)
                }
                .buttonStyle(.glass(.clear))
                .buttonBorderShape(.circle)
                .accessibilityLabel("Avancer de 10 secondes")
            }
        }
    }

    private var bottomBar: some View {
        let duration = max(session.duration, 1)
        let position = scrubbing ? scrubPosition : session.position
        return HStack(spacing: 12) {
            Text(Timecode.string(position))
                .monospacedDigit()
            Slider(value: Binding(
                get: { position },
                set: { scrubPosition = $0 }
            ), in: 0...duration) { editing in
                if editing {
                    scrubPosition = session.position
                    scrubbing = true
                    hideTask?.cancel()
                } else {
                    session.seek(to: scrubPosition)
                    scrubbing = false
                    scheduleHide()
                }
            }
            .tint(.white)
            .accessibilityLabel("Position de lecture")
            .accessibilityValue(Timecode.string(position))
            Text("-" + Timecode.string(max(0, duration - position)))
                .monospacedDigit()
            Button {
                session.setVideoFormat(session.videoFormat == .fit ? .fill : .fit)
                scheduleHide()
            } label: {
                Image(systemName: session.videoFormat == .fit
                      ? "arrow.up.left.and.arrow.down.right"
                      : "arrow.down.right.and.arrow.up.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(session.videoFormat == .fit ? "Remplir l'écran" : "Afficher l'image entière")
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.clear, in: .capsule)
    }

    // ── Actions ───────────────────────────────────────────────────────────

    private func togglePlay() {
        session.togglePlay()
        scheduleHide()
    }

    private func skip(_ seconds: Double) {
        session.seek(to: min(max(0, session.position + seconds), session.duration))
        scheduleHide()
    }

    private func toggleControls() {
        controlsVisible.toggle()
        if controlsVisible { scheduleHide() } else { hideTask?.cancel() }
    }

    /// Masque les contrôles après 4 s de lecture sans interaction.
    private func scheduleHide() {
        hideTask?.cancel()
        controlsVisible = true
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, session.isPlaying, !scrubbing, !showTracks else { return }
            controlsVisible = false
        }
    }
}

/// Informations sur le flux lu : qualité du fichier et état de la lecture, rafraîchies chaque seconde.
/// L'app lit le fichier directement avec KSPlayer (pas de conversion côté serveur) : tout est mesuré ici.
private struct StreamInfoPanel: View {
    let session: PlaybackSession
    /// Hauteur disponible sous la barre du haut : en paysage, le contenu défile au lieu de déborder.
    let maxHeight: CGFloat
    let close: () -> Void

    @State private var snapshot: PlaybackSession.InfoSnapshot?
    /// Débit reçu (bits/s) et images perdues par seconde, mesurés entre deux relevés.
    @State private var throughput: Double?
    @State private var droppedPerSecond: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Informations de lecture")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.glass(.clear))
                .buttonBorderShape(.circle)
                .accessibilityLabel("Fermer les informations")
            }

            if let snapshot {
                // Taille naturelle si tout tient, sinon défilement (paysage sur iPhone).
                ViewThatFits(in: .vertical) {
                    details(snapshot)
                    ScrollView {
                        details(snapshot)
                    }
                    .scrollIndicators(.visible)
                    .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                Text("En attente de la vidéo…")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
        .frame(maxHeight: maxHeight, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .glassEffect(.regular.tint(.black.opacity(0.45)), in: .rect(cornerRadius: 20))
        .task { await poll() }
    }

    private func poll() async {
        var previous: (date: Date, bytes: Int64, dropped: UInt32)?
        while !Task.isCancelled {
            if let current = session.infoSnapshot() {
                let now = Date()
                if let previous, now > previous.date, current.bytesRead >= previous.bytes {
                    let elapsed = now.timeIntervalSince(previous.date)
                    throughput = Double(current.bytesRead - previous.bytes) * 8 / elapsed
                    droppedPerSecond = Double(current.droppedFrames &- previous.dropped) / elapsed
                }
                previous = (now, current.bytesRead, current.droppedFrames)
                snapshot = current
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // ── Contenu ──

    private func details(_ s: PlaybackSession.InfoSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            healthBanner(s)
            section("Source", rows: sourceRows(s))
            section("Lecture", rows: playbackRows(s))
        }
    }

    private func sourceRows(_ s: PlaybackSession.InfoSnapshot) -> [(String, String)] {
        var rows: [(String, String)] = []
        var file = [String]()
        if s.fileSize > 0 { file.append(ByteCountFormatter.string(fromByteCount: Int64(s.fileSize), countStyle: .file)) }
        if s.fileSize > 0, s.duration > 0 { file.append("\(Self.bitrate(s.fileSize * 8 / s.duration)) en moyenne") }
        if !file.isEmpty { rows.append(("Fichier", file.joined(separator: " · "))) }

        var video = [Self.resolution(s.videoSize)]
        if let codec = s.videoCodec { video.append(codec) }
        if s.bitDepth > 8 { video.append("\(s.bitDepth) bits") }
        if let range = s.dynamicRange { video.append(range) }
        if s.frameRate > 0 { video.append("\(s.frameRate.formatted(.number.precision(.fractionLength(0...3)))) i/s") }
        rows.append(("Vidéo", video.joined(separator: " · ")))

        if let audio = s.audioName {
            var parts = [audio]
            if let codec = s.audioCodec { parts.append(codec) }
            if let channels = Self.channels(s.audioChannels) { parts.append(channels) }
            rows.append(("Audio", parts.joined(separator: " · ")))
        }
        return rows
    }

    private func playbackRows(_ s: PlaybackSession.InfoSnapshot) -> [(String, String)] {
        [
            ("Lecteur", "\(s.engine), fichier lu tel quel"),
            ("Décodage", s.hardwareDecode ? "Matériel (VideoToolbox) si possible" : "Logiciel"),
            ("Débit reçu", throughput.map(Self.bitrate) ?? "—"),
            ("Débit vidéo", s.videoBitrate > 0 ? Self.bitrate(Double(s.videoBitrate)) : "—"),
            ("Débit audio", s.audioBitrate > 0 ? Self.bitrate(Double(s.audioBitrate)) : "—"),
            ("Tampon", "\(Int(s.bufferAhead.rounded())) s d'avance"),
            ("Images/s", s.displayFPS > 0 ? s.displayFPS.formatted(.number.precision(.fractionLength(1))) : "—"),
            ("Images perdues", "\(s.droppedFrames)"),
            ("Synchro A/V", "\(Int((s.avSyncDiff * 1000).rounded())) ms"),
        ]
    }

    @ViewBuilder
    private func healthBanner(_ s: PlaybackSession.InfoSnapshot) -> some View {
        let (icon, color, message): (String, Color, String) =
            if session.isBuffering {
                ("exclamationmark.triangle.fill", .yellow, "Le fichier arrive trop lentement d'AllDebrid : mise en mémoire tampon.")
            } else if droppedPerSecond > 2 {
                ("exclamationmark.triangle.fill", .orange, "L'appareil perd des images : décodage trop lourd pour cette vidéo.")
            } else {
                ("checkmark.circle.fill", .green, "Lecture fluide.")
            }
        Label(message, systemImage: icon)
            .font(.caption)
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.15), in: .rect(cornerRadius: 10))
    }

    private func section(_ title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 3) {
                ForEach(rows.indices, id: \.self) { index in
                    GridRow {
                        Text(rows[index].0)
                            .foregroundStyle(.white.opacity(0.65))
                            .gridColumnAlignment(.leading)
                        Text(rows[index].1)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.caption)
        }
    }

    // ── Mise en forme ──

    static func bitrate(_ bitsPerSecond: Double) -> String {
        bitsPerSecond >= 1_000_000
            ? "\((bitsPerSecond / 1_000_000).formatted(.number.precision(.fractionLength(1)))) Mb/s"
            : "\(Int((bitsPerSecond / 1000).rounded())) kb/s"
    }

    static func resolution(_ size: CGSize) -> String {
        let width = Int(size.width), height = Int(size.height)
        guard width > 0, height > 0 else { return "—" }
        let name = width >= 3200 || height >= 2000 ? "2160p"
            : width >= 1800 || height >= 1000 ? "1080p"
            : width >= 1200 || height >= 700 ? "720p"
            : "\(height)p"
        return "\(width)×\(height) (\(name))"
    }

    static func channels(_ count: Int) -> String? {
        switch count {
        case 0: nil
        case 1: "mono"
        case 2: "stéréo"
        case 6: "5.1"
        case 8: "7.1"
        default: "\(count) canaux"
        }
    }
}

/// Choix des pistes audio et sous-titres. Vue à part : elle ne dépend que des sélections (observées),
/// pas de la position de lecture, et n'est donc pas reconstruite pendant la lecture.
private struct TrackPickerSheet: View {
    let session: PlaybackSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                let audio = session.audioTracks
                if audio.count > 1 {
                    Section("Audio") {
                        ForEach(audio.indices, id: \.self) { index in
                            let track = audio[index]
                            choiceRow(track.displayName, selected: session.selectedAudioID == track.trackID) {
                                session.select(track)
                            }
                        }
                    }
                }
                Section {
                    Picker("Format", selection: Binding(
                        get: { session.videoFormat },
                        set: { session.setVideoFormat($0) }
                    )) {
                        ForEach(VideoFormat.allCases) { format in
                            Text(format.label).tag(format)
                        }
                    }
                    .pickerStyle(.navigationLink)
                } header: {
                    Text("Image")
                } footer: {
                    Text("Pincez la vidéo pour remplir l'écran ou revenir à l'image entière.")
                }
                Section("Sous-titres") {
                    choiceRow("Désactivés", selected: session.selectedSubtitleID == nil) {
                        session.selectSubtitle(nil)
                    }
                    ForEach(session.subtitleChoices, id: \.id) { choice in
                        choiceRow(choice.name, selected: session.selectedSubtitleID == choice.id) {
                            session.selectSubtitle(choice.id)
                        }
                    }
                }
                if let release = session.release, !release.tags.isEmpty {
                    Section("Source") {
                        Text(release.tags.map(\.label).joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Options de lecture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }

    private func choiceRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Sous-titres décodés par KSPlayer (texte ou image), en bas de l'image.
private struct SubtitleOverlay: View {
    @ObservedObject var model: SubtitleModel

    var body: some View {
        VStack {
            Spacer()
            ForEach(model.parts) { part in
                if let image = part.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 160)
                } else if let text = part.text {
                    Text(AttributedString(text))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .shadow(color: .black.opacity(0.9), radius: 2, x: 1, y: 1)
                }
            }
        }
        .padding(.horizontal, 32)
    }
}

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

    var contentMode: UIView.ContentMode {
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
    /// « Épisode suivant » apparaît sur la fin de l'épisode (générique).
    private static let nextEpisodeWindow: TimeInterval = 90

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
                if ready { self?.applyVideoFormat() }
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
        let nearEnd = total - current <= Self.nextEpisodeWindow
        if nearEnd != isNearEnd { isNearEnd = nearEnd }
        if Date().timeIntervalSince(lastSave) >= Self.saveInterval { save() }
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

private extension MediaPlayerTrack {
    /// « Français », « English (5.1) »… ; à défaut le nom brut de la piste.
    var displayName: String {
        if let code = languageCode, let language = Locale.current.localizedString(forLanguageCode: code) {
            let name = name.trimmingCharacters(in: .whitespaces)
            return name.isEmpty || name.lowercased() == code.lowercased() ? language.capitalized : "\(language.capitalized) · \(name)"
        }
        return name.isEmpty ? "Piste \(trackID)" : name
    }
}
