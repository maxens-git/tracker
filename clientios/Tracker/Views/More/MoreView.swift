//
//  MoreView.swift
//  Tracker
//
//  Onglet « Plus » : liste groupée de destinations secondaires — libellés
//  système, symboles monochromes, chevron automatique (cf. DESIGN.md : pas
//  d'icônes en pastilles colorées).
//

import SwiftUI

struct MoreView: View {
    // Piloté par les réglages : masque l'entrée Torrents quand la recherche
    // & le débridage sont désactivés. Persisté pour éviter un clignotement au
    // lancement, puis rafraîchi depuis le serveur à l'apparition de l'écran.
    @AppStorage(AppStorageKeys.torrentsEnabled) private var torrentsEnabled = true

    private enum Route: Hashable {
        case stats
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image("icon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 58, height: 58)
                        .clipShape(.rect(cornerRadius: 13, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.appStroke.opacity(0.4), lineWidth: 0.5)
                        }
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Tracker")
                            .font(.title3.weight(.semibold))
                        Text("Films et séries suivis")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }

            Section {
                row(icon: "ticket", title: "Séances",
                    subtitle: "Cinémas & horaires") { ShowtimesView() }

                if torrentsEnabled {
                    row(icon: "arrow.down.circle", title: "Torrents",
                        subtitle: "Recherche & débridage") { TorrentsView() }
                }

                row(icon: "clock.arrow.circlepath", title: "Activité",
                    subtitle: "Vos dernières actions") { ActivityView() }

                NavigationLink(value: Route.stats) {
                    rowLabel(icon: "chart.bar", title: "Statistiques",
                             subtitle: "Votre suivi en chiffres")
                }
            }

            Section {
                row(icon: "gearshape", title: "Réglages",
                    subtitle: "Serveur, accueil, notifications") { SettingsView() }

                row(icon: "doc.text.magnifyingglass", title: "Logs",
                    subtitle: "Journal système") { LogsView() }
            }
        }
        .navigationTitle("Plus")
        .navigationDestination(for: Route.self) { route in
            switch route {
            case .stats: StatsView()
            }
        }
        .task {
            if let settings = try? await APIService.shared.settings() {
                torrentsEnabled = settings.torrentsEnabled
            }
        }
    }

    private func row<Destination: View>(
        icon: String,
        title: String,
        subtitle: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            rowLabel(icon: icon, title: title, subtitle: subtitle)
        }
    }

    private func rowLabel(icon: String, title: String, subtitle: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    NavigationStack {
        MoreView().trackerNavigationDestinations()
    }
}
