//
//  ListDetailView.swift
//  TrackerMac
//
//  Contenu d'une liste : grille d'affiches, recherche dans la liste et chargement
//  progressif des pages suivantes.
//

import SwiftUI

struct ListDetailView: View {
    let route: ListRoute
    @State private var viewModel: ListDetailViewModel
    @State private var filter: MediaType?

    init(route: ListRoute) {
        self.route = route
        _viewModel = State(initialValue: ListDetailViewModel(listId: route.listId))
    }

    private var items: [MediaListItem] {
        guard let filter else { return viewModel.filteredItems }
        return viewModel.filteredItems.filter { $0.type == filter }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Picker("Type", selection: $filter) {
                        Text("Tout").tag(MediaType?.none)
                        Text("Films").tag(MediaType?.some(.movie))
                        Text("Séries").tag(MediaType?.some(.tv))
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Text(countLabel).foregroundStyle(.secondary)
                }

                LazyVGrid(columns: PosterGrid.columns, alignment: .leading, spacing: 26) {
                    ForEach(items) { item in
                        NavigationLink(value: MediaRoute(tmdbId: item.tmdbId, type: item.type)) {
                            MediaTile(title: viewModel.title(for: item),
                                      subtitle: [viewModel.year(for: item), item.type == .tv ? "Série" : "Film"]
                                        .compactMap { $0 }.joined(separator: " · "),
                                      posterPath: viewModel.posterPath(for: item),
                                      seen: item.seen && route.listId != "seen",
                                      badge: (item.watchCount ?? 0) > 1 ? "×\(item.watchCount ?? 0)" : nil)
                        }
                        .buttonStyle(.plain)
                        .task {
                            if !viewModel.isSearching, item.id == viewModel.items.last?.id {
                                await viewModel.loadMore()
                            }
                        }
                    }
                }

                if viewModel.isLoading && !viewModel.items.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let error = viewModel.errorMessage, !viewModel.items.isEmpty {
                    HStack {
                        Text(error).foregroundStyle(.secondary)
                        Button("Réessayer") { Task { await viewModel.retry() } }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(Metrics.margin)
            // Pleine largeur même vide : sinon les messages superposés passent à un mot par ligne.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if viewModel.items.isEmpty {
                if viewModel.isLoading {
                    ProgressView()
                } else if let error = viewModel.errorMessage {
                    ContentUnavailableView {
                        Label("Liste indisponible", systemImage: "wifi.slash")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Réessayer") { Task { await viewModel.retry() } }
                    }
                } else if viewModel.isSearching {
                    ContentUnavailableView.search(text: viewModel.query)
                } else {
                    ContentUnavailableView("Liste vide", systemImage: "tray",
                                           description: Text("Ajoutez des films et séries depuis leur fiche."))
                }
            }
        }
        .navigationTitle(route.title)
        .searchable(text: $viewModel.query, placement: .toolbar, prompt: "Rechercher dans la liste")
        .toolbar {
            Button("Actualiser", systemImage: "arrow.clockwise") { Task { await viewModel.refresh() } }
                .keyboardShortcut("r")
        }
        .task { await viewModel.refresh() }
        .task(id: viewModel.query) { await viewModel.loadSearchResults() }
    }

    private var countLabel: String {
        let count = items.count
        return count == 1 ? "1 titre" : "\(count) titres"
    }
}
