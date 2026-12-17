//
//  DebugSnapshot.swift
//  TrackerMac
//
//  Outil de développement (builds Debug uniquement) : ouvre une section au lancement
//  et enregistre une image de la fenêtre, sans autorisation d'enregistrement d'écran
//  (l'app dessine sa propre fenêtre). Sert à vérifier une mise en page sans écran.
//
//    TRACKER_DEBUG_SECTION=search            section ouverte au lancement
//    TRACKER_DEBUG_SNAPSHOT=/chemin/img.png  image de la fenêtre…
//    TRACKER_DEBUG_DELAY=6                   …après ce délai (s), puis l'app se ferme
//

#if DEBUG
import AppKit
import SwiftUI

enum DebugSnapshot {
    private static let environment = ProcessInfo.processInfo.environment

    static var initialSection: SidebarItem? {
        switch environment["TRACKER_DEBUG_SECTION"] {
        case "home": .home
        case "search": .search
        case "lists": .lists
        case "watchlist": .list(ListRoute(listId: "watchlist", title: "À voir"))
        case "releases": .releases
        case "activity": .activity
        case "stats": .stats
        case "showtimes": .showtimes
        case "torrents": .torrents
        case "logs": .logs
        default: nil
        }
    }

    /// Planifie la capture si elle est demandée.
    static func scheduleIfRequested() {
        guard let path = environment["TRACKER_DEBUG_SNAPSHOT"] else { return }
        let delay = Double(environment["TRACKER_DEBUG_DELAY"] ?? "") ?? 6
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
               let view = window.contentView?.superview ?? window.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
