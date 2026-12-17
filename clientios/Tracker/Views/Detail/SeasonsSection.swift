//
//  SeasonsSection.swift
//  Tracker
//
//  Saisons d'une série : une seule saison à l'écran, choisie dans un menu —
//  le patron de l'app TV. Un titre, un sélecteur, une jauge, puis la
//  liste d'épisodes.
//

import SwiftUI

struct SeasonsSection: View {
    let viewModel: MediaDetailViewModel
    @Binding var watchHistoryTarget: WatchHistoryTarget?

    /// Épisode dont le synopsis est déplié (un seul à la fois).
    @State private var expandedEpisodeId: Int?
    @AppStorage(AppStorageKeys.torrentsEnabled) private var torrentsEnabled = true

    private var currentSeason: TMDBSeasonSummary? {
        guard let number = viewModel.expandedSeason else { return nil }
        return viewModel.seasons.first { $0.seasonNumber == number }
    }

    var body: some View {
        let season = currentSeason

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Saisons")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 12)

                SeasonPicker(seasons: viewModel.seasons,
                             currentName: season?.name ?? "Saison",
                             selection: seasonSelection)
            }

            if let season {
                let count = season.episodeCount ?? 0
                if count > 0 {
                    SeasonProgress(
                        seenCount: viewModel.seenCount(inSeason: season.seasonNumber),
                        episodeCount: count
                    ) {
                        await viewModel.toggleSeasonSeen(season.seasonNumber, episodeCount: count)
                    }
                }
                episodes(for: season.seasonNumber)
            }
        }
        .padding(.horizontal)
        .animation(.snappy(duration: 0.3), value: viewModel.expandedSeason)
        .animation(.snappy(duration: 0.25), value: expandedEpisodeId)
    }

    /// Saison affichée, reliée au menu (la sélection charge les épisodes).
    private var seasonSelection: Binding<Int?> {
        Binding(get: { viewModel.expandedSeason },
                set: { value in
                    guard let value else { return }
                    Task { await viewModel.selectSeason(value) }
                })
    }

    @ViewBuilder
    private func episodes(for season: Int) -> some View {
        if viewModel.loadingSeasons.contains(season) {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        } else if let episodes = viewModel.seasonEpisodes[season], !episodes.isEmpty {
            CardGroup {
                ForEach(episodes) { episode in
                    let number = episode.episodeNumber
                    EpisodeRow(
                        viewModel: viewModel,
                        season: season,
                        episode: episode,
                        isSeen: viewModel.isEpisodeSeen(season: season, episode: number),
                        watchCount: viewModel.episodeWatchCount(season: season, episode: number),
                        isExpanded: expandedEpisodeId == episode.id,
                        canStream: torrentsEnabled,
                        playbackFraction: viewModel.episodeProgress(season: season, episode: number)
                            .flatMap { $0.isResumable ? $0.fraction : nil } ?? 0,
                        expandedEpisodeId: $expandedEpisodeId,
                        watchHistoryTarget: $watchHistoryTarget)
                    // Filet calé sous le texte, comme les séparateurs de liste.
                    .overlay(alignment: .bottom) {
                        if episode.id != episodes.last?.id {
                            RowDivider(leadingInset: 140)
                        }
                    }
                }
            }
        } else {
            Text("Aucun épisode annoncé pour cette saison.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .cardBackground()
        }
    }
}

/// Bouton-menu qui ouvre le choix des saisons.
private struct SeasonPicker: View {
    let seasons: [TMDBSeasonSummary]
    let currentName: String
    @Binding var selection: Int?

    var body: some View {
        Menu {
            Picker("Saison", selection: $selection) {
                ForEach(seasons) { season in
                    Text(season.name).tag(Optional(season.seasonNumber))
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(currentName)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(.secondary)
        .accessibilityLabel("Choisir une saison")
        .accessibilityValue(currentName)
    }
}

/// Jauge de la saison affichée, avec le bouton « tout marquer vu ».
private struct SeasonProgress: View {
    let seenCount: Int
    let episodeCount: Int
    let onToggleAll: () async -> Void

    private var fullySeen: Bool { seenCount >= episodeCount }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                ProgressStripe(progress: Double(seenCount) / Double(episodeCount), height: 6,
                               tint: .appGreen, track: Color(.tertiarySystemFill))
                    .animation(.snappy, value: seenCount)

                Text(fullySeen ? "Saison vue" : "\(seenCount) sur \(episodeCount) épisodes vus")
                    .font(.caption)
                    .foregroundStyle(fullySeen ? AnyShapeStyle(Color.appGreen) : AnyShapeStyle(.secondary))
                    .contentTransition(.numericText(value: Double(seenCount)))
            }
            .accessibilityElement(children: .combine)

            Button {
                Task { await onToggleAll() }
            } label: {
                Image(systemName: fullySeen ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.body.weight(.medium))
                    .foregroundStyle(fullySeen ? Color.appGreen : Color.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .tint(.secondary)
            .accessibilityLabel(fullySeen ? "Marquer la saison non vue" : "Marquer toute la saison vue")
        }
    }
}
