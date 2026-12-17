//
//  StatsView.swift
//  TrackerMac
//
//  Statistiques : chiffres clés, activité par année et sur 12 mois (films et épisodes
//  empilés), genres préférés par liste et titres les plus revus.
//

import AppKit
import Charts
import SwiftUI

struct StatsView: View {
    @State private var viewModel = StatsViewModel()

    var body: some View {
        ScrollView {
            if let stats = viewModel.stats {
                VStack(alignment: .leading, spacing: 32) {
                    KeyFigures(stats: stats, runtime: viewModel.formatRuntime(stats.totalRuntimeMinutes))

                    HStack(alignment: .top, spacing: 20) {
                        if !viewModel.byYear.isEmpty {
                            ActivityChart(title: "Par année",
                                          bars: viewModel.byYear.map { .init(label: String($0.year), movies: $0.movies, episodes: $0.episodes) })
                        }
                        ActivityChart(title: "12 derniers mois",
                                      bars: viewModel.byMonth.map { .init(label: $0.label, movies: $0.movies, episodes: $0.episodes) })
                    }

                    if !viewModel.genreLists.isEmpty {
                        GenresCard(lists: viewModel.genreLists, selectedListId: $viewModel.selectedListId,
                                   genres: viewModel.selectedGenres)
                    }

                    if let rewatched = stats.mostRewatched, !rewatched.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            SectionHeader("Les plus revus")
                            LazyVGrid(columns: PosterGrid.columns, alignment: .leading, spacing: 24) {
                                ForEach(rewatched) { item in
                                    NavigationLink(value: MediaRoute(tmdbId: item.tmdbId, type: item.type)) {
                                        MediaTile(title: item.title ?? "",
                                                  subtitle: item.isEpisode
                                                    ? String(format: "S%02dE%02d", item.seasonNumber ?? 0, item.episodeNumber ?? 0)
                                                    : nil,
                                                  posterPath: item.posterPath,
                                                  badge: "×\(item.watchCount)")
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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if viewModel.stats == nil {
                if viewModel.isLoading {
                    ProgressView()
                } else if let error = viewModel.errorMessage {
                    ContentUnavailableView("Statistiques indisponibles", systemImage: "chart.bar.xaxis",
                                           description: Text(error))
                }
            }
        }
        .navigationTitle("Statistiques")
        .toolbar {
            Button("Actualiser", systemImage: "arrow.clockwise") { Task { await viewModel.load() } }
                .keyboardShortcut("r")
        }
        .task { await viewModel.load() }
    }
}

// MARK: - Couleurs des séries

/// Palette catégorielle validée (bleu, orange), déclinée pour le mode sombre.
private enum SeriesColor {
    static let movies = dynamic(light: 0x2A78D6, dark: 0x3987E5)
    static let episodes = dynamic(light: 0xEB6834, dark: 0xD95926)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

// MARK: - Chiffres clés

private struct KeyFigures: View {
    let stats: Stats
    let runtime: String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 16) {
            tile("Films vus", value: stats.moviesSeenCount.formatted(), detail: stats.moviesWatchCount.map { "\($0) visionnages" },
                 symbol: "film", tint: SeriesColor.movies)
            tile("Séries vues", value: stats.showsSeenCount.formatted(), detail: nil, symbol: "tv", tint: .purple)
            tile("Épisodes vus", value: stats.episodesSeenCount.formatted(),
                 detail: stats.episodesWatchCount.map { "\($0) visionnages" }, symbol: "play.rectangle.on.rectangle",
                 tint: SeriesColor.episodes)
            tile("Temps passé", value: runtime,
                 detail: "\(Int(stats.totalRuntimeHours.rounded()).formatted()) heures", symbol: "clock", tint: .teal)
        }
    }

    private func tile(_ title: String, value: String, detail: String?, symbol: String, tint: Color) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: symbol)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .labelStyle(TintedIconLabel(tint: tint))
                Text(value)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(detail ?? " ").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct LegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct TintedIconLabel: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

// MARK: - Activité

private struct ActivityChart: View {
    struct Bar: Identifiable {
        let label: String
        let movies: Int
        let episodes: Int
        var id: String { label }
        var total: Int { movies + episodes }
    }

    let title: String
    let bars: [Bar]

    @State private var selected: String?

    private var selectedBar: Bar? { bars.first { $0.label == selected } }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(title).font(.title3.bold())
                    LegendDot(color: SeriesColor.movies, label: "Films")
                    LegendDot(color: SeriesColor.episodes, label: "Épisodes")
                    Spacer()
                    if let bar = selectedBar {
                        Text("\(bar.label) · \(bar.movies) films · \(bar.episodes) épisodes")
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text("\(bars.reduce(0) { $0 + $1.total }) au total")
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Chart(bars) { bar in
                    // Un BarMark par série et par période : Swift Charts les empile. La période
                    // survolée est mise en avant en atténuant les autres (sans redessiner de barre).
                    let dimmed = selected != nil && selected != bar.label
                    BarMark(x: .value("Période", bar.label), y: .value("Nombre", bar.movies))
                        .foregroundStyle(by: .value("Type", "Films"))
                        .opacity(dimmed ? 0.35 : 1)
                    BarMark(x: .value("Période", bar.label), y: .value("Nombre", bar.episodes))
                        .foregroundStyle(by: .value("Type", "Épisodes"))
                        .opacity(dimmed ? 0.35 : 1)
                }
                .chartForegroundStyleScale(["Films": SeriesColor.movies, "Épisodes": SeriesColor.episodes])
                .chartLegend(.hidden)
                .chartXSelection(value: $selected)
                .chartXAxis {
                    AxisMarks { _ in
                        AxisValueLabel(collisionResolution: .greedy, orientation: .horizontal)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { _ in
                        AxisGridLine().foregroundStyle(.quaternary)
                        AxisValueLabel()
                    }
                }
                .frame(height: 240)
            }
        }
    }
}

// MARK: - Genres

private struct GenresCard: View {
    let lists: [StatsListGenres]
    @Binding var selectedListId: Int?
    let genres: [StatsGenreBucket]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Genres préférés").font(.title3.bold())
                    Spacer()
                    Picker("Liste", selection: $selectedListId) {
                        ForEach(lists) { list in
                            Text(list.displayName).tag(Optional(list.listId))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if genres.isEmpty {
                    Text("Pas encore assez de titres dans cette liste.").foregroundStyle(.secondary)
                } else {
                    let top = Array(genres.prefix(10))
                    let maxCount = max(top.map(\.count).max() ?? 1, 1)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                        ForEach(top) { genre in
                            GridRow {
                                Text(genre.name)
                                    .font(.callout)
                                    .lineLimit(1)
                                    .gridColumnAlignment(.trailing)
                                GeometryReader { geometry in
                                    Capsule()
                                        .fill(SeriesColor.movies)
                                        .frame(width: max(4, geometry.size.width * CGFloat(genre.count) / CGFloat(maxCount)))
                                        .frame(maxHeight: .infinity)
                                }
                                .frame(height: 10)
                                Text("\(genre.count) · \(genre.percentage) %")
                                    .font(.callout)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .gridColumnAlignment(.trailing)
                            }
                        }
                    }
                }
            }
        }
    }
}
