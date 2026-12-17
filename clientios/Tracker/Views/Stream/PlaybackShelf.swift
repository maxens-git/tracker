//
//  PlaybackShelf.swift
//  Tracker
//
//  « Continuer la lecture » : films et épisodes commencés en streaming (web ou
//  iOS), les plus récents d'abord. Un toucher reprend la lecture au bon moment.
//

import SwiftUI

/// Lectures en cours, chargées par l'accueil (la rangée n'existe que si la liste n'est pas vide).
@Observable
final class PlaybackShelfModel {
    private(set) var items: [PlaybackProgress] = []

    func load() async {
        guard let list = try? await APIService.shared.playbackInProgress() else { return }
        items = list
    }

    func remove(_ item: PlaybackProgress) async {
        let previous = items
        items.removeAll { $0.id == item.id }
        do {
            try await APIService.shared.deletePlaybackProgress(id: item.id)
        } catch {
            items = previous
            Haptics.error()
        }
    }
}

struct PlaybackShelf: View {
    let model: PlaybackShelfModel
    private let launcher = PlaybackLauncher.shared

    var body: some View {
        Shelf("Continuer la lecture") {
            ForEach(model.items) { item in
                Button {
                    launcher.resume(StreamTarget(progress: item), progress: item)
                } label: {
                    PlaybackCard(item: item)
                }
                .buttonStyle(.pressableCard)
                .contextMenu {
                    Button("Retirer de « Continuer la lecture »", systemImage: "xmark.circle", role: .destructive) {
                        Task { await model.remove(item) }
                    }
                }
            }
        }
    }
}

private struct PlaybackCard: View {
    let item: PlaybackProgress

    private var code: String? {
        guard let episode = item.episodeNumber else { return nil }
        return String(format: "S%02dE%02d", item.seasonNumber ?? 0, episode)
    }

    private var remaining: String {
        let minutes = max(1, Int((item.durationSeconds - item.positionSeconds) / 60))
        return minutes >= 60 ? String(format: "Reste %d h %02d", minutes / 60, minutes % 60) : "Reste \(minutes) min"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.appPlaceholder
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay {
                    RemoteImage(url: TMDBService.posterURL(item.posterPath)) {
                        Image(systemName: "film").foregroundStyle(.tertiary)
                    }
                }
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .padding(14)
                        .background(.black.opacity(0.45), in: .circle)
                }
                .overlay(alignment: .topLeading) {
                    if let code {
                        Text(code)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.7), in: .rect(cornerRadius: 4))
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottom) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.45))
                            Rectangle().fill(Color.accentColor).frame(width: proxy.size.width * item.fraction)
                        }
                    }
                    .frame(height: 4)
                }
                .clipShape(.rect(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(remaining)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 130)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Reprendre \(item.title ?? "") \(code ?? ""), \(remaining)")
    }
}
