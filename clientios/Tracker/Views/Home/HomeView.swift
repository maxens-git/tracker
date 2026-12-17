//
//  HomeView.swift
//  Tracker
//
//  Accueil façon app TV : un carrousel « à la une » bord à bord qui monte
//  sous la barre de navigation, puis des étagères horizontales. Le titre de
//  barre n'apparaît qu'une fois le carrousel défilé.
//

import SwiftUI

struct HomeView: View {
    /// Nombre de pages du carrousel à la une.
    private static let featuredCount = 6

    @State private var viewModel = HomeViewModel()
    @State private var showsBarTitle = false
    @AppStorage(AppStorageKeys.hideSeenItems) private var hideSeenItems = false
    /// « Continuer la lecture » dépend du streaming (Prowlarr / AllDebrid).
    @AppStorage(AppStorageKeys.torrentsEnabled) private var torrentsEnabled = true
    @State private var playbackShelf = PlaybackShelfModel()

    var body: some View {
        ScrollView {
            if viewModel.isLoading && viewModel.trending.isEmpty {
                HomeLoadingView()
                    .contentColumn()
            } else {
                let trending = visible(viewModel.trending)
                let popularMovies = visible(viewModel.popularMovies)
                let popularShows = visible(viewModel.popularShows)

                let featured = Array(trending.prefix(Self.featuredCount))

                VStack(alignment: .leading, spacing: 28) {
                    if !featured.isEmpty {
                        HeroCarousel(items: featured)
                    }
                    VStack(alignment: .leading, spacing: 28) {
                        if torrentsEnabled && !playbackShelf.items.isEmpty {
                            PlaybackShelf(model: playbackShelf)
                        }
                        if !viewModel.continueWatching.isEmpty {
                            ContinueShelf(items: viewModel.continueWatching)
                        }
                        if trending.count > featured.count {
                            MediaShelf(title: "Tendances", items: Array(trending.dropFirst(featured.count)),
                                       seenKeys: viewModel.seenKeys, source: "Tendances")
                        }
                        if !popularMovies.isEmpty {
                            MediaShelf(title: "Films populaires", items: popularMovies,
                                       seenKeys: viewModel.seenKeys, source: "Films populaires")
                        }
                        if !popularShows.isEmpty {
                            MediaShelf(title: "Séries populaires", items: popularShows,
                                       seenKeys: viewModel.seenKeys, source: "Séries populaires")
                        }
                    }
                    .contentColumn()
                }
                .padding(.bottom, 24)
            }
        }
        // Le carrousel monte jusqu'au bord de l'écran, sous la barre.
        .ignoresSafeArea(edges: .top)
        .background(Color.appBackground)
        .navigationTitle(showsBarTitle ? "Découvrir" : "")
        .navigationBarTitleDisplayMode(.inline)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > geometry.containerSize.width * 0.9
        } action: { _, shouldShow in
            withAnimation(.easeInOut(duration: 0.2)) { showsBarTitle = shouldShow }
        }
        // Tant que l'image est sous la barre : ni voile de bord de défilement
        // (il la blanchit en mode clair), ni texte sombre dans la barre d'état.
        .scrollEdgeEffectHidden(!showsBarTitle, for: .top)
        .toolbarColorScheme(showsBarTitle ? nil : .dark, for: .navigationBar)
        .task { await viewModel.load() }
        .task(id: torrentsEnabled) { if torrentsEnabled { await playbackShelf.load() } }
        // Une lecture terminée sort de « Continuer la lecture », une nouvelle y entre.
        .onChange(of: PlaybackLauncher.shared.closeRevision) {
            Task { await playbackShelf.load() }
        }
        .refreshable {
            async let shelf: Void = playbackShelf.load()
            await viewModel.reload()
            await shelf
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle(isOn: $hideSeenItems) {
                        Label("Masquer les contenus vus", systemImage: "eye.slash")
                    }
                } label: {
                    Label("Options d'affichage",
                          systemImage: hideSeenItems
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .overlay {
            if let error = viewModel.errorMessage, viewModel.trending.isEmpty {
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
    }

    /// Filtre les médias déjà vus si l'option correspondante est activée dans les réglages.
    private func visible(_ items: [TMDBSearchResult]) -> [TMDBSearchResult] {
        guard hideSeenItems else { return items }
        return items.filter { !viewModel.isSeen($0) }
    }
}

/// Rangée « Séries en cours » : séries commencées, en cartes paysage.
private struct ContinueShelf: View {
    let items: [ContinueWatchingItem]
    @Environment(\.zoomNamespace) private var zoomNamespace

    var body: some View {
        Shelf("Séries en cours") {
            ForEach(items) { item in
                let route = MediaRoute(tmdbId: item.id, type: .tv, source: "continue")
                NavigationLink(value: route) {
                    ContinueCard(item: item)
                        .frame(width: 252)
                        .zoomSource(route, in: zoomNamespace)
                }
                .buttonStyle(.pressableCard)
            }
        }
    }
}

/// État de chargement qui conserve la structure finale de l'accueil (contenu
/// fantôme statique, sans pulsation en boucle). Il évite le grand écran vide
/// autour d'un spinner et réduit le saut de mise en page à l'arrivée des images.
private struct HomeLoadingView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Rectangle()
                .fill(Color.appPlaceholder)
                .aspectRatio(1 / 1.12, contentMode: .fit)

            ForEach(0..<3, id: \.self) { section in
                VStack(alignment: .leading, spacing: 12) {
                    skeletonLine(width: section == 0 ? 112 : 150, height: 18)
                        .padding(.horizontal)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(0..<3, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: AppRadius.small, style: .continuous)
                                    .fill(Color.appPlaceholder)
                                    .frame(width: 132, height: 198)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .scrollDisabled(true)
                    .clipped()
                }
            }
        }
        .padding(.bottom, 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chargement des recommandations")
    }

    private func skeletonLine(width: CGFloat, height: CGFloat) -> some View {
        Capsule()
            .fill(Color.appPlaceholder)
            .frame(width: width, height: height)
    }
}

#Preview {
    NavigationStack { HomeView() }
}
