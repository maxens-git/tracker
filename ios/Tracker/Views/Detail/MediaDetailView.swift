//
//  MediaDetailView.swift
//  Tracker
//
//  Fiche d'un film / d'une série, façon app TV : grande image bord à bord
//  portant le titre et les métadonnées, actions en boutons standards, puis des sections de
//  contenu (synopsis, saisons, distribution…).
//
//  La vue ne fait que composer : chaque section est un `View` distinct qui
//  reçoit uniquement les valeurs qu'il affiche. Ainsi, cocher un épisode ne
//  réévalue que la section des saisons — pas l'en-tête, la distribution ni les
//  similaires (cf. guide SwiftUI d'Apple, « View Structure »).
//

import SwiftUI

struct MediaDetailView: View {
    @State private var viewModel: MediaDetailViewModel
    @State private var showingPoster = false
    /// Page web ouverte dans Safari intégré (IMDb, Rotten Tomatoes…).
    @State private var safariPage: SafariPage?
    /// Le titre n'apparaît dans la barre qu'une fois l'en-tête défilé, pour
    /// laisser l'image respirer en haut de l'écran (comportement des fiches
    /// des apps média d'Apple).
    @State private var showsBarTitle = false
    /// Média ou épisode dont la feuille d'historique des visionnages est ouverte.
    @State private var watchHistoryTarget: WatchHistoryTarget?
    /// Le streaming dépend de Prowlarr / AllDebrid : masqué si les torrents sont désactivés.
    @AppStorage(AppStorageKeys.torrentsEnabled) private var torrentsEnabled = true

    init(tmdbId: Int, type: MediaType) {
        _viewModel = State(initialValue: MediaDetailViewModel(tmdbId: tmdbId, type: type))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Bandeau sombre de tête, comme l'app TV : l'image, son titre,
                // puis les actions sur le noir où le voile se termine — dans
                // les deux thèmes, le reste de la page suit le thème système.
                VStack(spacing: 0) {
                    DetailHeader(
                        title: viewModel.title,
                        backdropPath: viewModel.backdropPath,
                        posterPath: viewModel.posterPath,
                        rating: viewModel.rating,
                        typeLabel: viewModel.type.label,
                        releaseDate: viewModel.releaseDateDisplay,
                        status: viewModel.showStatusLabel,
                        genres: viewModel.genres.map(\.name))

                    DetailActions(viewModel: viewModel, watchHistoryTarget: $watchHistoryTarget)
                        .frame(maxWidth: AppLayout.readableMaxWidth)
                        .padding(.top, 4)
                        .padding(.bottom, 24)
                        .frame(maxWidth: .infinity)
                        .background(Color.black)
                        .environment(\.colorScheme, .dark)
                }

                if torrentsEnabled, let target = viewModel.watchTarget {
                    WatchSection(target: target, progress: viewModel.watchProgress, launcher: viewModel.launcher)
                }
                if !viewModel.externalRatings.isEmpty || viewModel.isLoadingRatings {
                    RatingsRow(ratings: viewModel.externalRatings,
                               isLoading: viewModel.isLoadingRatings) { safariPage = SafariPage(url: $0) }
                }
                if let overview = viewModel.overview, !overview.isEmpty {
                    SynopsisSection(overview: overview)
                }
                if viewModel.formattedBudget != nil || viewModel.formattedRevenue != nil {
                    FinancialSection(budget: viewModel.formattedBudget, revenue: viewModel.formattedRevenue)
                }
                if viewModel.type == .tv && !viewModel.seasons.isEmpty {
                    SeasonsSection(viewModel: viewModel, watchHistoryTarget: $watchHistoryTarget)
                }
                if !viewModel.trailers.isEmpty {
                    TrailersShelf(trailers: viewModel.trailers)
                }
                if !viewModel.cast.isEmpty {
                    PeopleShelf(title: "Distribution", people: viewModel.cast.map(PersonCredit.init))
                }
                if !viewModel.crew.isEmpty {
                    PeopleShelf(title: "Équipe technique", people: viewModel.crew.map(PersonCredit.init))
                }
                if !viewModel.similar.isEmpty {
                    MediaShelf(title: "Similaires",
                               items: viewModel.similar,
                               seenKeys: viewModel.similarSeenKeys,
                               source: "similar-\(viewModel.tmdbId)",
                               cardWidth: 120)
                }
                if viewModel.isLoadingExtras {
                    LoadingExtrasIndicator()
                }
            }
            .padding(.bottom, 24)
            // Largeur de la page = largeur de l'écran : un enfant trop large ne
            // peut plus élargir toute la colonne (et décaler le contenu à gauche).
            .containerRelativeFrame(.horizontal)
        }
        // L'image de tête monte jusqu'au bord de l'écran, sous la barre de
        // navigation translucide.
        .ignoresSafeArea(edges: .top)
        .background(Color.appBackground)
        // Titre de barre révélé au défilement : tant que l'affiche et le titre
        // de la page sont visibles, la barre reste vide et ne recouvre pas
        // l'image d'un bandeau redondant.
        .navigationTitle(showsBarTitle ? viewModel.title : "")
        .navigationBarTitleDisplayMode(.inline)
        // Rien n'est peint derrière la barre : l'effet de bord de défilement
        // du système assure la lisibilité du titre sur le contenu.
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > DetailHeader.backdropHeight - 90
        } action: { _, shouldShow in
            withAnimation(.easeInOut(duration: 0.2)) { showsBarTitle = shouldShow }
        }
        // Tant que l'image est sous la barre : ni voile de bord de défilement
        // (il la blanchit en mode clair), ni texte sombre dans la barre d'état.
        .scrollEdgeEffectHidden(!showsBarTitle, for: .top)
        .toolbarColorScheme(showsBarTitle ? nil : .dark, for: .navigationBar)
        .errorToast($viewModel.errorMessage)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Voir l'affiche", systemImage: "photo") { showingPoster = true }
                        .disabled(viewModel.posterPath == nil)

                    if let imdbURL = viewModel.imdbURL {
                        Button("Voir sur IMDb", systemImage: "arrow.up.forward.app") {
                            safariPage = SafariPage(url: imdbURL)
                        }
                    }

                    Button("Rafraîchir", systemImage: "arrow.clockwise") {
                        Task { await viewModel.load(forceRefresh: true) }
                    }
                    .disabled(viewModel.isLoading)
                } label: {
                    Label("Options", systemImage: "ellipsis")
                }
            }
        }
        .task { await viewModel.load() }
        // Le lecteur global demande l'épisode suivant à la fiche affichée, et lui
        // renvoie chaque position enregistrée (barres de progression, état « vu »).
        .onAppear { viewModel.attachToPlayer() }
        .onDisappear { viewModel.detachFromPlayer() }
        .onChange(of: viewModel.launcher.saveRevision) {
            Task { await viewModel.applyLatestPlaybackSave() }
        }
        .refreshable { await viewModel.load(forceRefresh: true) }
        .sheet(item: $watchHistoryTarget) { target in
            WatchHistorySheet(target: target) { count in
                await viewModel.applyWatchCount(count, for: target)
            }
        }
        .sheet(item: $safariPage) { page in
            SafariView(url: page.url).ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showingPoster) {
            PosterFullScreenView(posterPath: viewModel.posterPath)
        }
    }
}

private struct SafariPage: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Indicateur discret en pied de fiche pendant le chargement des extras
/// (distribution, bandes-annonces, similaires).
private struct LoadingExtrasIndicator: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("Chargement…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}
