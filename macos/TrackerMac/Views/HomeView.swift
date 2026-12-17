//
//  HomeView.swift
//  TrackerMac
//
//  Accueil : séries en cours, tendances de la semaine, films et séries populaires.
//

import SwiftUI

struct HomeView: View {
    @State private var viewModel = HomeViewModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if let error = viewModel.errorMessage, viewModel.trending.isEmpty {
                    ContentUnavailableView("Chargement impossible", systemImage: "wifi.exclamationmark",
                                           description: Text(error))
                }
                if !viewModel.continueWatching.isEmpty {
                    section("Reprendre") {
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 16) {
                                ForEach(viewModel.continueWatching) { item in
                                    ContinueCard(item: item)
                                }
                            }
                        }
                        .scrollIndicators(.never)
                    }
                }
                shelf("Tendances de la semaine", viewModel.trending)
                shelf("Films populaires", viewModel.popularMovies)
                shelf("Séries populaires", viewModel.popularShows)
            }
            .padding(24)
        }
        .overlay {
            if viewModel.isLoading && viewModel.trending.isEmpty { ProgressView() }
        }
        .navigationTitle("Accueil")
        .toolbar {
            Button("Actualiser", systemImage: "arrow.clockwise") {
                Task { await viewModel.reload() }
            }
            .keyboardShortcut("r")
        }
        .task { await viewModel.load() }
    }

    @ViewBuilder
    private func shelf(_ title: String, _ results: [TMDBSearchResult]) -> some View {
        if !results.isEmpty {
            section(title) {
                PosterGrid(results: results, isSeen: viewModel.isSeen)
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            content()
        }
    }
}

/// Série en cours : image paysage, prochain épisode et progression.
private struct ContinueCard: View {
    let item: ContinueWatchingItem

    var body: some View {
        NavigationLink(value: MediaRoute(tmdbId: item.id, type: .tv)) {
            VStack(alignment: .leading, spacing: 6) {
                AsyncImage(url: TMDBService.backdropURL(item.backdropPath)) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(width: 280, height: 158)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    if let progress = item.progress {
                        ProgressView(value: progress)
                            .tint(.white)
                            .padding(8)
                    }
                }
                Text(item.title).font(.callout.weight(.medium)).lineLimit(1)
                Text(item.nextLabel).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 280)
        }
        .buttonStyle(.plain)
    }
}
