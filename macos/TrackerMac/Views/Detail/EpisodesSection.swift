//
//  EpisodesSection.swift
//  TrackerMac
//
//  Saisons et épisodes d'une série : sélection de la saison, progression, lecture,
//  vu / non vu, historique et sources par épisode.
//

import SwiftUI

struct EpisodesSection: View {
    let viewModel: MediaDetailViewModel
    @Binding var historyTarget: WatchHistoryTarget?
    @Binding var sourcesTarget: StreamTarget?

    private var currentSeason: TMDBSeasonSummary? {
        viewModel.seasons.first { $0.seasonNumber == viewModel.expandedSeason } ?? viewModel.seasons.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader("Épisodes", subtitle: seasonSubtitle) {
                HStack(spacing: 10) {
                    if let season = currentSeason, let count = season.episodeCount, count > 0 {
                        let full = viewModel.isSeasonFullySeen(season.seasonNumber, episodeCount: count)
                        Button(full ? "Marquer la saison non vue" : "Marquer la saison vue",
                               systemImage: full ? "checkmark.circle.badge.xmark" : "checkmark.circle") {
                            Task { await viewModel.toggleSeasonSeen(season.seasonNumber, episodeCount: count) }
                        }
                    }
                    Picker("Saison", selection: Binding(
                        get: { viewModel.expandedSeason ?? viewModel.seasons.first?.seasonNumber ?? 1 },
                        set: { number in Task { await viewModel.selectSeason(number) } })) {
                        ForEach(viewModel.seasons, id: \.seasonNumber) { season in
                            Text(season.name).tag(season.seasonNumber)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if let season = viewModel.expandedSeason, let episodes = viewModel.seasonEpisodes[season] {
                LazyVStack(spacing: 10) {
                    ForEach(episodes, id: \.id) { episode in
                        EpisodeRow(viewModel: viewModel, episode: episode,
                                   historyTarget: $historyTarget, sourcesTarget: $sourcesTarget)
                    }
                }
                .animation(.smooth, value: season)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task {
            if viewModel.expandedSeason == nil, let first = viewModel.seasons.first {
                await viewModel.selectSeason(first.seasonNumber)
            }
        }
    }

    private var seasonSubtitle: String? {
        guard let season = currentSeason, let count = season.episodeCount, count > 0 else { return nil }
        return "\(viewModel.seenCount(inSeason: season.seasonNumber)) sur \(count) vus"
    }
}

private struct EpisodeRow: View {
    let viewModel: MediaDetailViewModel
    let episode: TMDBEpisode
    @Binding var historyTarget: WatchHistoryTarget?
    @Binding var sourcesTarget: StreamTarget?

    @State private var hovering = false

    private var season: Int { episode.seasonNumber }
    private var seen: Bool { viewModel.isEpisodeSeen(season: season, episode: episode.episodeNumber) }
    private var progress: PlaybackProgress? {
        viewModel.episodeProgress(season: season, episode: episode.episodeNumber)
    }
    private var watchCount: Int { viewModel.episodeWatchCount(season: season, episode: episode.episodeNumber) }

    var body: some View {
        HStack(spacing: 16) {
            RemoteImage(url: TMDBService.stillURL(episode.stillPath, size: "w300"), systemImage: "tv")
                .frame(width: 200, height: 112)
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .overlay {
                    Button {
                        viewModel.playEpisode(episode)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .padding(13)
                            .background(.ultraThinMaterial, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .opacity(hovering ? 1 : 0)
                    .scaleEffect(hovering ? 1 : 0.85)
                    .help(progress?.isResumable == true ? "Reprendre" : "Lire")
                }
                .overlay(alignment: .bottom) {
                    if let progress, progress.isResumable {
                        ProgressView(value: progress.fraction)
                            .tint(.white)
                            .padding(.horizontal, 8).padding(.bottom, 6)
                    }
                }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("\(episode.episodeNumber)").font(.headline).foregroundStyle(.secondary).monospacedDigit()
                    Text(episode.name).font(.headline).lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let date = episode.airDate, !date.isEmpty { Text(DateOnlyFormatter.display(date)) }
                    if let runtime = Formats.runtime(episode.runtime) { Text(runtime) }
                    if watchCount > 1 { Text("Vu ×\(watchCount)").foregroundStyle(.green) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)

            Button {
                Task { await viewModel.toggleEpisodeSeen(season: season, episode: episode.episodeNumber) }
            } label: {
                Image(systemName: seen ? "checkmark.circle.fill" : "circle")
                    .font(.title)
                    .foregroundStyle(seen ? Color.green : Color.secondary.opacity(0.6))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .help(seen ? "Marquer non vu" : "Marquer vu")
        }
        .padding(10)
        .background(hovering ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear),
                    in: .rect(cornerRadius: 12, style: .continuous))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.15), value: hovering)
        .contextMenu {
            Button("Lire", systemImage: "play.fill") { viewModel.playEpisode(episode) }
            Button("Autres sources…", systemImage: "list.bullet.rectangle") {
                sourcesTarget = viewModel.streamTarget(season: season, episode: episode.episodeNumber)
            }
            Divider()
            Button(seen ? "Revu aujourd'hui" : "Vu aujourd'hui", systemImage: "plus.circle") {
                Task { await viewModel.addEpisodeWatchNow(season: season, episode: episode.episodeNumber) }
            }
            Button("Historique des visionnages…", systemImage: "clock.arrow.circlepath") {
                historyTarget = viewModel.episodeWatchTarget(season: season, episode: episode.episodeNumber)
            }
        }
    }
}
