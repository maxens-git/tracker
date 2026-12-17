//
//  TrackerMacApp.swift
//  TrackerMac
//
//  App macOS : même backend et même code métier que l'app iOS (TrackerKit), lecture en
//  lien direct AllDebrid via KSPlayer — sans le transcodage du lecteur web (son 5.1,
//  EAC3, DTS, HEVC et HDR lus tels quels).
//

import SwiftUI

@main
struct TrackerMacApp: App {
    @AppStorage(AppStorageKeys.appearance) private var appearance = AppAppearance.system

    init() {
        // Agrandit le cache réseau partagé (affiches + fiches TMDB) avant toute requête.
        CacheManager.configure()
    }

    var body: some Scene {
        WindowGroup("Tracker", id: "main") {
            RootView()
                .preferredColorScheme(appearance.colorScheme)
                .frame(minWidth: 900, minHeight: 600)
        }
        .commands {
            SidebarCommands()
        }

        // Lecteur dans sa propre fenêtre : redimensionnable, plein écran natif (⌃⌘F).
        Window("Lecture", id: PlayerWindow.id) {
            PlayerWindow(launcher: .shared)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 720)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
        }
    }
}
