//
//  MediaDetailView.swift
//  TrackerMac
//
//  Fiche film / série : grande image de fond, affiche, notes externes, lecture
//  (reprise, autres sources), suivi (vu, historique, j'aime, à voir, listes), synopsis,
//  épisodes, casting, bandes-annonces, informations et titres similaires.
//

import SwiftUI

struct MediaDetailView: View {
    @State private var viewModel: MediaDetailViewModel
    @State private var historyTarget: WatchHistoryTarget?
    @State private var sourcesTarget: StreamTarget?

    init(route: MediaRoute) {
        _viewModel = State(initialValue: MediaDetailViewModel(tmdbId: route.tmdbId, type: route.type))
    }

    private var isLoaded: Bool { viewModel.movie != nil || viewModel.show != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DetailHeader(viewModel: viewModel, sourcesTarget: $sourcesTarget, historyTarget: $historyTarget)

                VStack(alignment: .leading, spacing: 40) {
                    if let overview = viewModel.overview, !overview.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader("Synopsis")
                            Text(overview)
                                .font(.title3)
                                .lineSpacing(3)
                                .foregroundStyle(.primary.opacity(0.9))
                                .frame(maxWidth: 820, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, Metrics.margin)
                    }

                    if viewModel.type == .tv, !viewModel.seasons.isEmpty {
                        EpisodesSection(viewModel: viewModel, historyTarget: $historyTarget,
                                        sourcesTarget: $sourcesTarget)
                            .padding(.horizontal, Metrics.margin)
                    }

                    PeopleShelf(cast: viewModel.cast, crew: viewModel.crew)
                    TrailersShelf(trailers: viewModel.trailers)
                    InfoSection(viewModel: viewModel)
                        .padding(.horizontal, Metrics.margin)

                    if !viewModel.similar.isEmpty {
                        MediaShelf(title: "Titres similaires", results: viewModel.similar,
                                   isSeen: viewModel.isSimilarSeen)
                    }
                }
                .padding(.top, 32)
                .padding(.bottom, 48)
            }
        }
        .ignoresSafeArea(edges: .top)
        .overlay {
            if viewModel.isLoading && !isLoaded { ProgressView() }
        }
        .navigationTitle(viewModel.title)
        .toolbar {
            ToolbarItemGroup {
                if let url = viewModel.imdbURL {
                    Link(destination: url) { Label("IMDb", systemImage: "arrow.up.right.square") }
                        .help("Ouvrir sur IMDb")
                }
                Button("Actualiser", systemImage: "arrow.clockwise") {
                    Task { await viewModel.load(forceRefresh: true) }
                }
                .keyboardShortcut("r")
            }
        }
        .task { await viewModel.load() }
        .onAppear { viewModel.attachToPlayer() }
        .onDisappear { viewModel.detachFromPlayer() }
        // Position enregistrée par le lecteur : barres de progression et état « vu » à jour.
        .onChange(of: viewModel.launcher.saveRevision) {
            Task { await viewModel.applyLatestPlaybackSave() }
        }
        .sheet(item: $historyTarget) { target in
            WatchHistorySheet(target: target) { count in
                await viewModel.applyWatchCount(count, for: target)
            }
        }
        .sheet(item: $sourcesTarget) { target in
            SourcesSheet(target: target)
        }
        .errorAlert($viewModel.errorMessage)
    }
}

// MARK: - En-tête

private struct DetailHeader: View {
    let viewModel: MediaDetailViewModel
    @Binding var sourcesTarget: StreamTarget?
    @Binding var historyTarget: WatchHistoryTarget?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: TMDBService.backdropURL(viewModel.backdropPath, size: "original"))
                .frame(height: 560)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay {
                    LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0),
                                           .init(color: .clear, location: 0.2),
                                           .init(color: .black.opacity(0.35), location: 0.5),
                                           .init(color: .black.opacity(0.95), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .leading, endPoint: .center)
                }

            HStack(alignment: .bottom, spacing: 28) {
                PosterImage(path: viewModel.posterPath, size: "w500", cornerRadius: 12)
                    .frame(width: 200)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 10)

                VStack(alignment: .leading, spacing: 14) {
                    Text(viewModel.title)
                        .font(.system(size: 40, weight: .bold))
                        .lineLimit(2)
                        .textSelection(.enabled)
                    MetaLine(viewModel: viewModel)
                    RatingsRow(viewModel: viewModel)
                    WatchControls(viewModel: viewModel, sourcesTarget: $sourcesTarget)
                    TrackingControls(viewModel: viewModel, historyTarget: $historyTarget)
                }
                .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 28)
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct MetaLine: View {
    let viewModel: MediaDetailViewModel

    var body: some View {
        let runtime = Formats.runtime(viewModel.movie?.runtime)
        let seasons = viewModel.show?.numberOfSeasons.map { $0 > 1 ? "\($0) saisons" : "1 saison" }
        let parts = [viewModel.releaseDateDisplay, runtime, seasons, viewModel.showStatusLabel].compactMap { $0 }
        VStack(alignment: .leading, spacing: 8) {
            Text(parts.joined(separator: "  ·  "))
                .font(.callout.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
            if !viewModel.genres.isEmpty {
                HStack(spacing: 6) {
                    ForEach(viewModel.genres.prefix(4), id: \.id) { genre in
                        Text(genre.name)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(.white.opacity(0.14), in: .capsule)
                    }
                }
            }
        }
    }
}

// MARK: - Notes

private struct RatingsRow: View {
    let viewModel: MediaDetailViewModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 18) {
            if let tmdb = viewModel.rating, tmdb > 0 {
                rating(label: "TMDB", icon: nil, value: String(format: "%.1f", tmdb), unit: "/10", url: nil)
            }
            ForEach(viewModel.externalRatings) { rating in
                self.rating(label: rating.shortLabel, icon: rating.iconName, value: rating.value,
                            unit: rating.unit, url: rating.url)
                    .help([rating.label, rating.votesDisplay].compactMap { $0 }.joined(separator: " · "))
            }
            if viewModel.isLoadingRatings && viewModel.externalRatings.isEmpty {
                ProgressView().controlSize(.small)
            }
        }
        .animation(.smooth, value: viewModel.externalRatings)
    }

    private func rating(label: String, icon: String?, value: String, unit: String, url: URL?) -> some View {
        Button {
            if let url { openURL(url) }
        } label: {
            HStack(spacing: 6) {
                if let icon {
                    Image(icon).resizable().scaledToFit().frame(width: 16, height: 16)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Text(value).font(.headline))\(Text(unit).font(.caption2).foregroundStyle(.white.opacity(0.6)))")
                        .monospacedDigit()
                    Text(label).font(.caption2).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(url == nil)
        .pointerStyle(url == nil ? nil : .link)
    }
}

// MARK: - Lecture

private struct WatchControls: View {
    let viewModel: MediaDetailViewModel
    @Binding var sourcesTarget: StreamTarget?

    var body: some View {
        if let target = viewModel.watchTarget {
            let resumable = viewModel.watchProgress.flatMap { $0.isResumable ? $0 : nil }
            HStack(spacing: 10) {
                Button {
                    if let resumable {
                        viewModel.launcher.resume(target, progress: resumable)
                    } else {
                        viewModel.launcher.autoPlay(target)
                    }
                } label: {
                    Label(playLabel(target, resumable), systemImage: "play.fill")
                        .font(.headline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Lecture en un clic : la meilleure source en cache AllDebrid (⌘↩)")

                if let resumable {
                    Button {
                        viewModel.launcher.resume(target, progress: resumable, fromStart: true)
                    } label: {
                        Label("Depuis le début", systemImage: "arrow.counterclockwise")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: resumable.fraction).frame(width: 120).tint(.white)
                        Text("\(Timecode.string(resumable.positionSeconds)) / \(Timecode.string(resumable.durationSeconds))")
                            .font(.caption).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                    }
                }

                Button {
                    sourcesTarget = target
                } label: {
                    Label("Autres sources…", systemImage: "list.bullet.rectangle")
                }
                .help("Choisir une source précise, ou récupérer les fichiers")
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
    }

    private func playLabel(_ target: StreamTarget, _ resumable: PlaybackProgress?) -> String {
        var parts = [resumable == nil ? "Regarder" : "Reprendre"]
        if let code = target.episodeCode { parts.append(code) }
        if let resumable { parts.append("· \(Timecode.string(resumable.positionSeconds))") }
        return parts.joined(separator: " ")
    }
}

// MARK: - Suivi

private struct TrackingControls: View {
    let viewModel: MediaDetailViewModel
    @Binding var historyTarget: WatchHistoryTarget?

    var body: some View {
        HStack(spacing: 8) {
            Button {
                Task { await viewModel.toggleSeen() }
            } label: {
                Label(seenTitle, systemImage: viewModel.seen ? "checkmark.circle.fill" : "checkmark.circle")
                    .contentTransition(.symbolEffect(.replace))
            }
            .tint(viewModel.seen ? .green : nil)
            .disabled(viewModel.seenPending)

            Menu {
                Button(viewModel.seen ? "Revu aujourd'hui" : "Vu aujourd'hui", systemImage: "plus.circle") {
                    Task { await viewModel.addWatchNow() }
                }
                .disabled(viewModel.quickWatchPending)
                Button("Historique des visionnages…", systemImage: "clock.arrow.circlepath") {
                    historyTarget = viewModel.mediaWatchTarget
                }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Historique des visionnages")

            toggle(viewModel.liked ? "Aimé" : "J'aime", systemImage: viewModel.liked ? "heart.fill" : "heart",
                   active: viewModel.liked, tint: .pink, pending: viewModel.likedPending) {
                await viewModel.toggleLiked()
            }
            toggle("À voir", systemImage: viewModel.inWatchlist ? "bookmark.fill" : "bookmark",
                   active: viewModel.inWatchlist, tint: .orange, pending: viewModel.watchlistPending) {
                await viewModel.toggleWatchlist()
            }

            if !viewModel.customLists.isEmpty {
                Menu {
                    ForEach(viewModel.customLists) { list in
                        Toggle(list.displayName, isOn: Binding(
                            get: { viewModel.isInList(list.id) },
                            set: { _ in Task { await viewModel.toggleList(list.id) } }))
                        .disabled(viewModel.listPendingId == list.id)
                    }
                } label: {
                    Label("Listes", systemImage: viewModel.isInAnyCustomList ? "text.badge.checkmark" : "text.badge.plus")
                }
                .fixedSize()
            }
        }
        .controlSize(.large)
        .disabled(!viewModel.hasLoadedState)
        .animation(.snappy, value: viewModel.seen)
    }

    private var seenTitle: String {
        guard viewModel.seen else { return "Marquer vu" }
        return viewModel.watchCount > 1 ? "Vu ×\(viewModel.watchCount)" : "Vu"
    }

    private func toggle(_ title: String, systemImage: String, active: Bool, tint: Color, pending: Bool,
                        action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: systemImage)
                .contentTransition(.symbolEffect(.replace))
        }
        .tint(active ? tint : nil)
        .disabled(pending)
    }
}
