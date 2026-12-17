//
//  SettingsViewModel.swift
//  Tracker
//
//  Formulaire des réglages distants (notifications, débridage, TMDB) et
//  actions associées : chargement, enregistrement, autorisation des
//  notifications locales, abonnement au calendrier.
//
//  Le serveur ciblé (`useDevServer`) reste une préférence `@AppStorage` de la
//  vue : il est passé à chaque appel, ce qui permet à `SettingsLoadState` de
//  rejeter une réponse arrivée après un changement de serveur.
//

import Foundation
import UserNotifications

@Observable
final class SettingsViewModel {
    // MARK: Formulaire

    var notificationDelivery = NotificationDelivery.disabled
    var ntfyUrl = ""
    var ntfyTopic = ""
    var ntfyToken = ""
    var notifyDaysAhead = 1
    var notificationTime = SettingsViewModel.makeNotificationTime(hour: 9, minute: 0)
    /// Persistée localement : pilote la visibilité de l'onglet Torrents
    /// (`MoreView` l'observe via `@AppStorage`).
    var torrentsEnabled = UserDefaults.standard.object(forKey: AppStorageKeys.torrentsEnabled) as? Bool ?? true {
        didSet { UserDefaults.standard.set(torrentsEnabled, forKey: AppStorageKeys.torrentsEnabled) }
    }
    var prowlarrUrl = ""
    var prowlarrApiKey = ""
    var allDebridApiKey = ""
    /// Lecture en un clic : qualité / langue préférées ("" = aucune préférence).
    var preferredQuality = ""
    var preferredLanguage = ""
    /// Pistes du lecteur ("" = automatique).
    var preferredAudioLanguage = ""
    var preferredSubtitleLanguage = ""
    var tmdbApiKey = ""
    var tmdbBaseUrl = ""
    var tmdbLanguage = ""

    // MARK: État

    private(set) var localAuthorizationStatus = UNAuthorizationStatus.notDetermined
    private(set) var loadState = SettingsLoadState()
    private(set) var loadError: String?
    private(set) var isSaving = false
    private(set) var isSubscribingCalendar = false
    /// Résultat du dernier enregistrement / test, affiché sous la section Notifications.
    private(set) var statusMessage: String?
    private(set) var calendarMessage: String?

    private let api = APIService.shared
    private let notifications = LocalNotificationService.shared

    // MARK: Dérivés

    func canEdit(server: Bool) -> Bool {
        loadState.isReady(for: server) && !isSaving
    }

    var canUseLocalNotifications: Bool {
        switch localAuthorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    var localAuthorizationLabel: String {
        switch localAuthorizationStatus {
        case .notDetermined: "À demander"
        case .denied: "Refusée"
        case .authorized: "Autorisée"
        case .provisional: "Provisoire"
        case .ephemeral: "Temporaire"
        @unknown default: "Inconnue"
        }
    }

    var notificationFooter: String {
        if let statusMessage { return statusMessage }
        return switch notificationDelivery {
        case .disabled: "Aucune notification de sortie ne sera envoyée."
        case .ntfy: "Le serveur contrôle les sorties et les envoie via ntfy."
        case .tracker: "Tracker programme une alerte locale pour chaque film, saison et épisode daté lors de la synchronisation."
        }
    }

    // MARK: Serveur

    /// À appeler avant de changer de serveur : invalide immédiatement le
    /// formulaire, y compris lors d'un aller-retour rapide prod/dev.
    func prepareServerSwitch() {
        loadState.invalidate()
        loadError = nil
        statusMessage = nil
    }

    // MARK: Chargement

    func loadIfNeeded(server: Bool) async {
        guard !loadState.isReady(for: server) else { return }
        await load(server: server)
    }

    func load(server: Bool) async {
        let request = loadState.begin(server: server)
        loadError = nil
        statusMessage = nil
        defer { loadState.finish(request, server: server, succeeded: false) }
        do {
            let settings = try await api.settings(forceRefresh: true)
            guard !Task.isCancelled, loadState.isCurrent(request, server: server) else { return }
            apply(settings)
            loadState.finish(request, server: server, succeeded: true)
        } catch {
            guard loadState.isCurrent(request, server: server) else { return }
            if !error.isCancellation { loadError = error.localizedDescription }
        }
    }

    private func apply(_ settings: AppSettingsDTO) {
        if NotificationPreferences.savedDelivery == .tracker {
            notificationDelivery = .tracker
        } else {
            notificationDelivery = settings.ntfyEnabled ? .ntfy : .disabled
        }
        ntfyUrl = settings.ntfyUrl ?? ""
        ntfyTopic = settings.ntfyTopic ?? ""
        ntfyToken = settings.ntfyToken ?? ""
        notifyDaysAhead = settings.notifyDaysAhead
        notificationTime = Self.makeNotificationTime(hour: settings.notificationHour,
                                                     minute: settings.notificationMinute)
        torrentsEnabled = settings.torrentsEnabled
        prowlarrUrl = settings.prowlarrUrl ?? ""
        prowlarrApiKey = settings.prowlarrApiKey ?? ""
        allDebridApiKey = settings.allDebridApiKey ?? ""
        preferredQuality = settings.preferredQuality ?? ""
        preferredLanguage = settings.preferredLanguage ?? ""
        preferredAudioLanguage = settings.preferredAudioLanguage ?? ""
        preferredSubtitleLanguage = settings.preferredSubtitleLanguage ?? ""
        tmdbApiKey = settings.tmdbApiKey ?? ""
        tmdbBaseUrl = settings.tmdbBaseUrl ?? ""
        tmdbLanguage = settings.tmdbLanguage ?? ""
        AppConfig.setTmdbOverrides(apiKey: settings.tmdbApiKey,
                                   baseURL: settings.tmdbBaseUrl,
                                   language: settings.tmdbLanguage)
    }

    // MARK: Enregistrement

    func save(server: Bool, requireNotificationAuthorization: Bool = false) async {
        guard canEdit(server: server), let loadedRequest = loadState.loadedRequest else { return }
        isSaving = true
        defer { isSaving = false }

        /// Le formulaire enregistré est-il toujours celui affiché ?
        func stillCurrent() -> Bool {
            loadState.loadedRequest == loadedRequest && server == loadedRequest.useDevServer
        }

        if requireNotificationAuthorization,
           notificationDelivery == .tracker,
           !(await ensureLocalAuthorization()) {
            statusMessage = "Autorisez les notifications Tracker dans les réglages iOS avant d’enregistrer."
            Haptics.warning()
            return
        }

        guard stillCurrent() else { return }

        do {
            let savedSettings = try await api.updateSettings(makeDTO())
            guard stillCurrent() else { return }
            AppConfig.setTmdbOverrides(apiKey: tmdbApiKey, baseURL: tmdbBaseUrl, language: tmdbLanguage)
            NotificationPreferences.delivery = notificationDelivery

            if notificationDelivery == .tracker, canUseLocalNotifications {
                let count = try await NotificationSyncService.shared.sync(settings: savedSettings,
                                                                          forceRefresh: true)
                guard stillCurrent() else { return }
                let plural = count == 1 ? "" : "s"
                statusMessage = "Réglages enregistrés · \(count) notification\(plural) programmée\(plural)."
            } else if notificationDelivery == .tracker {
                statusMessage = "Réglages enregistrés · notifications Tracker non autorisées dans iOS."
            } else {
                await notifications.cancelAllReleases()
                guard stillCurrent() else { return }
                statusMessage = "Réglages enregistrés."
            }
            Haptics.success()
        } catch {
            guard stillCurrent() else { return }
            if !error.isCancellation { statusMessage = error.localizedDescription }
            Haptics.error()
        }
    }

    private func makeDTO() -> AppSettingsDTO {
        let components = Calendar.current.dateComponents([.hour, .minute], from: notificationTime)
        return AppSettingsDTO(
            ntfyEnabled: notificationDelivery == .ntfy,
            ntfyUrl: ntfyUrl.trimmedOrNil,
            ntfyTopic: ntfyTopic.trimmedOrNil,
            ntfyToken: ntfyToken.trimmedOrNil,
            notifyDaysAhead: notifyDaysAhead,
            notificationHour: components.hour ?? 9,
            notificationMinute: components.minute ?? 0,
            torrentsEnabled: torrentsEnabled,
            prowlarrUrl: prowlarrUrl.trimmedOrNil,
            prowlarrApiKey: prowlarrApiKey.trimmedOrNil,
            allDebridApiKey: allDebridApiKey.trimmedOrNil,
            tmdbApiKey: tmdbApiKey.trimmedOrNil,
            tmdbBaseUrl: tmdbBaseUrl.trimmedOrNil,
            tmdbLanguage: tmdbLanguage.trimmedOrNil,
            updatedAt: nil,
            iosLocalNotificationsEnabled: notificationDelivery == .tracker,
            preferredQuality: preferredQuality,
            preferredLanguage: preferredLanguage,
            preferredAudioLanguage: preferredAudioLanguage,
            preferredSubtitleLanguage: preferredSubtitleLanguage)
    }

    // MARK: Notifications locales

    func refreshLocalAuthorizationStatus() async {
        localAuthorizationStatus = await notifications.authorizationStatus()
    }

    @discardableResult
    func ensureLocalAuthorization() async -> Bool {
        await refreshLocalAuthorizationStatus()
        if localAuthorizationStatus == .notDetermined {
            do {
                _ = try await notifications.requestAuthorization()
                await refreshLocalAuthorizationStatus()
            } catch {
                statusMessage = error.localizedDescription
                return false
            }
        }
        return canUseLocalNotifications
    }

    func sendTestNotification() async {
        guard await ensureLocalAuthorization() else {
            statusMessage = "Les notifications Tracker ne sont pas autorisées."
            Haptics.warning()
            return
        }
        do {
            try await notifications.sendTestNotification()
            statusMessage = "Notification de test programmée."
            Haptics.success()
        } catch {
            statusMessage = error.localizedDescription
            Haptics.error()
        }
    }

    // MARK: Calendrier

    /// Récupère l'URL `webcal://` d'abonnement auprès du backend. La vue
    /// l'ouvre, ce qui propose l'ajout du calendrier dans l'app Calendrier.
    func calendarSubscriptionURL() async -> URL? {
        guard !isSubscribingCalendar else { return nil }
        isSubscribingCalendar = true
        defer { isSubscribingCalendar = false }
        do {
            let info = try await api.calendarInfo(forceRefresh: true)
            guard let url = URL(string: info.webcalUrl) else {
                calendarMessage = "URL de calendrier invalide."
                return nil
            }
            Haptics.success()
            return url
        } catch {
            if !error.isCancellation { calendarMessage = error.localizedDescription }
            Haptics.error()
            return nil
        }
    }

    private static func makeNotificationTime(hour: Int, minute: Int) -> Date {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        components.hour = min(max(hour, 0), 23)
        components.minute = min(max(minute, 0), 59)
        return Calendar.current.date(from: components) ?? .now
    }
}

private extension String {
    /// Valeur nettoyée, ou `nil` si vide : le serveur garde alors sa valeur par défaut.
    var trimmedOrNil: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
