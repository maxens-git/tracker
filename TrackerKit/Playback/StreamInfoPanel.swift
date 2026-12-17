//
//  StreamInfoPanel.swift
//  Tracker
//
//  Panneau « Informations de lecture » du lecteur (iOS et macOS) : fichier, pistes,
//  débits, tampon, images perdues et un diagnostic de fluidité.
//

import SwiftUI

/// Informations sur le flux lu : qualité du fichier et état de la lecture, rafraîchies chaque seconde.
/// L'app lit le fichier directement avec KSPlayer (pas de conversion côté serveur) : tout est mesuré ici.
struct StreamInfoPanel: View {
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
