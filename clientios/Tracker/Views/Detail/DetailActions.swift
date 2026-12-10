//
//  DetailActions.swift
//  Tracker
//
//  Rangée d'actions d'une fiche : « Marquer vu », la seule action teintée
//  (qui s'efface en bouton neutre une fois le média vu), le menu des
//  visionnages, puis les bascules secondaires en pastilles rondes de 44 pt —
//  l'état actif se lit dans le glyphe rempli, jamais dans la seule couleur.
//  Pas de Liquid Glass ici : ce sont des contrôles posés sur le contenu.
//

import SwiftUI

struct DetailActions: View {
    let viewModel: MediaDetailViewModel
    @Binding var watchHistoryTarget: WatchHistoryTarget?

    @State private var showingListPicker = false

    /// Tant que l'état utilisateur n'est pas lu, la rangée est un squelette
    /// inerte : sinon « Marquer vu » s'afficherait teinté puis basculerait sur
    /// « Vu », et un tap trop tôt inverserait un état inconnu.
    private var isReady: Bool { viewModel.hasLoadedState }

    var body: some View {
        // Une ligne si elle tient ; sinon (très grand texte) « Marquer vu »
        // pleine largeur au-dessus des icônes. Aucun enfant ne peut ainsi
        // élargir la page au-delà de l'écran.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                seenButton
                icons
            }
            VStack(alignment: .leading, spacing: 12) {
                seenButton
                icons
            }
        }
        .padding(.horizontal)
        .redacted(reason: isReady ? [] : .placeholder)
        .disabled(!isReady)
        .animation(.smooth, value: isReady)
        .sheet(isPresented: $showingListPicker) {
            ListPickerSheet(viewModel: viewModel)
        }
    }

    private var seenButton: some View {
        SeenButton(seen: viewModel.seen,
                   watchCount: viewModel.watchCount,
                   pending: viewModel.seenPending,
                   isReady: isReady) {
            await viewModel.toggleSeen()
        }
    }

    private var icons: some View {
        HStack(spacing: 8) {
            WatchHistoryMenu(viewModel: viewModel, watchHistoryTarget: $watchHistoryTarget)
            IconToggle(title: "J'aime", systemImage: "heart",
                       isActive: viewModel.liked, isBusy: viewModel.likedPending) {
                await viewModel.toggleLiked()
            }
            IconToggle(title: "À voir", systemImage: "bookmark",
                       isActive: viewModel.inWatchlist, isBusy: viewModel.watchlistPending) {
                await viewModel.toggleWatchlist()
            }
            if !viewModel.customLists.isEmpty {
                let inAnyList = viewModel.isInAnyCustomList
                IconToggle(title: "Listes",
                           systemImage: inAnyList ? "text.badge.checkmark" : "text.badge.plus",
                           isActive: inAnyList, fillsWhenActive: false) {
                    showingListPicker = true
                }
            }
        }
        // Les glyphes s'arrêtent à XXXL (≈ 60 pt par pastille), comme les
        // barres d'outils système : quatre pastilles tiennent toujours en largeur.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .fixedSize()
    }
}

/// « Marquer vu » : bouton proéminent tant que le média n'est pas vu, puis
/// bouton neutre avec coche verte une fois fait. Il prend la largeur restante
/// de la rangée, sur une seule ligne.
///
/// La bascule est optimiste (le modèle applique le nouvel état tout de suite) :
/// pendant l'envoi, on montre donc déjà le nouvel état, et seul le glyphe cède
/// la place à un petit indicateur — le texte et la largeur ne bougent pas.
private struct SeenButton: View {
    let seen: Bool
    let watchCount: Int
    let pending: Bool
    let isReady: Bool
    let action: () async -> Void

    var body: some View {
        Group {
            // Squelette neutre avant lecture de l'état : jamais d'ambre qui
            // s'éteindrait aussitôt pour un média déjà vu.
            if seen || !isReady {
                Button(action: run) { label }
                    .buttonStyle(.bordered)
                    .tint(.secondary)
            } else {
                Button(action: run) { label }
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        // Pas de `.disabled` pendant l'envoi : il griserait le nouvel état qu'on
        // vient d'appliquer. Le modèle ignore de toute façon les taps répétés.
        .allowsHitTesting(!pending)
        .animation(.snappy, value: seen)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(pending ? "Enregistrement…" : "")
        .accessibilityAddTraits(seen ? .isSelected : [])
    }

    private func run() {
        Task { await action() }
    }

    private var title: String {
        guard seen else { return "Marquer vu" }
        return watchCount > 1 ? "Vu ×\(watchCount)" : "Vu"
    }

    private var accessibilityLabel: String {
        guard isReady else { return "Chargement" }
        guard seen else { return "Marquer comme vu" }
        return watchCount > 1 ? "Vu, \(watchCount) visionnages" : "Vu"
    }

    private var label: some View {
        HStack(spacing: 6) {
            ZStack {
                // Le glyphe garde sa place sous l'indicateur : la largeur est stable.
                Image(systemName: seen ? "checkmark.circle.fill" : "checkmark.circle")
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(pending ? 0 : 1)
                if pending {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            Text(title)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        // Vert « vu » (toujours doublé de la coche). Sinon, aucune couleur
        // imposée : le style du bouton choisit (blanc sur ambre, gris neutre).
        .foregroundStyle(seen ? AnyShapeStyle(Color.appGreen) : AnyShapeStyle(.foreground))
    }
}

/// Pastille ronde de 44 pt (minimum HIG) sur fond de remplissage système :
/// taille prévisible quel que soit le style de bouton, qui grandit avec
/// Dynamic Type pour contenir son glyphe.
private struct CircleIcon<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @ScaledMetric(relativeTo: .subheadline) private var size: CGFloat = 44

    var body: some View {
        content()
            .font(.subheadline.weight(.semibold))
            .frame(width: max(size, 44), height: max(size, 44))
            .background(Color(.tertiarySystemFill), in: .circle)
            .contentShape(.circle)
    }
}

/// Revisionnages : ajout rapide daté d'aujourd'hui, ou historique complet
/// (ajout à une date passée, suppression d'un visionnage).
private struct WatchHistoryMenu: View {
    let viewModel: MediaDetailViewModel
    @Binding var watchHistoryTarget: WatchHistoryTarget?

    var body: some View {
        Menu {
            Button(viewModel.seen ? "Revu aujourd'hui" : "Vu aujourd'hui", systemImage: "plus.circle") {
                Task { await viewModel.addWatchNow() }
            }
            .disabled(viewModel.quickWatchPending)

            Button("Historique des visionnages", systemImage: "clock.arrow.circlepath") {
                watchHistoryTarget = viewModel.mediaWatchTarget
            }
        } label: {
            CircleIcon {
                // Ajout rapide non optimiste : l'indicateur remplace le glyphe,
                // dans la même pastille (taille fixe, rien ne bouge autour).
                if viewModel.quickWatchPending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(.primary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Visionnages")
        .accessibilityValue(viewModel.quickWatchPending ? "Enregistrement…" : "")
    }
}

/// Bascule ronde neutre : glyphe rempli et teinté d'accent quand l'état est
/// actif (la forme porte l'état, la couleur ne fait que le souligner).
///
/// Bascule optimiste : le glyphe prend tout de suite son nouvel état et reste
/// atténué le temps de l'envoi, au lieu d'être remplacé par un indicateur
/// (qui ferait croire que l'action n'a pas encore eu lieu).
private struct IconToggle: View {
    let title: String
    let systemImage: String
    let isActive: Bool
    var isBusy: Bool = false
    var fillsWhenActive: Bool = true
    let action: () async -> Void

    var body: some View {
        Button { Task { await action() } } label: {
            CircleIcon {
                Image(systemName: isActive && fillsWhenActive ? systemImage + ".fill" : systemImage)
                    .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(isBusy ? 0.45 : 1)
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isBusy)
        .animation(.snappy, value: isActive)
        .animation(.smooth, value: isBusy)
        .accessibilityLabel(title)
        .accessibilityValue(isBusy ? "Enregistrement…" : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Feuille de sélection : ajoute / retire le média de chaque liste personnalisée.
private struct ListPickerSheet: View {
    let viewModel: MediaDetailViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(viewModel.customLists) { list in
                Button {
                    Task { await viewModel.toggleList(list.id) }
                } label: {
                    LabeledContent(list.name) {
                        if viewModel.listPendingId == list.id {
                            ProgressView()
                        } else if viewModel.isInList(list.id) {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.tint)
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .disabled(viewModel.listPendingId == list.id)
                .accessibilityAddTraits(viewModel.isInList(list.id) ? .isSelected : [])
            }
            .navigationTitle("Ajouter à une liste")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK", role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
