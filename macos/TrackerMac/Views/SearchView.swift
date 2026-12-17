//
//  SearchView.swift
//  TrackerMac
//
//  Recherche TMDB (films et séries), avec le même classement que l'app iOS et le web.
//

import SwiftUI

struct SearchView: View {
    @State private var viewModel = SearchViewModel()

    var body: some View {
        ScrollView {
            PosterGrid(results: viewModel.results, isSeen: viewModel.isSeen)
                .padding(24)
        }
        .overlay { placeholder }
        .navigationTitle("Recherche")
        .searchable(text: $viewModel.query, placement: .toolbar, prompt: "Films, séries…")
        .onChange(of: viewModel.query) { _, text in viewModel.search(text) }
        .toolbar {
            Picker("Type", selection: $viewModel.filter) {
                Text("Tout").tag(MediaType?.none)
                Text("Films").tag(MediaType?.some(.movie))
                Text("Séries").tag(MediaType?.some(.tv))
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        let query = viewModel.query.trimmingCharacters(in: .whitespaces)
        if viewModel.isLoading && viewModel.results.isEmpty {
            ProgressView()
        } else if let error = viewModel.errorMessage {
            ContentUnavailableView("Recherche impossible", systemImage: "wifi.exclamationmark",
                                   description: Text(error))
        } else if query.isEmpty {
            ContentUnavailableView("Rechercher un film ou une série", systemImage: "magnifyingglass")
        } else if viewModel.results.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }
}
