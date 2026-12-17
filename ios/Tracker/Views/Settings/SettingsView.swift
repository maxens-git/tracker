//
//  SettingsView.swift
//  Tracker
//
//  Écran de réglages de l'application. La logique (chargement, enregistrement,
//  autorisations) vit dans `SettingsViewModel` ; chaque section du formulaire
//  est une vue distincte.
//

import SwiftUI
import UIKit

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()
    @AppStorage(AppStorageKeys.useDevServer) private var useDevServer = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let canEdit = viewModel.canEdit(server: useDevServer)

        Form {
            ServerSection(viewModel: viewModel, useDevServer: $useDevServer)
            AppearanceSection()
            HomeSection()
            NotificationsSection(viewModel: viewModel, useDevServer: useDevServer, canEdit: canEdit)
            TorrentsSection(viewModel: viewModel, useDevServer: useDevServer, canEdit: canEdit)
            TMDBSection(viewModel: viewModel, useDevServer: useDevServer, canEdit: canEdit)
            CalendarSection(viewModel: viewModel)
            CacheSection()
            AboutSection()
        }
        .navigationTitle("Réglages")
        .task(id: useDevServer) { await viewModel.loadIfNeeded(server: useDevServer) }
        .task { await viewModel.refreshLocalAuthorizationStatus() }
        .onChange(of: viewModel.notificationDelivery) { _, delivery in
            guard delivery == .tracker else { return }
            Task { await viewModel.ensureLocalAuthorization() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await viewModel.refreshLocalAuthorizationStatus() }
        }
    }
}

// MARK: - Serveur

private struct ServerSection: View {
    let viewModel: SettingsViewModel
    @Binding var useDevServer: Bool

    private var serverSelection: Binding<Bool> {
        Binding(get: { useDevServer }, set: { server in
            guard !viewModel.isSaving, server != useDevServer else { return }
            viewModel.prepareServerSwitch()
            useDevServer = server
        })
    }

    var body: some View {
        Section("Serveur") {
            Picker("Serveur", selection: serverSelection) {
                Text("Production").tag(false)
                Text("Dev (localhost)").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.isSaving)

            if !viewModel.loadState.isReady(for: useDevServer) {
                if viewModel.loadState.isLoading {
                    ProgressView("Chargement des réglages…")
                } else {
                    if let error = viewModel.loadError {
                        Text(error)
                            .foregroundStyle(.secondary)
                    }
                    Button("Réessayer le chargement") {
                        Task { await viewModel.load(server: useDevServer) }
                    }
                }
            }
        }
    }
}

// MARK: - Apparence / accueil

private struct AppearanceSection: View {
    @AppStorage(AppStorageKeys.appearance) private var appearance = AppAppearance.system
    @Environment(\.colorScheme) private var colorScheme

    /// « Suivre le système » : en le désactivant on fige l'apparence actuelle,
    /// pour que l'écran ne change pas de couleur sous les doigts.
    private var followsSystem: Binding<Bool> {
        Binding(get: { appearance == .system },
                set: { appearance = $0 ? .system : (colorScheme == .dark ? .dark : .light) })
    }

    /// Choix clair / sombre quand l'apparence est forcée.
    private var manualAppearance: Binding<AppAppearance> {
        Binding(get: { appearance == .light ? .light : .dark },
                set: { appearance = $0 })
    }

    var body: some View {
        Section {
            Toggle("Suivre le système", isOn: followsSystem)
            if appearance != .system {
                Picker("Thème", selection: manualAppearance) {
                    Text(AppAppearance.light.label).tag(AppAppearance.light)
                    Text(AppAppearance.dark.label).tag(AppAppearance.dark)
                }
                .pickerStyle(.segmented)
            }
        } header: {
            Text("Apparence")
        } footer: {
            Text(appearance == .system
                 ? "L'app suit le mode clair / sombre de l'iPhone."
                 : "Thème forcé sur « \(appearance.label.lowercased()) », quel que soit le réglage de l'iPhone.")
        }
    }
}

private struct HomeSection: View {
    @AppStorage(AppStorageKeys.hideSeenItems) private var hideSeenItems = false

    var body: some View {
        Section {
            Toggle("Masquer les médias déjà vus", isOn: $hideSeenItems)
        } header: {
            Text("Accueil")
        } footer: {
            Text("Les films et séries marqués comme vus n'apparaîtront plus sur la page d'accueil.")
        }
    }
}

// MARK: - Réglages distants

private struct NotificationsSection: View {
    @Bindable var viewModel: SettingsViewModel
    let useDevServer: Bool
    let canEdit: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Picker("Canal", selection: $viewModel.notificationDelivery) {
                ForEach(NotificationDelivery.allCases) { delivery in
                    Text(delivery.label).tag(delivery)
                }
            }

            if viewModel.notificationDelivery == .ntfy {
                URLField(prompt: "https://ntfy.sh", text: $viewModel.ntfyUrl)
                TextField("Topic", text: $viewModel.ntfyTopic)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Token", text: $viewModel.ntfyToken)
            }

            if viewModel.notificationDelivery != .disabled {
                Stepper(value: $viewModel.notifyDaysAhead, in: 0...30) {
                    Text("Prévenir ^[\(viewModel.notifyDaysAhead) jour](inflect: true) avant")
                }
                DatePicker("Heure d’envoi", selection: $viewModel.notificationTime,
                           displayedComponents: .hourAndMinute)
            }

            if viewModel.notificationDelivery == .tracker {
                LabeledContent("Autorisation", value: viewModel.localAuthorizationLabel)

                if viewModel.localAuthorizationStatus == .denied {
                    Button("Ouvrir les réglages iOS") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            openURL(url)
                        }
                    }
                }

                Button("Envoyer une notification de test") {
                    Task { await viewModel.sendTestNotification() }
                }
                .disabled(!viewModel.canUseLocalNotifications || viewModel.isSaving)
            }

            SaveButton(isSaving: viewModel.isSaving) {
                await viewModel.save(server: useDevServer, requireNotificationAuthorization: true)
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text(viewModel.notificationFooter)
        }
        .disabled(!canEdit)
    }
}

private struct TorrentsSection: View {
    @Bindable var viewModel: SettingsViewModel
    let useDevServer: Bool
    let canEdit: Bool

    var body: some View {
        Section {
            Toggle("Activer la recherche & le débridage", isOn: $viewModel.torrentsEnabled)
            URLField(prompt: "http://localhost:9696", text: $viewModel.prowlarrUrl)
            SecureField("Clé API Prowlarr", text: $viewModel.prowlarrApiKey)
            SecureField("Clé API AllDebrid", text: $viewModel.allDebridApiKey)

            Picker("Qualité préférée", selection: $viewModel.preferredQuality) {
                Text("Indifférent").tag("")
                Text("2160p").tag("2160p")
                Text("1080p").tag("1080p")
                Text("720p").tag("720p")
            }
            Picker("Langue préférée", selection: $viewModel.preferredLanguage) {
                Text("Indifférent").tag("")
                Text("VF").tag("VF")
                Text("MULTI").tag("MULTI")
                Text("VOSTFR").tag("VOSTFR")
            }
            Picker("Audio préféré", selection: $viewModel.preferredAudioLanguage) {
                Text("Automatique").tag("")
                Text("Version originale").tag("original")
                ForEach(TrackLanguage.all, id: \.code) { Text($0.name).tag($0.code) }
            }
            Picker("Sous-titres préférés", selection: $viewModel.preferredSubtitleLanguage) {
                Text("Automatique").tag("")
                Text("Désactivés").tag("off")
                ForEach(TrackLanguage.all, id: \.code) { Text($0.name).tag($0.code) }
            }

            SaveButton(isSaving: viewModel.isSaving) {
                await viewModel.save(server: useDevServer)
            }
        } header: {
            Text("Recherche & débridage")
        } footer: {
            Text("Rechercher des torrents via Prowlarr et récupérer un lien direct via AllDebrid. Désactivé, l’onglet Torrents et la lecture sont masqués. La lecture en un clic choisit une source en cache AllDebrid en privilégiant la qualité et la langue préférées. À l’ouverture du lecteur, l’audio et les sous-titres préférés sont sélectionnés ; les sous-titres ne s’affichent que si l’audio est dans une autre langue (sinon seulement les forcés).")
        }
        .disabled(!canEdit)
    }
}

private struct TMDBSection: View {
    @Bindable var viewModel: SettingsViewModel
    let useDevServer: Bool
    let canEdit: Bool

    var body: some View {
        Section {
            SecureField("Clé API TMDB", text: $viewModel.tmdbApiKey)
            URLField(prompt: "https://api.themoviedb.org/3", text: $viewModel.tmdbBaseUrl)
            TextField("fr-FR", text: $viewModel.tmdbLanguage)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            SaveButton(isSaving: viewModel.isSaving) {
                await viewModel.save(server: useDevServer)
            }
        } header: {
            Text("TMDB")
        } footer: {
            Text("Clé, URL et langue utilisées pour interroger l’API TMDB. Laisser vide pour garder les valeurs par défaut.")
        }
        .disabled(!canEdit)
    }
}

// MARK: - Calendrier / cache / à propos

private struct CalendarSection: View {
    let viewModel: SettingsViewModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Button {
                Task {
                    if let url = await viewModel.calendarSubscriptionURL() { openURL(url) }
                }
            } label: {
                LabeledContent {
                    if viewModel.isSubscribingCalendar { ProgressView() }
                } label: {
                    Label("S'abonner au calendrier", systemImage: "calendar.badge.plus")
                }
            }
            .disabled(viewModel.isSubscribingCalendar)
        } header: {
            Text("Calendrier")
        } footer: {
            Text(viewModel.calendarMessage ?? "Ajoute les sorties suivies au calendrier.")
        }
    }
}

private struct CacheSection: View {
    @State private var cacheSize = 0

    var body: some View {
        Section {
            LabeledContent("Espace utilisé", value: CacheManager.formatted(cacheSize))
            Button("Vider le cache", systemImage: "trash", role: .destructive) {
                CacheManager.clear()
                cacheSize = CacheManager.diskUsage
                Haptics.success()
            }
            .disabled(cacheSize == 0)
        } header: {
            Text("Cache")
        } footer: {
            Text("Les affiches et fiches TMDB sont conservées pour un affichage plus rapide et hors-ligne. Vider le cache les retéléchargera au besoin.")
        }
        .onAppear { cacheSize = CacheManager.diskUsage }
    }
}

private struct AboutSection: View {
    private static let appVersion: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }()

    /// Date de build déduite de la date de modification de l'exécutable de l'app.
    private static let buildDate: Date? = Bundle.main.executableURL.flatMap {
        try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
    }

    var body: some View {
        Section("À propos") {
            LabeledContent("Version", value: Self.appVersion)
            LabeledContent("Date de build") {
                if let date = Self.buildDate {
                    Text(date, format: .dateTime.day().month(.twoDigits).year().hour().minute())
                } else {
                    Text("—")
                }
            }
        }
    }
}

// MARK: - Contrôles partagés

/// Champ d'URL : clavier URL, ni majuscule automatique ni correction.
private struct URLField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        TextField(prompt, text: $text)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}

/// « Enregistrer », remplacé par un indicateur pendant l'enregistrement.
private struct SaveButton: View {
    let isSaving: Bool
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            if isSaving {
                ProgressView()
            } else {
                Text("Enregistrer")
            }
        }
    }
}

#Preview {
    NavigationStack { SettingsView() }
}
