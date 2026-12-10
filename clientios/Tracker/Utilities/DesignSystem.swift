//
//  DesignSystem.swift
//  Tracker
//
//  Vocabulaire visuel de l'app, aligné sur les Human Interface Guidelines :
//  - typographie San Francisco via les styles sémantiques (`.title3`, `.body`,
//    `.footnote`…) pour hériter du Dynamic Type ;
//  - couleurs sémantiques système (cf. `AppColors`) → mode clair / sombre gratuit ;
//  - conteneurs qui reprennent le rendu des `List(.insetGrouped)` : carte
//    `secondarySystemGroupedBackground`, coins continus de 12, séparateurs
//    encastrés ;
//  - contrôles standards (`.borderedProminent`, `.bordered`, `Menu`, `Picker`)
//    plutôt que des habillages maison.
//
//  Ces helpers n'existent que pour le contenu qui ne peut pas passer par une
//  `List` (rangées horizontales, en-tête d'une fiche). Partout ailleurs, on
//  utilise directement `List` / `Form`.
//

import SwiftUI

// MARK: - Tokens

/// Rayons d'angle alignés sur ceux du système (cellules groupées ≈ 10-12,
/// grandes surfaces ≈ 16).
enum AppRadius {
    static let small: CGFloat = 8     // vignettes, photogrammes
    static let medium: CGFloat = 12   // cartes, lignes groupées
    static let large: CGFloat = 20    // grandes surfaces (bannière), généreux comme iOS 26
}

/// Largeurs de lecture communes. Sur iPad, les contenus restent centrés et ne
/// s'étirent pas jusqu'aux bords ; sur iPhone ces plafonds sont transparents.
enum AppLayout {
    static let contentMaxWidth: CGFloat = 1_100
    static let readableMaxWidth: CGFloat = 760
}

private struct ContentColumn: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    func contentColumn(maxWidth: CGFloat = AppLayout.contentMaxWidth) -> some View {
        modifier(ContentColumn(maxWidth: maxWidth))
    }
}

// MARK: - Carte pressable

/// Retour au toucher des vignettes : la carte s'enfonce à peine sous le doigt,
/// sans rebond (cf. DESIGN.md, « pas de rebond »). Avec « Réduire les
/// animations », seule l'opacité change. À utiliser sur les `NavigationLink`
/// de cartes à la place de `.plain`.
struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressableCardBody(configuration: configuration)
    }
}

private struct PressableCardBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableCardStyle {
    static var pressableCard: PressableCardStyle { PressableCardStyle() }
}

// MARK: - En-tête de section

/// Titre de section d'un écran de contenu, avec une action facultative alignée
/// à droite (« Tout voir »), comme l'App Store ou l'app TV.
struct SectionHeader: View {
    let title: String
    var trailingLabel: String? = nil
    var trailingAction: (() -> Void)? = nil

    init(_ title: String,
         trailingLabel: String? = nil,
         trailingAction: (() -> Void)? = nil) {
        self.title = title
        self.trailingLabel = trailingLabel
        self.trailingAction = trailingAction
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            if let trailingLabel {
                Spacer(minLength: 12)
                Button(trailingLabel) { trailingAction?() }
                    .font(.subheadline.weight(.medium))
                    .disabled(trailingAction == nil)
            }
        }
    }
}

// MARK: - Rayon horizontal

/// Section « titre + rangée horizontale » (Reprendre, Distribution, Similaires…),
/// au comportement des étagères de l'App Store et de l'app TV :
/// - les marges passent par `contentMargins` : la première vignette s'aligne sur
///   le titre, mais le contenu défile jusqu'aux bords de l'écran ;
/// - le défilement s'arrête sur une vignette (`.viewAligned`) au lieu d'une
///   position arbitraire ;
/// - `scrollClipDisabled` laisse déborder les ombres des cartes, qu'un
///   `ScrollView` couperait net en haut et en bas.
struct Shelf<Content: View>: View {
    let title: String
    var spacing: CGFloat = 14
    @ViewBuilder let content: () -> Content

    init(_ title: String, spacing: CGFloat = 14, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title)
                .padding(.horizontal)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    content()
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollClipDisabled()
        }
    }
}

// MARK: - Cartes

private struct CardBackground: ViewModifier {
    var cornerRadius: CGFloat = AppRadius.medium
    var padding: CGFloat? = nil

    func body(content: Content) -> some View {
        content
            .padding(padding ?? 0)
            .background(Color.appSurface,
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.appStroke.opacity(0.35), lineWidth: 0.5)
            }
    }
}

extension View {
    /// Pose le contenu sur une carte au rendu d'une cellule de liste groupée.
    /// Passer `padding:` pour rembourrer le contenu en même temps.
    func cardBackground(cornerRadius: CGFloat = AppRadius.medium, padding: CGFloat? = nil) -> some View {
        modifier(CardBackground(cornerRadius: cornerRadius, padding: padding))
    }
}

/// Groupe de lignes dans une seule carte, séparées par des filets encastrés :
/// le rendu d'une section de `List(.insetGrouped)`, utilisable hors `List`.
struct CardGroup<Content: View>: View {
    var cornerRadius: CGFloat = AppRadius.medium
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .cardBackground(cornerRadius: cornerRadius)
    }
}

/// Séparateur entre deux lignes d'un `CardGroup` (encastré comme dans une liste).
struct RowDivider: View {
    var leadingInset: CGFloat = 16

    var body: some View {
        Divider()
            .padding(.leading, leadingInset)
    }
}

// MARK: - Étiquettes

/// Étiquette capsule pour un genre / tag, dans le gris de remplissage système.
struct TagChip: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.subheadline)
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(.tertiarySystemFill), in: .capsule)
    }
}

// MARK: - Badge lecture

/// Pastille lecture posée sur la vignette d'une bande-annonce (qui se lance
/// vraiment). Matériau standard et non Liquid Glass : le verre
/// est réservé à la couche flottante, pas au contenu (cf. DESIGN.md).
struct PlayBadge: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.subheadline)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.ultraThinMaterial, in: .circle)
            .environment(\.colorScheme, .dark)
            .accessibilityHidden(true)
    }
}

// MARK: - Jauge de progression

/// Fine capsule de progression posée au bas d'une vignette (comme l'app TV) :
/// à encastrer avec un peu de marge pour un rendu flottant et élégant.
///
/// Le fond sombre par défaut est fait pour reposer sur une image ; sur une carte,
/// passer `track: Color(.tertiarySystemFill)`.
struct ProgressStripe: View {
    let progress: Double
    var height: CGFloat = 4
    var tint: Color = .white
    var track: Color = .black.opacity(0.35)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(tint)
                    // Jamais plus étroite que sa hauteur : la capsule reste ronde.
                    .frame(width: max(geo.size.width * min(max(progress, 0), 1), height))
            }
        }
        .frame(height: height)
    }
}
