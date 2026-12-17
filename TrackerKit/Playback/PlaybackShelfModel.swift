//
//  PlaybackShelfModel.swift
//  Tracker
//
//  Lectures en cours (« Continuer la lecture »), communes à iOS et macOS.
//

import Foundation
import Observation

/// Lectures en cours, chargées par l'accueil (la rangée n'existe que si la liste n'est pas vide).
@Observable
final class PlaybackShelfModel {
    private(set) var items: [PlaybackProgress] = []

    func load() async {
        guard let list = try? await APIService.shared.playbackInProgress() else { return }
        items = list
    }

    func remove(_ item: PlaybackProgress) async {
        let previous = items
        items.removeAll { $0.id == item.id }
        do {
            try await APIService.shared.deletePlaybackProgress(id: item.id)
        } catch {
            items = previous
            Haptics.error()
        }
    }
}
