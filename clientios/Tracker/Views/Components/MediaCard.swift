//
//  MediaCard.swift
//  Tracker
//
//  Vignette d'un média (affiche + titre) utilisée dans les grilles et les
//  rangées horizontales, dans l'esprit des collections de l'app TV : affiche
//  aux coins arrondis, titre en `footnote`, complément en `caption` secondaire.
//

import SwiftUI

struct MediaCard: View {
    let posterPath: String?
    let title: String
    var subtitle: String?
    /// Coche « vu » posée sur l'affiche quand le média est déjà vu.
    var seen: Bool = false
    /// Nombre de visionnages : affiché à côté de la coche à partir de 2.
    var watchCount: Int = 0
    /// Titre et année sous l'affiche. Les étagères les masquent, comme l'app
    /// TV : l'affiche porte déjà le titre, VoiceOver le lit toujours.
    var showsCaption: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterImage(path: posterPath)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if seen { seenBadge }
                }
                // Un filet suffit à détacher l'affiche du fond (pas d'ombre
                // portée sur le contenu, cf. DESIGN.md).
                .overlay {
                    RoundedRectangle(cornerRadius: AppRadius.small, style: .continuous)
                        .strokeBorder(Color.appStroke.opacity(0.3), lineWidth: 0.5)
                }

            if showsCaption {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.primary)

                Text(subtitle ?? " ")
                    .font(.caption)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.secondary)
            }
        }
        // La carte se cale en haut de sa cellule : l'affiche reste alignée d'une
        // vignette à l'autre, et l'espace libre des titres courts passe en bas.
        .frame(maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        [title, subtitle, seen ? (watchCount > 1 ? "vu \(watchCount) fois" : "vu") : nil].compactMap { $0 }.joined(separator: ", ")
    }

    /// Pastille « vu » : coche blanche sur pastille verte, posée sur l'affiche.
    @ViewBuilder
    private var seenBadge: some View {
        if watchCount > 1 {
            Label("×\(watchCount)", systemImage: "checkmark")
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.appGreen, in: .capsule)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                .padding(6)
        } else {
            Image(systemName: "checkmark.circle.fill")
                .font(.body)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color.appGreen)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                .padding(6)
        }
    }
}

/// Grille adaptative réutilisée par Home / Recherche / Détail de liste.
struct MediaGrid<Content: View>: View {
    let columns = [GridItem(.adaptive(minimum: 112, maximum: 180), spacing: 16)]
    /// Espacement vertical entre les rangées.
    var spacing: CGFloat = 20
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVGrid(columns: columns, spacing: spacing) {
            content()
        }
        .padding(.horizontal)
        .contentColumn()
    }
}
