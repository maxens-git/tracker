//
//  AppTheme.swift
//  Tracker
//
//  Préférence d'apparence (clés @AppStorage : TrackerKit/Config/Preferences.swift) : par défaut l'app
//  suit le mode clair / sombre du système, et les réglages permettent de la
//  forcer sur clair ou sombre.
//

import Foundation
import SwiftUI

/// Apparence choisie dans les réglages.
enum AppAppearance: String, CaseIterable, Identifiable {
    /// Suit le mode clair / sombre du système (comportement par défaut).
    case system
    case light
    case dark

    var id: String { rawValue }

    /// Schéma à imposer à la hiérarchie de vues, `nil` pour suivre le système.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var label: String {
        switch self {
        case .system: "Système"
        case .light: "Clair"
        case .dark: "Sombre"
        }
    }
}
