//
//  EpisodeRow.swift
//  Tracker
//
//  Ligne d'épisode : photogramme, « ÉPISODE 3 » en surtitre, titre, date et
//  durée, puis le synopsis tronqué que le toucher déplie.
//

import SwiftUI

struct EpisodeRow: View {
    /// Référence au modèle, utilisée uniquement par les actions : une référence
    /// se compare par identité, la ligne n'est donc réévaluée que si ses
    /// valeurs affichées changent (pas de closures recréées à chaque passe).
    let viewModel: MediaDetailViewModel
    let season: Int
    let episode: TMDBEpisode
    let isSeen: Bool
    let watchCount: Int
    let isExpanded: Bool
    /// Bouton « Regarder » (streaming activé dans les réglages).
    let canStream: Bool
    /// Part déjà regardée d'une lecture en cours (0 si aucune).
    let playbackFraction: Double
    @Binding var expandedEpisodeId: Int?
    @Binding var watchHistoryTarget: WatchHistoryTarget?

    private var overview: String { episode.overview ?? "" }

    private func toggleExpanded() {
        guard !overview.isEmpty else { return }
        expandedEpisodeId = isExpanded ? nil : episode.id
    }

    private func showHistory() {
        watchHistoryTarget = viewModel.episodeWatchTarget(season: season, episode: episode.episodeNumber)
    }

    private var isUpcoming: Bool {
        guard let air = episode.airDate, let date = DateOnlyFormatter.date(from: air) else { return false }
        return date > .now
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 14) {
                EpisodeStill(stillPath: episode.stillPath, isSeen: isSeen, isUpcoming: isUpcoming,
                             playbackFraction: playbackFraction)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Épisode \(episode.episodeNumber)")
                            .textCase(.uppercase)
                            .kerning(0.5)
                            .foregroundStyle(.secondary)
                        if watchCount > 1 {
                            Text("×\(watchCount)")
                                .foregroundStyle(Color.appGreen)
                        }
                    }
                    .font(.caption2.weight(.semibold))

                    Text(episode.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSeen ? .secondary : .primary)
                        .lineLimit(2)

                    EpisodeMeta(airDate: episode.airDate, runtime: episode.runtime)
                }

                Spacer(minLength: 0)

                if canStream && !isUpcoming {
                    Button {
                        viewModel.playEpisode(episode)
                    } label: {
                        Image(systemName: "play.circle")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 36, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Regarder l'épisode")
                }

                if isSeen {
                    Button(action: showHistory) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Historique des visionnages")
                }

                Button {
                    Task { await viewModel.toggleEpisodeSeen(season: season, episode: episode.episodeNumber) }
                } label: {
                    Image(systemName: isSeen ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSeen ? Color.appGreen : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSeen ? "Marquer l'épisode non vu" : "Marquer l'épisode vu")
            }

            if !overview.isEmpty {
                Text(overview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(isExpanded ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .onTapGesture(perform: toggleExpanded)
        .accessibilityAction(named: isExpanded ? "Replier le résumé" : "Déplier le résumé", toggleExpanded)
        .contextMenu {
            Button(isSeen ? "Revu aujourd'hui" : "Vu aujourd'hui", systemImage: "plus.circle") {
                Task { await viewModel.addEpisodeWatchNow(season: season, episode: episode.episodeNumber) }
            }
            Button("Historique des visionnages", systemImage: "clock.arrow.circlepath", action: showHistory)
        }
    }
}

/// « 24 juin 2026 · 42 min ».
private struct EpisodeMeta: View {
    let airDate: String?
    let runtime: Int?

    private var text: String {
        var parts: [String] = []
        if let airDate, !airDate.isEmpty {
            parts.append(DateOnlyFormatter.display(airDate))
        }
        if let runtime, runtime > 0 {
            parts.append(Duration.seconds(runtime * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// Photogramme 16:9 de l'épisode, atténué une fois l'épisode vu. Les
/// épisodes non encore diffusés portent leur pastille ici plutôt que dans
/// la colonne de texte, trop étroite pour l'accueillir.
private struct EpisodeStill: View {
    let stillPath: String?
    let isSeen: Bool
    let isUpcoming: Bool
    let playbackFraction: Double

    var body: some View {
        Color.appPlaceholder
            .frame(width: 112, height: 63)
            .overlay {
                RemoteImage(url: TMDBService.stillURL(stillPath)) {
                    Image(systemName: "tv")
                        .foregroundStyle(.tertiary)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if isUpcoming {
                    Text("À venir")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: .capsule)
                        .environment(\.colorScheme, .dark)
                        .padding(5)
                }
            }
            // Barre « déjà regardé » d'une lecture en cours.
            .overlay(alignment: .bottom) {
                if playbackFraction > 0 {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.45))
                            Rectangle().fill(Color.accentColor)
                                .frame(width: proxy.size.width * playbackFraction)
                        }
                    }
                    .frame(height: 3)
                }
            }
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .opacity(isSeen ? 0.5 : 1)
            .accessibilityHidden(true)
    }
}
