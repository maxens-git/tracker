//
//  SettingsView.swift
//  TrackerMac
//
//  Réglages (⌘,) en onglets : Général (serveur, apparence, accueil, cache),
//  Notifications, Lecture & torrents, TMDB, Calendrier et À propos.
//  Les réglages serveur sont les mêmes que sur le web et l'iPhone.
//

import SwiftUI
import UserNotifications

struct SettingsView: View {
    @State private var viewModel = SettingsViewModel()
    @AppStorage(AppStorageKeys.useDevServer) private var useDevServer = false

    var body: some View {
        let canEdit = viewModel.canEdit(server: useDevServer)
        TabView {
            Tab("Général", systemImage: "gearshape") {
                GeneralPane(viewModel: viewModel, useDevServer: $useDevServer)
            }
            Tab("Notifications", systemImage: "bell.badge") {
                NotificationsPane(viewModel: viewModel, useDevServer: useDevServer).disabled(!canEdit)
            }
            Tab("Lecture", systemImage: "play.rectangle") {
                PlaybackPane(viewModel: viewModel, useDevServer: useDevServer).disabled(!canEdit)
            }
            Tab("TMDB", systemImage: "film.stack") {
                TMDBPane(viewModel: viewModel, useDevServer: useDevServer).disabled(!canEdit)
            }
            Tab("À propos", systemImage: "info.circle") {
                AboutPane(viewModel: viewModel)
            }
        }
        .frame(width: 560)
        .task(id: useDevServer) { await viewModel.loadIfNeeded(server: useDevServer) }
        .task { await viewModel.refreshLocalAuthorizationStatus() }
        .onChange(of: viewModel.notificationDelivery) { _, delivery in
            guard delivery == .tracker else { return }
            Task { await viewModel.ensureLocalAuthorization() }
        }
    }
}

// MARK: - Général

private struct GeneralPane: View {
    let viewModel: SettingsViewModel
    @Binding var useDevServer: Bool
    @AppStorage(AppStorageKeys.appearance) private var appearance = AppAppearance.system
    @AppStorage(AppStorageKeys.hideSeenItems) private var hideSeenItems = false
    @State private var cacheSize = 0

    var body: some View {
        Form {
            Section("Serveur") {
                Picker("Serveur", selection: Binding(get: { useDevServer }, set: { server in
                    guard !viewModel.isSaving, server != useDevServer else { return }
                    viewModel.prepareServerSwitch()
                    useDevServer = server
                })) {
                    Text("Production").tag(false)
                    Text("Développement (localhost)").tag(true)
                }
                LabeledContent("Adresse", value: AppConfig.apiBaseURL)
                if !viewModel.loadState.isReady(for: useDevServer) {
                    if viewModel.loadState.isLoading {
                        ProgressView("Chargement des réglages…").controlSize(.small)
                    } else {
                        if let error = viewModel.loadError { Text(error).foregroundStyle(.secondary) }
                        Button("Réessayer le chargement") { Task { await viewModel.load(server: useDevServer) } }
                    }
                }
            }
            Section("Apparence") {
                Picker("Thème", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Masquer les médias déjà vus sur l'accueil", isOn: $hideSeenItems)
            }
            Section {
                LabeledContent("Espace utilisé", value: CacheManager.formatted(cacheSize))
                Button("Vider le cache", role: .destructive) {
                    CacheManager.clear()
                    cacheSize = CacheManager.diskUsage
                }
                .disabled(cacheSize == 0)
            } header: {
                Text("Cache")
            } footer: {
                Text("Affiches et fiches TMDB conservées pour un affichage plus rapide.")
            }
        }
        .formStyle(.grouped)
        .onAppear { cacheSize = CacheManager.diskUsage }
    }
}

// MARK: - Notifications

private struct NotificationsPane: View {
    @Bindable var viewModel: SettingsViewModel
    let useDevServer: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                Picker("Canal", selection: $viewModel.notificationDelivery) {
                    ForEach(NotificationDelivery.allCases) { Text($0.label).tag($0) }
                }
                if viewModel.notificationDelivery == .ntfy {
                    TextField("Serveur", text: $viewModel.ntfyUrl, prompt: Text("https://ntfy.sh"))
                    TextField("Topic", text: $viewModel.ntfyTopic)
                    SecureField("Token", text: $viewModel.ntfyToken)
                }
                if viewModel.notificationDelivery != .disabled {
                    Stepper(value: $viewModel.notifyDaysAhead, in: 0...30) {
                        Text("Prévenir ^[\(viewModel.notifyDaysAhead) jour](inflect: true) avant")
                    }
                    DatePicker("Heure d'envoi", selection: $viewModel.notificationTime, displayedComponents: .hourAndMinute)
                }
                if viewModel.notificationDelivery == .tracker {
                    LabeledContent("Autorisation", value: viewModel.localAuthorizationLabel)
                    if viewModel.localAuthorizationStatus == .denied {
                        Button("Ouvrir les réglages de notifications…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                openURL(url)
                            }
                        }
                    }
                    Button("Envoyer une notification de test") { Task { await viewModel.sendTestNotification() } }
                        .disabled(!viewModel.canUseLocalNotifications || viewModel.isSaving)
                }
            } footer: {
                Text(viewModel.notificationFooter)
            }
            SaveRow(viewModel: viewModel) {
                await viewModel.save(server: useDevServer, requireNotificationAuthorization: true)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Lecture & torrents

private struct PlaybackPane: View {
    @Bindable var viewModel: SettingsViewModel
    let useDevServer: Bool

    var body: some View {
        Form {
            Section("Recherche & débridage") {
                Toggle("Activer la recherche et le débridage", isOn: $viewModel.torrentsEnabled)
                TextField("Prowlarr", text: $viewModel.prowlarrUrl, prompt: Text("http://localhost:9696"))
                SecureField("Clé API Prowlarr", text: $viewModel.prowlarrApiKey)
                SecureField("Clé API AllDebrid", text: $viewModel.allDebridApiKey)
            }
            Section {
                Picker("Qualité", selection: $viewModel.preferredQuality) {
                    Text("Indifférent").tag("")
                    Text("2160p").tag("2160p")
                    Text("1080p").tag("1080p")
                    Text("720p").tag("720p")
                }
                Picker("Langue de la release", selection: $viewModel.preferredLanguage) {
                    Text("Indifférent").tag("")
                    Text("VF").tag("VF")
                    Text("MULTI").tag("MULTI")
                    Text("VOSTFR").tag("VOSTFR")
                }
                Picker("Audio", selection: $viewModel.preferredAudioLanguage) {
                    Text("Automatique").tag("")
                    Text("Version originale").tag("original")
                    ForEach(TrackLanguage.all, id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker("Sous-titres", selection: $viewModel.preferredSubtitleLanguage) {
                    Text("Automatique").tag("")
                    Text("Désactivés").tag("off")
                    ForEach(TrackLanguage.all, id: \.code) { Text($0.name).tag($0.code) }
                }
            } header: {
                Text("Préférences de lecture")
            } footer: {
                Text("La lecture en un clic choisit une source en cache AllDebrid selon la qualité et la langue préférées. À l'ouverture du lecteur, l'audio et les sous-titres préférés sont sélectionnés.")
            }
            SaveRow(viewModel: viewModel) { await viewModel.save(server: useDevServer) }
        }
        .formStyle(.grouped)
    }
}

// MARK: - TMDB

private struct TMDBPane: View {
    @Bindable var viewModel: SettingsViewModel
    let useDevServer: Bool

    var body: some View {
        Form {
            Section {
                SecureField("Clé API", text: $viewModel.tmdbApiKey)
                TextField("URL", text: $viewModel.tmdbBaseUrl, prompt: Text("https://api.themoviedb.org/3"))
                TextField("Langue", text: $viewModel.tmdbLanguage, prompt: Text("fr-FR"))
            } footer: {
                Text("Laisser vide pour garder les valeurs par défaut.")
            }
            SaveRow(viewModel: viewModel) { await viewModel.save(server: useDevServer) }
        }
        .formStyle(.grouped)
    }
}

// MARK: - À propos

private struct AboutPane: View {
    let viewModel: SettingsViewModel
    @Environment(\.openURL) private var openURL

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "—") (\(info?["CFBundleVersion"] as? String ?? "—"))"
    }()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tracker").font(.title2.bold())
                        Text("Films et séries suivis").foregroundStyle(.secondary)
                        Text("Version \(Self.version)").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                Button {
                    Task { if let url = await viewModel.calendarSubscriptionURL() { openURL(url) } }
                } label: {
                    HStack {
                        Label("S'abonner au calendrier des sorties", systemImage: "calendar.badge.plus")
                        if viewModel.isSubscribingCalendar { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(viewModel.isSubscribingCalendar)
            } header: {
                Text("Calendrier")
            } footer: {
                Text(viewModel.calendarMessage ?? "Ajoute les sorties suivies à l'app Calendrier.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Enregistrement

private struct SaveRow: View {
    let viewModel: SettingsViewModel
    let action: () async -> Void

    var body: some View {
        Section {
            HStack {
                if let status = viewModel.statusMessage {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await action() }
                } label: {
                    if viewModel.isSaving { ProgressView().controlSize(.small) } else { Text("Enregistrer") }
                }
                .keyboardShortcut("s")
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSaving)
            }
        }
    }
}
