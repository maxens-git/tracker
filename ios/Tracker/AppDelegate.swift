//
//  AppDelegate.swift
//  Tracker
//
//  Présente les alertes locales même lorsque Tracker est au premier plan.
//

import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Orientations autorisées, modifiées par `OrientationLock` (l'iPhone ne passe en paysage que pendant la lecture).
    @MainActor static var orientationMask: UIInterfaceOrientationMask =
        UIDevice.current.userInterfaceIdiom == .phone ? .portrait : .all

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.orientationMask
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// Sur iPhone, l'app est conçue pour le portrait : seul le lecteur vidéo autorise le paysage.
/// Quitter le lecteur en paysage ramène l'app en portrait (sinon les écrans restaient élargis).
@MainActor
enum OrientationLock {
    /// Entrée dans le lecteur : portrait et paysage.
    static func allowLandscape() {
        apply(.allButUpsideDown, rotateTo: nil)
    }

    /// Sortie du lecteur : retour forcé en portrait.
    static func portrait() {
        apply(.portrait, rotateTo: .portrait)
    }

    private static func apply(_ mask: UIInterfaceOrientationMask, rotateTo: UIInterfaceOrientationMask?) {
        guard UIDevice.current.userInterfaceIdiom == .phone, AppDelegate.orientationMask != mask else { return }
        AppDelegate.orientationMask = mask
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            if let rotateTo {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: rotateTo)) { _ in }
            }
        }
    }
}
