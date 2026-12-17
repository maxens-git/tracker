//
//  PlayerWindow.swift
//  TrackerMac
//
//  Fenêtre du lecteur : la vidéo KSPlayer (lien direct AllDebrid, aucun transcodage) et
//  des contrôles qui apparaissent au survol. Clavier : espace (lecture / pause),
//  ← / → (±10 s), F (plein écran), Échap (quitter le plein écran ou fermer).
//

import AppKit
import KSPlayer
import SwiftUI

struct PlayerWindow: View {
    static let id = "player"

    let launcher: PlaybackLauncher

    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        ZStack {
            Color.black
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
                PlayerView(session: session, next: launcher.nextEpisode(after: session.target),
                           playNext: { launcher.autoPlay($0) })
                    .id(session.id)
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 640, minHeight: 360)
        // Lecture fermée (bouton, fin de lecture…) : la fenêtre se ferme avec.
        .onChange(of: launcher.isPresented) { _, presented in
            if !presented { dismissWindow(id: Self.id) }
        }
        // Fenêtre fermée (⌘W, bouton rouge) : la lecture s'arrête et la position est enregistrée.
        .onDisappear { launcher.close() }
    }
}

/// Chargement / échec.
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
                ProgressView().controlSize(.large)
            }
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(buttonTitle, action: action)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
        }
        .padding(32)
        .foregroundStyle(.white)
    }
}

// MARK: - Lecteur

private struct PlayerView: View {
    let session: PlaybackSession
    let next: StreamTarget?
    let playNext: (StreamTarget) -> Void

    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                let size = session.videoFormat.frame(in: geometry.size)
                KSVideoPlayer(coordinator: session.coordinator, url: session.url, options: session.options)
                    .frame(width: size.width, height: size.height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .clipped()
            }
            .animation(.smooth(duration: 0.25), value: session.videoFormat)

            if session.isBuffering {
                ProgressView().controlSize(.large).tint(.white)
            }

            controls
                .opacity(controlsVisible ? 1 : 0)
                .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        }
        .contentShape(.rect)
        .onContinuousHover { phase in
            if case .active = phase { showControls() }
        }
        .onTapGesture(count: 2) { toggleFullScreen() }
        .onTapGesture { session.togglePlay(); showControls() }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.space) { session.togglePlay(); showControls(); return .handled }
        .onKeyPress(.leftArrow) { skip(-10); return .handled }
        .onKeyPress(.rightArrow) { skip(10); return .handled }
        .onKeyPress("f") { toggleFullScreen(); return .handled }
        .onKeyPress(.escape) {
            guard let window = NSApp.keyWindow else { return .ignored }
            if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { window.performClose(nil) }
            return .handled
        }
        .onAppear { focused = true; showControls() }
        .onChange(of: session.isPlaying) { showControls() }
        // Pas de curseur par-dessus le film quand les contrôles sont masqués.
        .onChange(of: controlsVisible) { _, visible in
            if visible { NSCursor.unhide() } else { NSCursor.hide() }
        }
        .onDisappear { NSCursor.unhide(); hideTask?.cancel() }
    }

    // ── Contrôles ─────────────────────────────────────────────────────────

    private var controls: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.target.title).font(.headline)
                    if let code = session.target.episodeCode {
                        Text([code, session.target.episodeName].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                optionsMenu
            }
            .padding(.horizontal, 20)
            .padding(.top, 36)
            .padding(.bottom, 40)
            .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            if session.isNearEnd, let next {
                HStack {
                    Spacer()
                    Button {
                        playNext(next)
                    } label: {
                        Label("Épisode suivant · \(next.episodeCode ?? "")", systemImage: "forward.end.fill")
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }

            VStack(spacing: 8) {
                Slider(value: Binding(
                    get: { scrubbing ? scrubPosition : session.position },
                    set: { scrubPosition = $0 }),
                       in: 0...max(session.duration, 1)) { editing in
                    if editing {
                        scrubPosition = session.position
                    } else {
                        session.seek(to: scrubPosition)
                    }
                    scrubbing = editing
                    showControls()
                }
                .controlSize(.small)

                HStack(spacing: 18) {
                    Text(Self.time(scrubbing ? scrubPosition : session.position)).monospacedDigit()
                    Spacer()
                    Button { skip(-10) } label: { Image(systemName: "gobackward.10") }
                    Button { session.togglePlay() } label: {
                        Image(systemName: session.isPlaying ? "pause.fill" : "play.fill").font(.title)
                    }
                    Button { skip(10) } label: { Image(systemName: "goforward.10") }
                    Spacer()
                    Text("-" + Self.time(max(0, session.duration - session.position))).monospacedDigit()
                }
                .font(.title3)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 40)
            .padding(.bottom, 20)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        }
        .foregroundStyle(.white)
    }

    private var optionsMenu: some View {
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
            Image(systemName: "captions.bubble").font(.title3)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Audio, sous-titres et image")
    }

    // ── Actions ───────────────────────────────────────────────────────────

    private func skip(_ seconds: TimeInterval) {
        session.seek(to: min(max(0, session.position + seconds), session.duration))
        showControls()
    }

    private func toggleFullScreen() {
        NSApp.keyWindow?.toggleFullScreen(nil)
    }

    /// Affiche les contrôles, puis les masque après 3 s de lecture sans activité.
    private func showControls() {
        controlsVisible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, session.isPlaying, !scrubbing else { return }
            controlsVisible = false
        }
    }

    private static func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
