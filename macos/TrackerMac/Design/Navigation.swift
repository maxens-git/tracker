//
//  Navigation.swift
//  TrackerMac
//
//  Destinations de la pile de navigation (fiche, personne, liste) et entrées de la
//  barre latérale.
//

import SwiftUI

struct MediaRoute: Hashable {
    let tmdbId: Int
    let type: MediaType
}

struct PersonRoute: Hashable {
    let personId: Int
}

struct ListRoute: Hashable {
    let listId: String
    let title: String
}

/// Entrée de la barre latérale.
enum SidebarItem: Hashable {
    case home, search
    case lists, list(ListRoute)
    case releases, activity, stats
    case showtimes, torrents, logs

    var label: String {
        switch self {
        case .home: "Accueil"
        case .search: "Recherche"
        case .lists: "Toutes les listes"
        case .list(let route): route.title
        case .releases: "Sorties"
        case .activity: "Activité"
        case .stats: "Statistiques"
        case .showtimes: "Séances"
        case .torrents: "Torrents"
        case .logs: "Journal"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .search: "magnifyingglass"
        case .lists: "square.stack"
        case .list(let route):
            switch route.listId {
            case "watchlist": "bookmark"
            case "seen": "checkmark.circle"
            case "liked": "heart"
            default: "list.bullet"
            }
        case .releases: "calendar"
        case .activity: "clock.arrow.circlepath"
        case .stats: "chart.bar.xaxis"
        case .showtimes: "ticket"
        case .torrents: "arrow.down.circle"
        case .logs: "doc.text.magnifyingglass"
        }
    }
}

extension View {
    /// Fiche média, personne et liste : accessibles depuis n'importe quel écran.
    func trackerDestinations() -> some View {
        self
            .navigationDestination(for: MediaRoute.self) { MediaDetailView(route: $0) }
            .navigationDestination(for: PersonRoute.self) { PersonView(personId: $0.personId) }
            .navigationDestination(for: ListRoute.self) { ListDetailView(route: $0) }
    }
}
