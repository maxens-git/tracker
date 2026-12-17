//
//  WatchHistorySheet.swift
//  TrackerMac
//
//  Historique des visionnages d'un média ou d'un épisode : liste datée, ajout d'un
//  visionnage à une date passée, suppression.
//

import SwiftUI

struct WatchHistorySheet: View {
    let target: WatchHistoryTarget
    /// Appelé avec le nouveau nombre de visionnages après chaque ajout / suppression.
    let onCountChange: (Int) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var events: [WatchEvent] = []
    @State private var isLoading = true
    @State private var isAdding = false
    @State private var newDate = Date()
    @State private var errorMessage: String?

    private let api = APIService.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Historique des visionnages").font(.title2.bold())
                    Text(subtitle).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)

            HStack(spacing: 10) {
                DatePicker("Vu le", selection: $newDate, in: ...Date(), displayedComponents: .date)
                    .fixedSize()
                Button {
                    Task { await add() }
                } label: {
                    if isAdding { ProgressView().controlSize(.small) } else { Label("Ajouter", systemImage: "plus") }
                }
                .disabled(isAdding)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)

            Divider()

            Group {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if events.isEmpty {
                    ContentUnavailableView("Aucun visionnage", systemImage: "clock",
                                           description: Text("Ajoutez une date ci-dessus."))
                } else {
                    List {
                        ForEach(events) { event in
                            HStack {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                Text(event.watchedAt, format: .dateTime.weekday(.wide).day().month(.wide).year())
                                Spacer()
                                Button(role: .destructive) {
                                    Task { await remove(event) }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Supprimer ce visionnage")
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                }
            }
            .frame(maxHeight: .infinity)

            Divider()
            HStack {
                Spacer()
                Button("Terminé") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 460, height: 480)
        .errorAlert($errorMessage)
        .task { await load() }
    }

    private var subtitle: String {
        switch target {
        case let .media(_, _, _, _, title, _): title
        case let .episode(_, season, episode): String(format: "Épisode S%02dE%02d", season, episode)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            switch target {
            case let .media(tmdbId, type, _, _, _, _):
                events = sorted(try await api.watches(tmdbId: tmdbId, type: type))
            case let .episode(showTmdbId, season, episode):
                events = sorted(try await api.episodeWatches(showTmdbId: showTmdbId, season: season, episode: episode))
            }
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
        }
    }

    private func add() async {
        guard !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
        do {
            let event: WatchEvent
            switch target {
            case let .media(tmdbId, type, posterPath, runtime, title, genres):
                event = try await api.addWatch(tmdbId: tmdbId, type: type, watchedAt: newDate,
                                               posterPath: posterPath, runtime: runtime, title: title, genres: genres)
            case let .episode(showTmdbId, season, episode):
                event = try await api.addEpisodeWatch(showTmdbId: showTmdbId, season: season,
                                                      episode: episode, watchedAt: newDate)
            }
            events = sorted(events + [event])
            newDate = Date()
            await onCountChange(events.count)
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
        }
    }

    private func remove(_ event: WatchEvent) async {
        do {
            switch target {
            case let .media(tmdbId, type, _, _, _, _):
                try await api.deleteWatch(tmdbId: tmdbId, type: type, watchId: event.id)
            case let .episode(showTmdbId, season, episode):
                try await api.deleteEpisodeWatch(showTmdbId: showTmdbId, season: season, episode: episode, watchId: event.id)
            }
            events.removeAll { $0.id == event.id }
            await onCountChange(events.count)
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
        }
    }

    private func sorted(_ events: [WatchEvent]) -> [WatchEvent] {
        events.sorted { ($0.watchedAt, $0.id) > ($1.watchedAt, $1.id) }
    }
}
