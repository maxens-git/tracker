//
//  SettingsView.swift
//  TrackerMac
//
//  Réglages de l'app Mac (⌘,) : serveur et apparence. Les réglages partagés (clés,
//  Prowlarr, AllDebrid, préférences de lecture) se modifient depuis le web ou l'iPhone.
//

import SwiftUI

struct SettingsView: View {
    @AppStorage(AppStorageKeys.useDevServer) private var useDevServer = false
    @AppStorage(AppStorageKeys.appearance) private var appearance = AppAppearance.system

    var body: some View {
        Form {
            Picker("Serveur", selection: $useDevServer) {
                Text("Production").tag(false)
                Text("Développement (localhost)").tag(true)
            }
            LabeledContent("Adresse", value: AppConfig.apiBaseURL)
                .foregroundStyle(.secondary)

            Picker("Apparence", selection: $appearance) {
                ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize()
    }
}
