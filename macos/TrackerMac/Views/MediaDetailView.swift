//
//  MediaDetailView.swift
//  TrackerMac
//
//  Fiche film / série : image de fond, actions (regarder, vu, aimé, à voir), synopsis,
//  saisons et épisodes. La logique est celle de l'app iOS (MediaDetailViewModel).
//

import SwiftUI

struct MediaDetailView: View {
    @State private var viewModel: MediaDetailViewModel

    init(route: MediaRoute) {
        _viewModel = State(initialValue: MediaDetailViewModel(tmdbId: route.tmdbId, type: route.type))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 28) {
                    actions
                    if let overview = viewModel.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.body)
                            .frame(maxWidth: 760, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    if viewModel.type == .tv, !viewModel.seasons.isEmpty {
                        SeasonsSection(viewModel: viewModel)
                    }
                    if !viewModel.similar.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Titres similaires").font(.title2.bold())
                            PosterGrid(results: viewModel.similar, isSeen: viewModel.isSimilarSeen)
                        }
                    }
                }
                .padding(24)
            }
        }
        .overlay {
            if viewModel.isLoading && viewModel.movie == nil && viewModel.show == nil { ProgressView() }
        }
        .navigationTitle(viewModel.title)
        .task { await viewModel.load() }
        .onAppear { viewModel.attachToPlayer() }
        .onDisappear { viewModel.detachFromPlayer() }
        // Position enregistrée par le lecteur : barres de progression et état « vu » à jour.
        .onChange(of: viewModel.launcher.saveRevision) {
            Task { await viewModel.applyLatestPlaybackSave() }
        }
        .alert("Erreur", isPresented: Binding(get: { viewModel.errorMessage != nil },
                                              set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    // ── En-tête ───────────────────────────────────────────────────────────

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: TMDBService.backdropURL(viewModel.backdropPath, size: "w1280")) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.quaternary)
            }
            .frame(height: 360)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            }

            HStack(alignment: .bottom, spacing: 20) {
                PosterImage(path: viewModel.posterPath)
                    .frame(width: 150)
                    .shadow(radius: 10)
                VStack(alignment: .leading, spacing: 6) {
                    Text(viewModel.title).font(.largeTitle.bold())
                    Text(subtitle).font(.callout).foregroundStyle(.white.opacity(0.8))
                }
                .foregroundStyle(.white)
            }
            .padding(24)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let date = viewModel.releaseDateDisplay { parts.append(date) }
        if let status = viewModel.showStatusLabel { parts.append(status) }
        if let rating = viewModel.rating, rating > 0 { parts.append(String(format: "★ %.1f", rating)) }
        let genres = viewModel.genres.prefix(3).map(\.name)
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    // ── Actions ───────────────────────────────────────────────────────────

    private var actions: some View {
        HStack(spacing: 12) {
            if let target = viewModel.watchTarget {
                let progress = viewModel.watchProgress
                Button {
                    if let progress, progress.isResumable {
                        viewModel.launcher.resume(target, progress: progress)
                    } else {
                        viewModel.launcher.autoPlay(target)
                    }
                } label: {
                    Label(playLabel(target: target, progress: progress), systemImage: "play.fill")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
            }

            toggle(viewModel.seen ? "Vu" : "Marquer vu",
                   systemImage: viewModel.seen ? "checkmark.circle.fill" : "checkmark.circle",
                   active: viewModel.seen, pending: viewModel.seenPending) {
                await viewModel.toggleSeen()
            }
            toggle("À voir", systemImage: viewModel.inWatchlist ? "bookmark.fill" : "bookmark",
                   active: viewModel.inWatchlist, pending: viewModel.watchlistPending) {
                await viewModel.toggleWatchlist()
            }
            toggle("Aimé", systemImage: viewModel.liked ? "heart.fill" : "heart",
                   active: viewModel.liked, pending: viewModel.likedPending) {
                await viewModel.toggleLiked()
            }
        }
    }

    private func playLabel(target: StreamTarget, progress: PlaybackProgress?) -> String {
        let verb = (progress?.isResumable ?? false) ? "Reprendre" : "Regarder"
        if let code = target.episodeCode { return "\(verb) \(code)" }
        return verb
    }

    private func toggle(_ title: String, systemImage: String, active: Bool, pending: Bool,
                        action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: systemImage)
        }
        .controlSize(.large)
        .tint(active ? .accentColor : nil)
        .disabled(pending || !viewModel.hasLoadedState)
    }
}

// ── Saisons ───────────────────────────────────────────────────────────────

private struct SeasonsSection: View {
    let viewModel: MediaDetailViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Épisodes").font(.title2.bold())
                Spacer()
                Picker("Saison", selection: Binding(
                    get: { viewModel.expandedSeason ?? viewModel.seasons.first?.seasonNumber ?? 1 },
                    set: { number in Task { await viewModel.selectSeason(number) } })) {
                    ForEach(viewModel.seasons, id: \.seasonNumber) { season in
                        Text(season.name).tag(season.seasonNumber)
                    }
                }
                .fixedSize()
            }

            if let number = viewModel.expandedSeason, let episodes = viewModel.seasonEpisodes[number] {
                LazyVStack(spacing: 8) {
                    ForEach(episodes, id: \.id) { episode in
                        EpisodeRow(viewModel: viewModel, episode: episode)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .task {
            if viewModel.expandedSeason == nil, let first = viewModel.seasons.first {
                await viewModel.selectSeason(first.seasonNumber)
            }
        }
    }
}

private struct EpisodeRow: View {
    let viewModel: MediaDetailViewModel
    let episode: TMDBEpisode

    @State private var hovering = false

    var body: some View {
        let seen = viewModel.isEpisodeSeen(season: episode.seasonNumber, episode: episode.episodeNumber)
        let progress = viewModel.episodeProgress(season: episode.seasonNumber, episode: episode.episodeNumber)

        HStack(spacing: 14) {
            AsyncImage(url: TMDBService.stillURL(episode.stillPath)) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.quaternary)
            }
            .frame(width: 160, height: 90)
            .clipShape(.rect(cornerRadius: 6))
            .overlay {
                Button {
                    viewModel.playEpisode(episode)
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 34))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.5))
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0.7)
            }
            .overlay(alignment: .bottom) {
                if let progress, progress.isResumable {
                    ProgressView(value: progress.fraction).tint(.white).padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("\(episode.episodeNumber). \(episode.name)").font(.headline).lineLimit(1)
                if let overview = episode.overview, !overview.isEmpty {
                    Text(overview).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                if let runtime = episode.runtime, runtime > 0 {
                    Text("\(runtime) min").font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Button {
                Task { await viewModel.toggleEpisodeSeen(season: episode.seasonNumber, episode: episode.episodeNumber) }
            } label: {
                Image(systemName: seen ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(seen ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(seen ? "Marquer non vu" : "Marquer vu")
        }
        .padding(8)
        .background(.quaternary.opacity(hovering ? 0.6 : 0.3), in: .rect(cornerRadius: 10))
        .onHover { hovering = $0 }
    }
}
