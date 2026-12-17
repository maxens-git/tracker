//
//  RootView.swift
//  TrackerMac
//
//  Fenêtre principale : barre latérale (Accueil / Recherche) et pile de navigation
//  vers les fiches. Les réglages distants (clé TMDB) sont chargés au lancement,
//  comme sur iOS.
//

import SwiftUI

/// Fiche à ouvrir dans la pile de navigation.
struct MediaRoute: Hashable {
    let tmdbId: Int
    let type: MediaType
}

enum SidebarItem: String, CaseIterable, Identifiable {
    case home, search

    var id: String { rawValue }

    var label: String {
        switch self {
        case .home: "Accueil"
        case .search: "Recherche"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .search: "magnifyingglass"
        }
    }
}

struct RootView: View {
    @State private var selection: SidebarItem? = .home
    @State private var path: [MediaRoute] = []
    /// Vrai dès qu'une clé TMDB est connue : sans elle, TMDB répond 401.
    @State private var tmdbReady = !AppConfig.tmdbApiKey.isEmpty
    @State private var bootstrapError: NetworkError?

    @Environment(\.openWindow) private var openWindow
    private let launcher = PlaybackLauncher.shared

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.label, systemImage: item.systemImage)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 190)
        } detail: {
            Group {
                if tmdbReady {
                    NavigationStack(path: $path) {
                        content
                            .navigationDestination(for: MediaRoute.self) { route in
                                MediaDetailView(route: route)
                            }
                    }
                } else {
                    bootstrapView
                }
            }
        }
        .task { await loadRemoteSettings() }
        // Une lecture lancée depuis n'importe quel écran ouvre la fenêtre du lecteur.
        .onChange(of: launcher.isPresented) { _, presented in
            if presented { openWindow(id: PlayerWindow.id) }
        }
        .onChange(of: selection) { path.removeAll() }
    }

    @ViewBuilder
    private var content: some View {
        switch selection ?? .home {
        case .home: HomeView()
        case .search: SearchView()
        }
    }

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
            tmdbReady = true
        } catch {
            if error.isCancellation { return }
            bootstrapError = error as? NetworkError ?? .transport(error)
        }
    }
}
