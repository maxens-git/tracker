//
//  RootView.swift
//  TrackerMac
//
//  Fenêtre principale : barre latérale (Découvrir, Bibliothèque, listes, Outils) et une
//  pile de navigation par section. Les réglages distants (clé TMDB) sont chargés au
//  lancement, comme sur iOS, puis les notifications locales sont synchronisées.
//

import SwiftUI

struct RootView: View {
    @State private var selection: SidebarItem? = .home
    @State private var path = NavigationPath()
    @State private var lists = ListsViewModel()
    @AppStorage(AppStorageKeys.torrentsEnabled) private var torrentsEnabled = true

    /// Vrai dès qu'une clé TMDB est connue : sans elle, TMDB répond 401.
    @State private var tmdbReady = !AppConfig.tmdbApiKey.isEmpty
    @State private var bootstrapError: NetworkError?

    @Environment(\.openWindow) private var openWindow
    private let launcher = PlaybackLauncher.shared

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            if tmdbReady {
                NavigationStack(path: $path) {
                    destination(for: selection ?? .home)
                        .trackerDestinations()
                }
                .id(selection)
            } else {
                bootstrapView
            }
        }
        .task { await loadRemoteSettings() }
        .task { await lists.load() }
        // Une lecture lancée depuis n'importe quel écran ouvre la fenêtre du lecteur.
        .onChange(of: launcher.isPresented) { _, presented in
            if presented { openWindow(id: PlayerWindow.id) }
        }
        .onChange(of: selection) { path = NavigationPath() }
        .focusedSceneValue(\.sidebarSelection, $selection)
    }

    // ── Barre latérale ────────────────────────────────────────────────────

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Découvrir") {
                row(.home)
                row(.search)
            }
            Section("Bibliothèque") {
                ForEach(lists.lists.filter(\.isSystem)) { list in
                    row(.list(ListRoute(listId: list.routeId, title: list.displayName)), count: list.itemsCount)
                }
                row(.releases)
                row(.activity)
                row(.stats)
            }
            Section("Mes listes") {
                ForEach(lists.lists.filter { !$0.isSystem }) { list in
                    row(.list(ListRoute(listId: list.routeId, title: list.displayName)), count: list.itemsCount)
                }
                row(.lists)
            }
            Section("Outils") {
                row(.showtimes)
                if torrentsEnabled { row(.torrents) }
                row(.logs)
            }
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        .safeAreaInset(edge: .bottom) {
            if launcher.isPresented, case .playing(let session) = launcher.state {
                NowPlayingBar(session: session) { openWindow(id: PlayerWindow.id) }
            }
        }
    }

    private func row(_ item: SidebarItem, count: Int? = nil) -> some View {
        Label(item.label, systemImage: item.systemImage)
            .badge(count ?? 0)
            .tag(item)
    }

    @ViewBuilder
    private func destination(for item: SidebarItem) -> some View {
        switch item {
        case .home: HomeView()
        case .search: SearchView()
        case .lists: ListsView(model: lists)
        case .list(let route): ListDetailView(route: route)
        case .releases: ReleaseCalendarView()
        case .activity: ActivityView()
        case .stats: StatsView()
        case .showtimes: ShowtimesView()
        case .torrents: TorrentsView()
        case .logs: LogsView()
        }
    }

    // ── Démarrage ─────────────────────────────────────────────────────────

    @ViewBuilder
    private var bootstrapView: some View {
        if let bootstrapError {
            ContentUnavailableView {
                Label("Serveur inaccessible", systemImage: "icloud.slash")
            } description: {
                Text(bootstrapError.localizedDescription)
            } actions: {
                Button("Réessayer") { Task { await loadRemoteSettings() } }
                    .buttonStyle(.borderedProminent)
                SettingsLink { Text("Réglages…") }
            }
        } else {
            ProgressView()
        }
    }

    private func loadRemoteSettings() async {
        bootstrapError = nil
        do {
            let settings = try await APIService.shared.settings()
            AppConfig.setTmdbOverrides(
                apiKey: settings.tmdbApiKey,
                baseURL: settings.tmdbBaseUrl,
                language: settings.tmdbLanguage)
            torrentsEnabled = settings.torrentsEnabled
            tmdbReady = true
            if NotificationPreferences.delivery == .tracker {
                _ = try? await NotificationSyncService.shared.sync(settings: settings)
            }
        } catch {
            if error.isCancellation { return }
            bootstrapError = error as? NetworkError ?? .transport(error)
        }
    }
}

/// Lecture en cours, en bas de la barre latérale : ramène la fenêtre du lecteur.
private struct NowPlayingBar: View {
    let session: PlaybackSession
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            HStack(spacing: 10) {
                PosterImage(path: session.target.posterPath, size: "w92", cornerRadius: 4)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.target.title).font(.callout.weight(.medium)).lineLimit(1)
                    Text(session.target.episodeCode ?? "En lecture")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: session.isPlaying ? "waveform" : "pause.fill")
                    .symbolEffect(.variableColor.iterative, isActive: session.isPlaying)
                    .foregroundStyle(.tint)
            }
            .padding(10)
            .background(.regularMaterial, in: .rect(cornerRadius: 10))
            .padding(10)
        }
        .buttonStyle(.plain)
    }
}

// ── Commandes ─────────────────────────────────────────────────────────────

extension FocusedValues {
    @Entry var sidebarSelection: Binding<SidebarItem?>?
}

/// Menu « Aller » : ⌘1… pour passer d'une section à l'autre, ⌘F pour la recherche.
struct GoCommands: Commands {
    @FocusedValue(\.sidebarSelection) private var selection

    var body: some Commands {
        CommandMenu("Aller") {
            item(.home, "1")
            item(.search, "f")
            Divider()
            item(.list(ListRoute(listId: "watchlist", title: "À voir")), "2")
            item(.releases, "3")
            item(.activity, "4")
            item(.stats, "5")
            item(.lists, "6")
            Divider()
            item(.showtimes, "7")
            item(.torrents, "8")
            item(.logs, "9")
        }
    }

    private func item(_ target: SidebarItem, _ key: KeyEquivalent) -> some View {
        Button(target.label) { selection?.wrappedValue = target }
            .keyboardShortcut(key)
            .disabled(selection == nil)
    }
}
