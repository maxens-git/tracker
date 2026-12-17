//
//  TrackerMacApp.swift
//  TrackerMac
//
//  App macOS : même backend et même code métier que l'app iOS (TrackerKit), lecture en
//  lien direct AllDebrid via KSPlayer — sans le transcodage du lecteur web (son 5.1,
//  EAC3, DTS, HEVC et HDR lus tels quels).
//

import AppKit
import SwiftUI
import UserNotifications

@main
struct TrackerMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(AppStorageKeys.appearance) private var appearance = AppAppearance.system

    init() {
        // Agrandit le cache réseau partagé (affiches + fiches TMDB) avant toute requête.
        CacheManager.configure()
    }

    var body: some Scene {
        WindowGroup("Tracker", id: "main") {
            RootView()
                .preferredColorScheme(appearance.colorScheme)
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1320, height: 860)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            GoCommands()
        }

        // Lecteur dans sa propre fenêtre : redimensionnable, plein écran natif (F ou ⌃⌘F).
        Window("Lecture", id: PlayerWindow.id) {
            PlayerWindow(launcher: .shared)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 720)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
                .preferredColorScheme(appearance.colorScheme)
        }
    }
}

/// Alertes de sortie affichées même quand l'app est au premier plan.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
