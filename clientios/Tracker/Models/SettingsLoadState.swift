//
//  SettingsLoadState.swift
//  Tracker
//
//  État de chargement du formulaire de réglages distants. Testé hors SwiftUI
//  par `clientios/Tests/settings-regressions`.
//

import Foundation

/// Associe chaque formulaire chargé à sa requête et à son serveur. Une ancienne
/// réponse ne peut ni réactiver l'enregistrement ni terminer un nouveau chargement.
struct SettingsLoadState {
    struct Request: Equatable {
        let id = UUID()
        let useDevServer: Bool
    }

    private(set) var loadedRequest: Request?
    private var pendingRequest: Request?

    var isLoading: Bool { pendingRequest != nil }

    func isReady(for server: Bool) -> Bool {
        !isLoading && loadedRequest?.useDevServer == server
    }

    mutating func invalidate() {
        loadedRequest = nil
        pendingRequest = nil
    }

    mutating func begin(server: Bool) -> Request {
        let request = Request(useDevServer: server)
        loadedRequest = nil
        pendingRequest = request
        return request
    }

    func isCurrent(_ request: Request, server: Bool) -> Bool {
        pendingRequest == request && request.useDevServer == server
    }

    mutating func finish(_ request: Request, server: Bool, succeeded: Bool) {
        guard isCurrent(request, server: server) else { return }
        pendingRequest = nil
        loadedRequest = succeeded ? request : nil
    }
}
