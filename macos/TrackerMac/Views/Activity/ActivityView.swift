//
//  ActivityView.swift
//  TrackerMac
//
//  Journal d'activité : vos dernières actions (vu, j'aime, listes, épisodes…),
//  regroupées par période, avec chargement progressif.
//

import SwiftUI

struct ActivityView: View {
    @State private var viewModel = ActivityViewModel()

    private struct Period: Identifiable {
        let id: Int
        let title: String
        var entries: [ActivityEntry]
    }

    /// Flux déjà trié du plus récent au plus ancien, découpé par période.
    private var periods: [Period] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var result: [Period] = []
        for entry in viewModel.entries {
            let date = calendar.startOfDay(for: entry.activity.createdAt ?? Date())
            let days = calendar.dateComponents([.day], from: date, to: today).day ?? 0
            let bucket: (Int, String) = switch days {
            case ..<1: (0, "Aujourd'hui")
            case 1: (1, "Hier")
            case 2..<7: (2, "Cette semaine")
            case 7..<30: (3, "Ce mois-ci")
            default: (4 + (days / 30), date.formatted(.dateTime.month(.wide).year()).capitalized)
            }
            if let last = result.last, last.title == bucket.1 {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append(Period(id: bucket.0 * 1000 + result.count, title: bucket.1, entries: [entry]))
            }
        }
        return result
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(periods) { period in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(period.title).font(.title3.bold())
                        Card(padding: 6) {
                            VStack(spacing: 0) {
                                ForEach(period.entries) { entry in
                                    ActivityRow(entry: entry)
                                        .task {
                                            if entry.id == viewModel.entries.last?.id { await viewModel.loadMore() }
                                        }
                                    if entry.id != period.entries.last?.id {
                                        Divider().padding(.leading, 76)
                                    }
                                }
                            }
                        }
                    }
                }
                if viewModel.isLoading && !viewModel.entries.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: 820)
            .padding(Metrics.margin)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if viewModel.entries.isEmpty {
                if viewModel.isLoading {
                    ProgressView()
                } else if let error = viewModel.errorMessage {
                    ContentUnavailableView("Activité indisponible", systemImage: "wifi.slash", description: Text(error))
                } else {
                    ContentUnavailableView("Aucune activité", systemImage: "clock.arrow.circlepath",
                                           description: Text("Vos dernières actions apparaîtront ici."))
                }
            }
        }
        .navigationTitle("Activité")
        .navigationSubtitle(viewModel.totalCount > 0 ? "\(viewModel.totalCount) actions" : "")
        .toolbar {
            Button("Actualiser", systemImage: "arrow.clockwise") { Task { await viewModel.reload() } }
                .keyboardShortcut("r")
        }
        .task { await viewModel.loadInitial() }
    }
}

private struct ActivityRow: View {
    let entry: ActivityEntry
    @State private var hovering = false

    private var activity: Activity { entry.activity }

    var body: some View {
        NavigationLink(value: MediaRoute(tmdbId: activity.tmdbId, type: activity.type2)) {
            HStack(spacing: 14) {
                PosterImage(path: entry.posterPath, size: "w185", cornerRadius: 5)
                    .frame(width: 44)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: style.icon)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(style.tint))
                            .overlay(Circle().stroke(.background, lineWidth: 2))
                            .offset(x: 6, y: 6)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.headline).lineLimit(1)
                    Text(label).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let date = activity.createdAt {
                    Text(date, format: .dateTime.hour().minute())
                        .font(.callout).monospacedDigit().foregroundStyle(.tertiary)
                        .help(date.formatted(date: .complete, time: .shortened))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(hovering ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear),
                        in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var episode: String {
        String(format: "S%02dE%02d", activity.seasonNumber ?? 0, activity.episodeNumber ?? 0)
    }

    private var label: String {
        switch activity.type {
        case .seen: "Marqué comme vu"
        case .unseen: "Marqué comme non vu"
        case .liked: "Ajouté aux j'aime"
        case .unliked: "Retiré des j'aime"
        case .addedToList: "Ajouté à « \(activity.listName.map(MediaListSummary.localizedSystemName) ?? "une liste") »"
        case .removedFromList: "Retiré de « \(activity.listName.map(MediaListSummary.localizedSystemName) ?? "une liste") »"
        case .seasonSeen: "Saison \(activity.seasonNumber ?? 0) vue"
        case .seasonUnseen: "Saison \(activity.seasonNumber ?? 0) non vue"
        case .episodeSeen: "Épisode \(episode) vu"
        case .episodeUnseen: "Épisode \(episode) non vu"
        case .rewatched: "Revu"
        case .episodeRewatched: "Épisode \(episode) revu"
        case .unknown: ""
        }
    }

    private var style: (icon: String, tint: Color) {
        switch activity.type {
        case .seen, .seasonSeen, .episodeSeen: ("checkmark", .green)
        case .rewatched, .episodeRewatched: ("arrow.counterclockwise", .green)
        case .unseen, .seasonUnseen, .episodeUnseen: ("xmark", .gray)
        case .liked: ("heart.fill", .pink)
        case .unliked: ("heart.slash.fill", .pink)
        case .addedToList: ("plus", .accentColor)
        case .removedFromList: ("minus", .orange)
        case .unknown: ("questionmark", .gray)
        }
    }
}
