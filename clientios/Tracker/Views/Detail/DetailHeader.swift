//
//  DetailHeader.swift
//  Tracker
//
//  En-tête d'une fiche : image large étirable fondue vers le fond de page,
//  puis l'affiche qui chevauche son bas, avec le titre et les métadonnées.
//

import SwiftUI

struct DetailHeader: View {
    static let backdropHeight: CGFloat = 280
    /// Identifiant de la transition zoom affiche → plein écran.
    static let posterTransitionID = "poster"
    /// Débord de l'affiche sur l'image large.
    private static let posterOverlap: CGFloat = 54

    let title: String
    let posterPath: String?
    let backdropPath: String?
    let rating: Double?
    let typeLabel: String
    let releaseDate: String?
    let status: String?
    let posterNamespace: Namespace.ID
    @Binding var showingPoster: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Affiche à côté du titre ; en tailles d'accessibilité, au-dessus, pour
    /// que le titre garde toute la largeur et ne se coupe pas au milieu d'un mot.
    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 16))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StretchyBackdrop(path: backdropPath, height: Self.backdropHeight)

            layout {
                Button {
                    showingPoster = true
                } label: {
                    PosterImage(path: posterPath, cornerRadius: AppRadius.medium)
                        .frame(width: 106, height: 159)
                        .overlay {
                            RoundedRectangle(cornerRadius: AppRadius.medium, style: .continuous)
                                .strokeBorder(Color.appStroke.opacity(0.4), lineWidth: 0.5)
                        }
                        .matchedTransitionSource(id: Self.posterTransitionID, in: posterNamespace)
                }
                .buttonStyle(.pressableCard)
                .disabled(posterPath == nil)
                .accessibilityLabel("Voir l'affiche")

                VStack(alignment: .leading, spacing: 6) {
                    // Signature (DESIGN.md) : le titre de l'œuvre en New York.
                    // Pendant le chargement, un titre fantôme tient la place.
                    Text(title.isEmpty ? "Titre en chargement" : title)
                        .font(.title.weight(.semibold))
                        .fontDesign(.serif)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .redacted(reason: title.isEmpty ? .placeholder : [])

                    DetailMetaRow(rating: rating, typeLabel: typeLabel, releaseDate: releaseDate,
                                  status: status)
                }
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal)
            .padding(.top, -Self.posterOverlap)
        }
    }
}

/// Image large qui grandit quand on tire la page vers le bas et reste collée
/// au bord supérieur (comportement des fiches d'Apple Music).
private struct StretchyBackdrop: View {
    let path: String?
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let stretch = max(0, geo.frame(in: .scrollView).minY)
            // C'est le `Color` qui porte la taille et l'image est posée en
            // overlay : une image `scaledToFill` placée directement dans un
            // `frame` imposerait sa largeur intrinsèque au reste de la page.
            Color.appPlaceholder
                .overlay {
                    RemoteImage(url: TMDBService.backdropURL(path, size: "w1280")) {
                        Color.clear
                    }
                }
                .frame(width: geo.size.width, height: height + stretch)
                .overlay(alignment: .bottom) { BackdropFade() }
                .clipped()
                .offset(y: -stretch)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Fondu du bas de l'image vers le fond de page (dans les deux thèmes).
private struct BackdropFade: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: Color.appBackground.opacity(0.65), location: 0.55),
            .init(color: Color.appBackground, location: 1)
        ], startPoint: .top, endPoint: .bottom)
        .frame(height: 130)
    }
}

/// « ★ 7,8 · Série · 2024 », puis le statut de diffusion d'une série.
/// Un seul `Text` : il passe à la ligne en très grand texte au lieu d'être tronqué.
private struct DetailMetaRow: View {
    let rating: Double?
    let typeLabel: String
    let releaseDate: String?
    let status: String?

    /// Note au format localisé (virgule décimale en français).
    private var ratingText: String? {
        guard let rating, rating > 0 else { return nil }
        return rating.formatted(.number.precision(.fractionLength(1)))
    }

    private var line: Text {
        let rest = [typeLabel, releaseDate].compactMap { $0 }.joined(separator: " · ")
        if let ratingText {
            return Text("\(Image(systemName: "star.fill")) \(Text(ratingText).foregroundStyle(.primary)) · \(rest)")
        }
        return Text(rest)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            line
                .accessibilityLabel([ratingText.map { "Note \($0) sur 10" }, typeLabel, releaseDate]
                    .compactMap { $0 }.joined(separator: ", "))
            if let status {
                Text(status)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}
