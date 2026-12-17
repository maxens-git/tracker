//
//  PersonView.swift
//  TrackerMac
//
//  Fiche d'une personne : portrait, informations, biographie et filmographie.
//

import SwiftUI

struct PersonView: View {
    @State private var viewModel: PersonViewModel
    @State private var filter: MediaType?
    @State private var bioExpanded = false

    init(personId: Int) {
        _viewModel = State(initialValue: PersonViewModel(personId: personId))
    }

    private var filmography: [FilmographyItem] {
        guard let filter else { return viewModel.filmography }
        return viewModel.filmography.filter { $0.type == filter }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                HStack(alignment: .top, spacing: 28) {
                    RemoteImage(url: TMDBService.profileURL(viewModel.profilePath, size: "h632"), systemImage: "person.fill")
                        .frame(width: 220, height: 300)
                        .clipShape(.rect(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)

                    VStack(alignment: .leading, spacing: 14) {
                        Text(viewModel.name).font(.system(size: 36, weight: .bold))
                        if let department = viewModel.department {
                            Text(department).font(.title3).foregroundStyle(.secondary)
                        }
                        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                            if let birthday = viewModel.birthday {
                                GridRow {
                                    Text("Naissance").foregroundStyle(.secondary)
                                    Text(birthday + (viewModel.deathday == nil ? viewModel.age.map { " (\($0) ans)" } ?? "" : ""))
                                }
                            }
                            if let place = viewModel.placeOfBirth {
                                GridRow { Text("Lieu").foregroundStyle(.secondary); Text(place) }
                            }
                            if let deathday = viewModel.deathday {
                                GridRow {
                                    Text("Décès").foregroundStyle(.secondary)
                                    Text(deathday + (viewModel.age.map { " (\($0) ans)" } ?? ""))
                                }
                            }
                        }
                        if let bio = viewModel.biography, !bio.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(bio)
                                    .lineLimit(bioExpanded ? nil : 7)
                                    .lineSpacing(2)
                                    .textSelection(.enabled)
                                Button(bioExpanded ? "Réduire" : "Lire la suite") {
                                    withAnimation(.smooth) { bioExpanded.toggle() }
                                }
                                .buttonStyle(.link)
                            }
                            .frame(maxWidth: 760, alignment: .leading)
                        }
                    }
                }

                if !viewModel.filmography.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        SectionHeader("Filmographie", subtitle: "\(viewModel.filmography.count) titres") {
                            Picker("Type", selection: $filter) {
                                Text("Tout").tag(MediaType?.none)
                                Text("Films").tag(MediaType?.some(.movie))
                                Text("Séries").tag(MediaType?.some(.tv))
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                        }
                        LazyVGrid(columns: PosterGrid.columns, alignment: .leading, spacing: 26) {
                            ForEach(filmography) { item in
                                NavigationLink(value: MediaRoute(tmdbId: item.tmdbId, type: item.type)) {
                                    MediaTile(title: item.title, subtitle: item.year, posterPath: item.posterPath,
                                              seen: item.seen)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(Metrics.margin)
            // Pleine largeur même vide : sinon les messages superposés passent à un mot par ligne.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if viewModel.isLoading && viewModel.person == nil { ProgressView() }
        }
        .navigationTitle(viewModel.name)
        .task { await viewModel.load() }
        .errorAlert($viewModel.errorMessage)
    }
}
