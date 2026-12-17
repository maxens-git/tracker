//
//  DetailHeader.swift
//  Tracker
//
//  En-tête d'une fiche, sur le modèle de l'app TV : une grande image bord à
//  bord, étirable, qui monte sous la barre de navigation ; le titre (en New
//  York), les métadonnées et les genres reposent, centrés, sur un voile sombre
//  au bas de l'image. Le texte y reste blanc dans les deux thèmes.
//

import SwiftUI

struct DetailHeader: View {
    /// Hauteur de l'image : le haut de l'écran, comme les fiches de l'app TV.
    static let backdropHeight: CGFloat = 470

    let title: String
    let backdropPath: String?
    let posterPath: String?
    let rating: Double?
    let typeLabel: String
    let releaseDate: String?
    let status: String?
    let genres: [String]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        StretchyBackdrop(backdropPath: backdropPath, posterPath: posterPath,
                         height: Self.backdropHeight + (dynamicTypeSize.isAccessibilitySize ? 140 : 0))
            .overlay(alignment: .bottom) { caption }
    }

    private var caption: some View {
        VStack(spacing: 8) {
            Text(typeLabel.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.75))
                .accessibilityHidden(true)

            // Signature (DESIGN.md) : le titre de l'œuvre en New York.
            // Pendant le chargement, un titre fantôme tient la place.
            Text(title.isEmpty ? "Titre en chargement" : title)
                .font(.largeTitle.weight(.semibold))
                .fontDesign(.serif)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .redacted(reason: title.isEmpty ? .placeholder : [])

            DetailMetaRow(rating: rating, typeLabel: typeLabel, releaseDate: releaseDate,
                          status: status, genres: genres)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: AppLayout.readableMaxWidth)
    }
}

/// Image large qui grandit quand on tire la page vers le bas et reste collée
/// au bord supérieur. Sans image large, l'affiche floutée la remplace.
private struct StretchyBackdrop: View {
    let backdropPath: String?
    let posterPath: String?
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let stretch = max(0, geo.frame(in: .scrollView).minY)
            // C'est le `Color` qui porte la taille et l'image est posée en
            // overlay : une image `scaledToFill` placée directement dans un
            // `frame` imposerait sa largeur intrinsèque au reste de la page.
            Color.appPlaceholder
                .overlay { image }
                .frame(width: geo.size.width, height: height + stretch)
                .overlay { BackdropScrim() }
                .clipped()
                .offset(y: -stretch)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var image: some View {
        if backdropPath != nil {
            RemoteImage(url: TMDBService.backdropURL(backdropPath, size: "w1280")) {
                Color.clear
            }
        } else if posterPath != nil {
            RemoteImage(url: TMDBService.posterURL(posterPath, size: "w500")) {
                Color.clear
            }
            .blur(radius: 24)
        }
    }
}

/// Voile sombre : léger en haut (barre d'état et boutons de la barre), dense
/// en bas sous la légende. Le seul dégradé permis par DESIGN.md.
private struct BackdropScrim: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.4), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 130)
            Spacer(minLength: 0)
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(0.45), location: 0.45),
                .init(color: .black.opacity(1), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: 260)
        }
    }
}

/// « 2024 · ★ 7,8 · En cours », puis « Drame · Thriller ».
/// Des `Text` qui passent à la ligne en très grand texte au lieu d'être tronqués.
private struct DetailMetaRow: View {
    let rating: Double?
    let typeLabel: String
    let releaseDate: String?
    let status: String?
    let genres: [String]

    /// Note au format localisé (virgule décimale en français).
    private var ratingText: String? {
        guard let rating, rating > 0 else { return nil }
        return rating.formatted(.number.precision(.fractionLength(1)))
    }

    private var line: Text {
        let rest = [releaseDate, status].compactMap { $0 }.joined(separator: " · ")
        guard let ratingText else { return Text(rest) }
        let star = Text("\(Image(systemName: "star.fill")) \(ratingText)")
        return rest.isEmpty ? star : Text("\(Text(rest)) · \(star)")
    }

    var body: some View {
        VStack(spacing: 4) {
            line
                .monospacedDigit()
                .accessibilityLabel([typeLabel, releaseDate, ratingText.map { "Note \($0) sur 10" }, status]
                    .compactMap { $0 }.joined(separator: ", "))
            if !genres.isEmpty {
                Text(genres.prefix(3).joined(separator: " · "))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.white.opacity(0.85))
        .multilineTextAlignment(.center)
    }
}
