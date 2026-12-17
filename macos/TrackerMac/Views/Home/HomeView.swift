//
//  HomeView.swift
//  TrackerMac
//
//  Accueil : grand carrousel des tendances, lectures en cours, séries en cours, puis
//  étagères (tendances, films et séries populaires).
//

import SwiftUI

struct HomeView: View {
    @State private var viewModel = HomeViewModel()
    @State private var playback = PlaybackShelfModel()
    @AppStorage(AppStorageKeys.hideSeenItems) private var hideSeenItems = false
    private let launcher = PlaybackLauncher.shared

    private var featured: [TMDBSearchResult] {
        Array(visible(viewModel.trending).filter { $0.backdropPath != nil }.prefix(6))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if !featured.isEmpty {
                    HeroCarousel(items: featured)
                }
                if !playback.items.isEmpty {
                    PlaybackShelf(model: playback)
                }
                if !viewModel.continueWatching.isEmpty {
                    Shelf(title: "Séries en cours") {
                        ForEach(viewModel.continueWatching) { item in
                            ContinueCard(item: item)
                        }
                    }
                }
                MediaShelf(title: "Tendances de la semaine",
                           results: visible(viewModel.trending).filter { !featured.contains($0) },
                           isSeen: viewModel.isSeen)
                MediaShelf(title: "Films populaires", results: visible(viewModel.popularMovies), isSeen: viewModel.isSeen)
                MediaShelf(title: "Séries populaires", results: visible(viewModel.popularShows), isSeen: viewModel.isSeen)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .overlay {
            if viewModel.isLoading && viewModel.trending.isEmpty {
                ProgressView()
            } else if let error = viewModel.errorMessage, viewModel.trending.isEmpty {
                ContentUnavailableView {
                    Label("Accueil indisponible", systemImage: "wifi.slash")
                } description: {
                    Text(error)
                } actions: {
                    Button("Réessayer") { Task { await viewModel.reload() } }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Accueil")
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $hideSeenItems) {
                    Label("Masquer les vus", systemImage: hideSeenItems ? "eye.slash" : "eye")
                }
                .help("Masquer les films et séries déjà vus")
                Button("Actualiser", systemImage: "arrow.clockwise") {
                    Task { await reload() }
                }
                .keyboardShortcut("r")
            }
        }
        .task {
            await viewModel.load()
            await playback.load()
        }
        // Retour du lecteur : « Continuer la lecture » à jour.
        .onChange(of: launcher.closeRevision) { Task { await playback.load() } }
    }

    private func reload() async {
        async let home: Void = viewModel.reload()
        async let progress: Void = playback.load()
        _ = await (home, progress)
    }

    private func visible(_ items: [TMDBSearchResult]) -> [TMDBSearchResult] {
        guard hideSeenItems else { return items }
        return items.filter { !viewModel.isSeen($0) }
    }
}

// MARK: - Carrousel

private struct HeroCarousel: View {
    let items: [TMDBSearchResult]

    @State private var index = 0
    @State private var hovering = false
    private let launcher = PlaybackLauncher.shared

    private var item: TMDBSearchResult { items[min(index, items.count - 1)] }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ZStack {
                ForEach(Array(items.enumerated()), id: \.element.uniqueKey) { offset, result in
                    RemoteImage(url: TMDBService.backdropURL(result.backdropPath, size: "original"))
                        .opacity(offset == index ? 1 : 0)
                }
            }
            .frame(height: 520)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0),
                                       .init(color: .clear, location: 0.25),
                                       .init(color: .clear, location: 0.45),
                                       .init(color: .black.opacity(0.9), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .leading, endPoint: .center)
            }

            caption
                .padding(.horizontal, Metrics.margin)
                .padding(.bottom, 34)
                .id(item.uniqueKey)
                .transition(.opacity.combined(with: .offset(y: 8)))

            HStack(spacing: 7) {
                ForEach(items.indices, id: \.self) { offset in
                    Capsule()
                        .fill(.white.opacity(offset == index ? 0.95 : 0.35))
                        .frame(width: offset == index ? 22 : 7, height: 7)
                        .onTapGesture { withAnimation(.smooth) { index = offset } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, Metrics.margin)
            .padding(.bottom, 40)
        }
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.7), value: index)
        .onHover { hovering = $0 }
        // Défilement automatique, suspendu au survol.
        .task(id: index) {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, !hovering else { return }
            index = (index + 1) % items.count
        }
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.mediaType == .tv ? "SÉRIE · TENDANCE" : "FILM · TENDANCE")
                .font(.caption.weight(.semibold))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.75))
            Text(item.displayTitle)
                .font(.system(size: 44, weight: .bold, design: .default))
                .lineLimit(2)
                .shadow(radius: 12)
            HStack(spacing: 10) {
                if let year = item.year { Text(year) }
                if let vote = item.voteAverage, vote > 0 {
                    Label(String(format: "%.1f", vote), systemImage: "star.fill")
                }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.white.opacity(0.85))
            if let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.body)
                    .lineLimit(3)
                    .frame(maxWidth: 620, alignment: .leading)
                    .foregroundStyle(.white.opacity(0.85))
            }
            HStack(spacing: 10) {
                if item.mediaType == .movie {
                    Button {
                        launcher.autoPlay(StreamTarget(tmdbId: item.id, mediaType: .movie, title: item.displayTitle,
                                                       year: item.year, posterPath: item.posterPath,
                                                       originalTitle: item.originalTitle))
                    } label: {
                        Label("Regarder", systemImage: "play.fill").padding(.horizontal, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                }
                NavigationLink(value: MediaRoute(tmdbId: item.id, type: item.mediaType)) {
                    Label("Plus d'infos", systemImage: "info.circle").padding(.horizontal, 6)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
    }
}

// MARK: - Cartes

/// Lectures en cours : reprise directe au clic.
private struct PlaybackShelf: View {
    let model: PlaybackShelfModel
    private let launcher = PlaybackLauncher.shared

    var body: some View {
        Shelf(title: "Continuer la lecture") {
            ForEach(model.items) { item in
                Button {
                    launcher.resume(StreamTarget(progress: item), progress: item)
                } label: {
                    LandscapeCard(imageURL: TMDBService.posterURL(item.posterPath, size: "w500"),
                                  posterFallback: true,
                                  title: item.title ?? "",
                                  subtitle: subtitle(item),
                                  progress: item.fraction,
                                  showsPlay: true)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Reprendre", systemImage: "play.fill") {
                        launcher.resume(StreamTarget(progress: item), progress: item)
                    }
                    Button("Depuis le début", systemImage: "arrow.counterclockwise") {
                        launcher.resume(StreamTarget(progress: item), progress: item, fromStart: true)
                    }
                    Divider()
                    Button("Retirer de « Continuer la lecture »", systemImage: "xmark.circle", role: .destructive) {
                        Task { await model.remove(item) }
                    }
                }
            }
        }
    }

    private func subtitle(_ item: PlaybackProgress) -> String {
        let minutes = max(1, Int((item.durationSeconds - item.positionSeconds) / 60))
        let remaining = minutes >= 60 ? String(format: "Reste %d h %02d", minutes / 60, minutes % 60) : "Reste \(minutes) min"
        guard let episode = item.episodeNumber else { return remaining }
        return String(format: "S%02dE%02d · ", item.seasonNumber ?? 0, episode) + remaining
    }
}

/// Série en cours : image paysage, prochain épisode et progression.
private struct ContinueCard: View {
    let item: ContinueWatchingItem

    var body: some View {
        NavigationLink(value: MediaRoute(tmdbId: item.id, type: .tv)) {
            LandscapeCard(imageURL: TMDBService.backdropURL(item.backdropPath),
                          title: item.title, subtitle: item.nextLabel, progress: item.progress)
        }
        .buttonStyle(.plain)
    }
}

/// Carte paysage 16:9 avec titre incrusté et barre de progression.
struct LandscapeCard: View {
    let imageURL: URL?
    var posterFallback = false
    let title: String
    let subtitle: String
    var progress: Double?
    var showsPlay = false

    @State private var hovering = false

    var body: some View {
        RemoteImage(url: imageURL)
            .frame(width: 300, height: 169)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            }
            .overlay {
                if showsPlay {
                    Image(systemName: "play.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .padding(16)
                        .background(.ultraThinMaterial, in: .circle)
                        .opacity(hovering ? 1 : 0)
                        .scaleEffect(hovering ? 1 : 0.8)
                }
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.8))
                    if let progress {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .tint(.white)
                    }
                }
                .foregroundStyle(.white)
                .padding(12)
            }
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .hoverLift(1.03)
            .onHover { hovering = $0 }
            .animation(.smooth(duration: 0.2), value: hovering)
    }
}
