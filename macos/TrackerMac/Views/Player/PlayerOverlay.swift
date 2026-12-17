//
//  PlayerOverlay.swift
//  TrackerMac
//
//  Lecteur, affiché par-dessus la fenêtre principale : vidéo KSPlayer (lien direct AllDebrid, aucun transcodage) et
//  contrôles en Liquid Glass qui apparaissent au mouvement de la souris.
//
//  Clavier : espace (lecture / pause), ← / → (±10 s), ⇧← / ⇧→ (±60 s), ↑ / ↓ (volume),
//  M (son), I (informations), N (épisode suivant), F (plein écran),
//  Échap (quitte le plein écran, puis ferme le lecteur).
//

import AppKit
import KSPlayer
import SwiftUI

struct PlayerOverlay: View {
    let launcher: PlaybackLauncher

    var body: some View {
        ZStack {
            Color.black
            switch launcher.state {
            case .idle:
                EmptyView()
            case let .loading(target, message):
                StatusView(target: target, systemImage: nil, message: message,
                           buttonTitle: "Annuler") { launcher.close() }
            case let .failed(target, message):
                StatusView(target: target, systemImage: "exclamationmark.triangle", message: message,
                           buttonTitle: "Fermer") { launcher.close() }
            case let .playing(session):
                PlayerView(session: session, next: launcher.nextEpisode(after: session.target),
                           playNext: { launcher.autoPlay($0) },
                           close: { launcher.close() })
                    .id(session.id)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Chargement / échec

private struct StatusView: View {
    let target: StreamTarget
    let systemImage: String?
    let message: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        ZStack {
            // Affiche floutée en fond pendant l'attente.
            RemoteImage(url: TMDBService.posterURL(target.posterPath, size: "w780"))
                .blur(radius: 60)
                .opacity(0.45)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                PosterImage(path: target.posterPath, size: "w342", cornerRadius: 12)
                    .frame(width: 150)
                    .shadow(radius: 20)
                VStack(spacing: 6) {
                    Text(target.title).font(.title.bold())
                    if let code = target.episodeCode {
                        Text([code, target.episodeName].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 10) {
                    if let systemImage {
                        Image(systemName: systemImage).foregroundStyle(.yellow)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(message).foregroundStyle(.secondary)
                }
                .frame(maxWidth: 460)
                Button(buttonTitle, action: action)
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
            }
            .multilineTextAlignment(.center)
            .padding(40)
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Lecteur

private struct PlayerView: View {
    let session: PlaybackSession
    let next: StreamTarget?
    let playNext: (StreamTarget) -> Void
    let close: () -> Void

    @State private var controlsVisible = true
    @State private var pointerOverControls = false
    /// Minuteur de masquage, hors état SwiftUI : le relancer à chaque mouvement de souris
    /// ne doit pas redessiner le lecteur (les menus ouverts en devenaient capricieux).
    @State private var hider = Hider()

    @MainActor private final class Hider {
        var task: Task<Void, Never>?
    }
    @State private var flash: Flash?
    @AppStorage("player.streamInfo") private var showInfo = false
    @FocusState private var focused: Bool

    /// Retour visuel bref au centre (pause, ±10 s, volume).
    private struct Flash: Equatable {
        let id = UUID()
        let symbol: String
        var text: String?
    }

    var body: some View {
        ZStack {
            // Clic : lecture / pause ; double clic : plein écran. Uniquement sur la vidéo,
            // pour que les boutons et menus réagissent immédiatement.
            video
                .contentShape(.rect)
                .onTapGesture(count: 2) { toggleFullScreen() }
                .onTapGesture { togglePlay() }

            if session.isBuffering {
                ProgressView().controlSize(.large).tint(.white)
            }

            if let flash {
                FlashBadge(symbol: flash.symbol, text: flash.text)
                    .id(flash.id)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            controls
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
        }
        .animation(.easeInOut(duration: 0.25), value: controlsVisible)
        .animation(.spring(duration: 0.3), value: flash)
        .onContinuousHover { phase in
            if case .active = phase { showControls() }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.space, .leftArrow, .rightArrow, .upArrow, .downArrow, .escape,
                           "m", "i", "n", "f"], action: handleKey)
        .onAppear { focused = true; showControls() }
        .onChange(of: session.isPlaying) { showControls() }
        // Pas de curseur par-dessus le film quand les contrôles sont masqués.
        .onChange(of: controlsVisible) { _, visible in
            if visible { NSCursor.unhide() } else { NSCursor.hide() }
        }
        .onDisappear { NSCursor.unhide(); hider.task?.cancel() }
    }

    private var video: some View {
        GeometryReader { geometry in
            let size = session.videoFormat.frame(in: geometry.size)
            KSVideoPlayer(coordinator: session.coordinator, url: session.url, options: session.options)
                .frame(width: size.width, height: size.height)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                .clipped()
        }
        .animation(.smooth(duration: 0.25), value: session.videoFormat)
    }

    // ── Contrôles ─────────────────────────────────────────────────────────

    private var controls: some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 140)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 200)
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 20)
                    .padding(.top, 34)
                HStack(alignment: .top) {
                    Spacer()
                    if showInfo {
                        StreamInfoPanel(session: session, maxHeight: 520) {
                            withAnimation(.smooth) { showInfo = false }
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                Spacer()
                if session.isNearEnd, let next {
                    HStack {
                        Spacer()
                        NextEpisodeCard(target: next) { playNext(next) }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                ControlBar(session: session, next: next, playNext: playNext,
                           onInteract: showControls, toggleFullScreen: toggleFullScreen)
                    .frame(maxWidth: 1000)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .onHover { hovering in
                        if pointerOverControls != hovering { pointerOverControls = hovering }
                        showControls()
                    }
            }
        }
        .foregroundStyle(.white)
        .animation(.smooth, value: showInfo)
        .animation(.smooth, value: session.isNearEnd)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: close) {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 30, height: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .help("Fermer le lecteur (Échap)")

            VStack(alignment: .leading, spacing: 2) {
                Text(session.target.title).font(.headline).lineLimit(1)
                if let code = session.target.episodeCode {
                    Text([code, session.target.episodeName].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
            .shadow(radius: 6)

            Spacer()

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.smooth) { showInfo.toggle() }
                    } label: {
                        Image(systemName: showInfo ? "info.circle.fill" : "info.circle").frame(width: 30, height: 30)
                    }
                    .help("Informations de lecture (I)")
                    TracksMenu(session: session)
                    Button(action: toggleFullScreen) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 30, height: 30)
                    }
                    .help("Plein écran (F)")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
            }
        }
    }

    // ── Actions ───────────────────────────────────────────────────────────

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let large = press.modifiers.contains(.shift)
        switch press.key {
        case .space: togglePlay()
        case .leftArrow: skip(large ? -60 : -10)
        case .rightArrow: skip(large ? 60 : 10)
        case .upArrow: changeVolume(by: 0.1)
        case .downArrow: changeVolume(by: -0.1)
        case "m":
            session.setMuted(!session.isMuted)
            show(Flash(symbol: session.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"))
        case "i": withAnimation(.smooth) { showInfo.toggle() }; showControls()
        case "n":
            guard let next else { return .ignored }
            playNext(next)
        case "f": toggleFullScreen()
        case .escape:
            if let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            } else {
                close()
            }
        default: return .ignored
        }
        return .handled
    }

    private func togglePlay() {
        session.togglePlay()
        show(Flash(symbol: session.isPlaying ? "pause.fill" : "play.fill"))
        showControls()
    }

    private func skip(_ seconds: TimeInterval) {
        session.seek(to: min(max(0, session.position + seconds), max(session.duration, 0)))
        show(Flash(symbol: seconds < 0 ? "gobackward" : "goforward", text: "\(Int(abs(seconds))) s"))
        showControls()
    }

    private func changeVolume(by delta: Float) {
        session.setVolume(session.volume + delta)
        show(Flash(symbol: session.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                   text: "\(Int((session.volume * 100).rounded())) %"))
    }

    private func show(_ value: Flash) {
        flash = value
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            if flash == value { flash = nil }
        }
    }

    private func toggleFullScreen() {
        NSApp.keyWindow?.toggleFullScreen(nil)
    }

    /// Affiche les contrôles, puis les masque après 3 s sans mouvement pendant la lecture
    /// (jamais en pause ni sous le pointeur).
    private func showControls() {
        if !controlsVisible { controlsVisible = true }
        hider.task?.cancel()
        hider.task = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, session.isPlaying, !pointerOverControls else { return }
            controlsVisible = false
        }
    }
}

// MARK: - Barre de contrôle

private struct ControlBar: View {
    let session: PlaybackSession
    let next: StreamTarget?
    let playNext: (StreamTarget) -> Void
    let onInteract: () -> Void
    let toggleFullScreen: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Timeline(session: session, onInteract: onInteract)

            HStack(spacing: 18) {
                HStack(spacing: 14) {
                    button("gobackward.10", help: "Reculer de 10 s (←)") {
                        session.seek(to: max(0, session.position - 10))
                    }
                    Button {
                        session.togglePlay()
                    } label: {
                        Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 34)
                    }
                    .help("Lecture / pause (espace)")
                    button("goforward.10", help: "Avancer de 10 s (→)") {
                        session.seek(to: min(session.duration, session.position + 10))
                    }
                    if let next {
                        button("forward.end.fill", help: "Épisode suivant · \(next.episodeCode ?? "") (N)") {
                            playNext(next)
                        }
                    }
                }

                Text("\(Timecode.string(session.position)) / \(Timecode.string(session.duration))")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8))

                Spacer()

                VolumeControl(session: session)

                Menu {
                    Picker("Vitesse", selection: Binding(get: { session.rate }, set: { session.setRate($0) })) {
                        ForEach([0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { rate in
                            Text(rate == 1 ? "Normale" : "×\(rate.formatted())").tag(rate)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(session.rate == 1 ? "1×" : "\(session.rate.formatted())×")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Vitesse de lecture")
            }
            .buttonStyle(.plain)
            .font(.title3)
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .glassEffect(.regular.tint(.black.opacity(0.35)), in: .rect(cornerRadius: 24, style: .continuous))
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: { action(); onInteract() }) {
            Image(systemName: symbol)
        }
        .help(help)
    }
}

/// Barre de progression : s'épaissit au survol, affiche l'instant visé, se déplace au clic
/// ou au glisser. Le chapitre « fin d'épisode » est signalé par un repère discret.
private struct Timeline: View {
    let session: PlaybackSession
    let onInteract: () -> Void

    @State private var hoverX: CGFloat?
    @State private var dragPosition: TimeInterval?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let duration = max(session.duration, 1)
            let shown = dragPosition ?? session.position
            let progress = CGFloat(min(max(shown / duration, 0), 1))
            let active = hoverX != nil || dragPosition != nil
            let height: CGFloat = active ? 8 : 5

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                if let hoverX {
                    Capsule().fill(.white.opacity(0.18))
                        .frame(width: max(0, min(hoverX, width)))
                }
                Capsule().fill(.white)
                    .frame(width: max(height, width * progress))
                Circle().fill(.white)
                    .frame(width: active ? 16 : 0, height: active ? 16 : 0)
                    .shadow(radius: 3)
                    .offset(x: width * progress - (active ? 8 : 0))
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let x = hoverX ?? dragPosition.map({ CGFloat($0 / duration) * width }) {
                    Text(Timecode.string(Double(min(max(x / width, 0), 1)) * duration))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .glassEffect(.regular, in: .capsule)
                        .fixedSize()
                        .position(x: min(max(x, 30), width - 30), y: -16)
                }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverX = point.x; onInteract()
                case .ended: hoverX = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragPosition = Double(min(max(value.location.x / width, 0), 1)) * duration
                        hoverX = value.location.x
                        onInteract()
                    }
                    .onEnded { value in
                        session.seek(to: Double(min(max(value.location.x / width, 0), 1)) * duration)
                        dragPosition = nil
                    }
            )
            .animation(.snappy(duration: 0.15), value: active)
        }
        .frame(height: 18)
        .pointerStyle(.link)
    }
}

private struct VolumeControl: View {
    let session: PlaybackSession

    private var symbol: String {
        if session.isMuted || session.volume == 0 { return "speaker.slash.fill" }
        return session.volume < 0.34 ? "speaker.wave.1.fill" : session.volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                session.setMuted(!session.isMuted)
            } label: {
                Image(systemName: symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 26)
            }
            .help("Couper le son (M)")
            Slider(value: Binding(get: { Double(session.isMuted ? 0 : session.volume) },
                                  set: { session.setVolume(Float($0)) }),
                   in: 0...1)
                .controlSize(.mini)
                .tint(.white)
                .frame(width: 90)
        }
    }
}

/// Pistes audio, sous-titres et format d'image.
private struct TracksMenu: View {
    let session: PlaybackSession

    var body: some View {
        Menu {
            Section("Audio") {
                ForEach(session.audioTracks, id: \.trackID) { track in
                    Toggle(track.displayName, isOn: Binding(
                        get: { session.selectedAudioID == track.trackID },
                        set: { if $0 { session.select(track) } }))
                }
            }
            Section("Sous-titres") {
                Toggle("Désactivés", isOn: Binding(
                    get: { session.selectedSubtitleID == nil },
                    set: { if $0 { session.selectSubtitle(nil) } }))
                ForEach(session.subtitleChoices, id: \.id) { choice in
                    Toggle(choice.name, isOn: Binding(
                        get: { session.selectedSubtitleID == choice.id },
                        set: { if $0 { session.selectSubtitle(choice.id) } }))
                }
            }
            Section("Image") {
                ForEach(VideoFormat.allCases) { format in
                    Toggle(format.label, isOn: Binding(
                        get: { session.videoFormat == format },
                        set: { if $0 { session.setVideoFormat(format) } }))
                }
            }
        } label: {
            Image(systemName: "captions.bubble").frame(width: 30, height: 30)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Audio, sous-titres et image")
    }
}

// MARK: - Éléments ponctuels

private struct FlashBadge: View {
    let symbol: String
    let text: String?

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 34, weight: .semibold))
            if let text { Text(text).font(.callout.weight(.semibold)).monospacedDigit() }
        }
        .foregroundStyle(.white)
        .frame(width: 104, height: 104)
        .glassEffect(.regular.tint(.black.opacity(0.3)), in: .circle)
    }
}

private struct NextEpisodeCard: View {
    let target: StreamTarget
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ÉPISODE SUIVANT")
                        .font(.caption2.weight(.bold))
                        .tracking(1)
                        .foregroundStyle(.white.opacity(0.7))
                    Text([target.episodeCode, target.episodeName].compactMap { $0 }.joined(separator: " · "))
                        .font(.headline)
                        .lineLimit(1)
                }
                Image(systemName: "play.fill")
                    .font(.title3)
                    .frame(width: 40, height: 40)
                    .background(.white, in: .circle)
                    .foregroundStyle(.black)
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .glassEffect(.regular.tint(.black.opacity(0.35)), in: .capsule)
        }
        .buttonStyle(.plain)
        .help("Lire l'épisode suivant (N)")
    }
}
