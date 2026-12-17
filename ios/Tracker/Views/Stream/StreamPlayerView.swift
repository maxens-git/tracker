//
//  StreamPlayerView.swift
//  Tracker
//
//  Lecture en streaming : `PlaybackLauncher` (TrackerKit) lance une lecture (en un clic, d'une
//  source précise ou en reprise) et l'écran plein écran affiche le chargement,
//  la vidéo (KSPlayer : AVPlayer d'abord, FFmpeg en secours pour MKV, HEVC, DTS…)
//  puis « Épisode suivant » en fin d'épisode. La position est envoyée au backend
//  toutes les 10 s et à la fermeture, pour reprendre depuis le web ou l'app.
//

import AVFoundation
import KSPlayer
import SwiftUI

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
