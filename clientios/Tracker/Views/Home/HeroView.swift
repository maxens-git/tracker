//
//  HeroView.swift
//  Tracker
//
//  Carrousel « à la une » en tête de l'accueil, comme l'app TV : des images
//  pleine largeur qui montent sous la barre de navigation, feuilletées page à
//  page (sans défilement automatique : pas de boucle, cf. DESIGN.md). Le titre
//  repose sur un voile sombre qui garantit le contraste ; l'image s'étire
//  quand on tire l'accueil vers le bas. Chaque page entière est le lien.
//

import SwiftUI

struct HeroCarousel: View {
    let items: [TMDBSearchResult]
    @State private var currentId: Int?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Hauteur rapportée à la largeur : presque carrée sur iPhone (les visuels
    /// de l'app TV occupent le haut de l'écran), panoramique sur iPad.
    private var heightRatio: CGFloat {
        if horizontalSizeClass == .compact {
            return dynamicTypeSize.isAccessibilitySize ? 1.35 : 1.12
        }
        return dynamicTypeSize.isAccessibilitySize ? 0.7 : 0.5
    }

    var body: some View {
        GeometryReader { geo in
            // Étirement au tirer-vers-le-bas : l'image grandit vers le haut.
            let stretch = max(0, geo.frame(in: .scrollView).minY)

            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { item in
                        HeroPage(item: item, stretch: stretch)
                            .frame(width: geo.size.width, height: geo.size.height + stretch)
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $currentId)
            .frame(height: geo.size.height + stretch)
            .offset(y: -stretch)
            .overlay(alignment: .bottom) {
                if items.count > 1 { pageDots }
            }
        }
        .containerRelativeFrame(.horizontal) { width, _ in width }
        .aspectRatio(1 / heightRatio, contentMode: .fit)
        .onAppear { if currentId == nil { currentId = items.first?.id } }
    }

    /// Points de page, discrets, sous la légende.
    private var pageDots: some View {
        HStack(spacing: 7) {
            ForEach(items) { item in
                Circle()
                    .fill(.white.opacity(item.id == (currentId ?? items.first?.id) ? 0.95 : 0.4))
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.bottom, 14)
        .animation(.smooth(duration: 0.2), value: currentId)
        .accessibilityHidden(true)
    }
}

private struct HeroPage: View {
    let item: TMDBSearchResult
    let stretch: CGFloat
    @Environment(\.zoomNamespace) private var zoomNamespace
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var route: MediaRoute { MediaRoute(tmdbId: item.id, type: item.mediaType, source: "hero") }

    var body: some View {
        NavigationLink(value: route) {
            Color.appPlaceholder
                .overlay {
                    RemoteImage(url: TMDBService.backdropURL(item.backdropPath, size: "w1280")
                        ?? TMDBService.posterURL(item.posterPath, size: "w780")) {
                        Image(systemName: "film")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay { contrastGradient }
                .overlay(alignment: .bottom) { caption }
                .clipped()
                .contentShape(Rectangle())
                .zoomSource(route, in: zoomNamespace)
        }
        // Pas d'enfoncement : une image bord à bord qui rétrécit laisserait
        // voir ses bords.
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Ouvre la fiche du média")
        .accessibilityAddTraits(.isButton)
    }

    /// Voile du haut (lisibilité de la barre d'état) et du bas (légende).
    private var contrastGradient: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.35), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 120 + stretch)
            Spacer(minLength: 0)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.35), location: 0.4),
                    .init(color: .black.opacity(1), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom)
                .frame(maxHeight: .infinity)
        }
    }

    /// Légende centrée, comme les visuels de l'app TV : catégorie, titre en
    /// New York, puis métadonnées. Toujours blanche, dans les deux thèmes.
    private var caption: some View {
        VStack(spacing: 6) {
            Text(item.mediaType.label.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.75))

            // Signature (DESIGN.md) : le titre de l'œuvre en New York.
            Text(item.displayTitle)
                .font(.largeTitle.weight(.semibold))
                .fontDesign(.serif)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)

            if !metaLine.isEmpty {
                Text(metaLine)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .monospacedDigit()
            }

            if !dynamicTypeSize.isAccessibilitySize,
               let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 520)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 24)
        // Place laissée aux points de page.
        .padding(.bottom, 36)
    }

    /// « 2024 · ★ 7,8 ».
    private var metaLine: String {
        [item.year, rating.map { "★ \($0)" }]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var rating: String? {
        guard let vote = item.voteAverage, vote > 0 else { return nil }
        return vote.formatted(.number.precision(.fractionLength(1)))
    }

    private var accessibilityLabel: String {
        [item.displayTitle, item.mediaType.label, item.year, rating.map { "note \($0) sur 10" }]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
