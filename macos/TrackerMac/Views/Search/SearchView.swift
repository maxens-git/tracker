//
//  SearchView.swift
//  TrackerMac
//
//  Recherche TMDB (films et séries) : même classement que l'app iOS et le web,
//  filtres par type et genre, tri, et historique des recherches récentes.
//

import SwiftUI

struct SearchView: View {
    @State private var viewModel = SearchViewModel()
    @FocusState private var fieldFocused: Bool

    private var trimmedQuery: String { viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if trimmedQuery.isEmpty {
                    history
                } else {
                    filters
                    PosterGrid(results: viewModel.results, isSeen: viewModel.isSeen)
                }
            }
            .padding(Metrics.margin)
            // Pleine largeur même vide : sinon les messages superposés passent à un mot par ligne.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay { placeholder }
        .navigationTitle("Recherche")
        .searchable(text: $viewModel.query, placement: .toolbar, prompt: "Films, séries…")
        .searchFocused($fieldFocused)
        .onChange(of: viewModel.query) { _, text in viewModel.search(text) }
        .onAppear { fieldFocused = true }
        .task { await viewModel.loadGenresIfNeeded() }
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Trier par", selection: $viewModel.sort) {
                        ForEach(SearchSort.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Trier", systemImage: "arrow.up.arrow.down")
                }
                .help("Trier les résultats")
            }
        }
    }

    // ── Filtres ───────────────────────────────────────────────────────────

    private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                FilterChip(label: "Tout · \(viewModel.allResults.count)", isOn: viewModel.filter == nil) {
                    viewModel.filter = nil
                }
                FilterChip(label: "Films · \(viewModel.movieCount)", isOn: viewModel.filter == .movie) {
                    viewModel.filter = viewModel.filter == .movie ? nil : .movie
                }
                FilterChip(label: "Séries · \(viewModel.showCount)", isOn: viewModel.filter == .tv) {
                    viewModel.filter = viewModel.filter == .tv ? nil : .tv
                }
                Spacer()
                if viewModel.hasActiveFilters {
                    Button("Réinitialiser les filtres") { viewModel.resetFilters() }
                        .buttonStyle(.link)
                }
            }
            if !viewModel.relevantGenres.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(viewModel.relevantGenres, id: \.id) { genre in
                            FilterChip(label: genre.name, isOn: viewModel.selectedGenreIds.contains(genre.id)) {
                                if viewModel.selectedGenreIds.contains(genre.id) {
                                    viewModel.selectedGenreIds.remove(genre.id)
                                } else {
                                    viewModel.selectedGenreIds.insert(genre.id)
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    // ── Historique ────────────────────────────────────────────────────────

    @ViewBuilder
    private var history: some View {
        let entries = viewModel.history.entries
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Recherches récentes") {
                    Button("Effacer") { viewModel.history.clear() }.buttonStyle(.link)
                }
                FlowRow(spacing: 8) {
                    ForEach(entries, id: \.self) { entry in
                        Button {
                            viewModel.query = entry
                        } label: {
                            Label(entry, systemImage: "clock.arrow.circlepath")
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(.quaternary.opacity(0.6), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Retirer", systemImage: "xmark") { viewModel.history.remove(entry) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        if viewModel.isLoading && viewModel.results.isEmpty {
            ProgressView()
        } else if let error = viewModel.errorMessage {
            ContentUnavailableView("Recherche impossible", systemImage: "wifi.exclamationmark",
                                   description: Text(error))
        } else if trimmedQuery.isEmpty {
            if viewModel.history.entries.isEmpty {
                ContentUnavailableView("Rechercher un film ou une série", systemImage: "magnifyingglass",
                                       description: Text("Tapez un titre dans le champ de recherche (⌘F)."))
            }
        } else if viewModel.results.isEmpty {
            ContentUnavailableView.search(text: trimmedQuery)
        }
    }
}
