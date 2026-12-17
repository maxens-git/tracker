//
//  Components.swift
//  TrackerMac
//
//  Briques visuelles communes : images TMDB, vignettes au survol, étagères
//  horizontales, en-têtes de section, étiquettes et alertes d'erreur.
//

import SwiftUI

// MARK: - Images

/// Image distante avec fondu à l'arrivée et repli discret.
struct RemoteImage: View {
    let url: URL?
    var systemImage = "film"
    var contentMode: ContentMode = .fill

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            case .failure:
                placeholder.overlay {
                    Image(systemName: systemImage).font(.title2).foregroundStyle(.tertiary)
                }
            default:
                placeholder
            }
        }
    }

    private var placeholder: some View {
        Rectangle().fill(.quaternary.opacity(0.6))
    }
}

/// Affiche 2:3 aux coins arrondis.
struct PosterImage: View {
    let path: String?
    var size = "w342"
    var cornerRadius: CGFloat = 10

    var body: some View {
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay { RemoteImage(url: TMDBService.posterURL(path, size: size)) }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
            }
    }
}

// MARK: - Survol

/// Légère élévation au survol, pour tout ce qui est cliquable.
struct HoverLift: ViewModifier {
    var scale: CGFloat = 1.03
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering ? scale : 1)
            .shadow(color: .black.opacity(hovering ? 0.35 : 0.15), radius: hovering ? 14 : 4, y: hovering ? 8 : 2)
            .animation(.spring(duration: 0.25, bounce: 0.2), value: hovering)
            .onHover { hovering = $0 }
            .pointerStyle(.link)
    }
}

extension View {
    func hoverLift(_ scale: CGFloat = 1.03) -> some View { modifier(HoverLift(scale: scale)) }
}

// MARK: - Vignettes

/// Vignette d'affiche : titre, sous-titre, pastille « vu ».
struct MediaTile: View {
    let title: String
    var subtitle: String?
    let posterPath: String?
    var seen = false
    var badge: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            PosterImage(path: posterPath)
                .overlay(alignment: .topTrailing) {
                    if seen {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .green)
                            .shadow(radius: 3)
                            .padding(7)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: .capsule)
                            .padding(7)
                    }
                }
                .hoverLift()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// Vignette d'un résultat TMDB, qui ouvre la fiche.
struct PosterCard: View {
    let result: TMDBSearchResult
    var seen = false

    var body: some View {
        NavigationLink(value: MediaRoute(tmdbId: result.id, type: result.mediaType)) {
            MediaTile(title: result.displayTitle,
                      subtitle: [result.year, result.mediaType == .tv ? "Série" : "Film"].compactMap { $0 }
                        .joined(separator: " · "),
                      posterPath: result.posterPath, seen: seen)
        }
        .buttonStyle(.plain)
    }
}

/// Grille adaptative d'affiches.
struct PosterGrid: View {
    let results: [TMDBSearchResult]
    var isSeen: (TMDBSearchResult) -> Bool = { _ in false }

    var body: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 26) {
            ForEach(results, id: \.uniqueKey) { result in
                PosterCard(result: result, seen: isSeen(result))
            }
        }
    }

    static let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 20, alignment: .top)]
}

// MARK: - Étagères

/// Rangée horizontale avec titre et flèches de défilement au survol.
struct Shelf<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: () -> Content

    @State private var position = ScrollPosition(edge: .leading)
    @State private var hovering = false
    @State private var offset: CGFloat = 0
    @State private var viewport: CGFloat = 0
    @State private var contentWidth: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title, subtitle: subtitle)
                .padding(.horizontal, Metrics.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 18) {
                    content()
                }
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.never)
            .scrollPosition($position)
            .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                [geometry.contentOffset.x, geometry.containerSize.width, geometry.contentSize.width]
            } action: { _, values in
                offset = values[0]; viewport = values[1]; contentWidth = values[2]
            }
            .overlay(alignment: .leading) { arrow("chevron.left", visible: offset > 4, direction: -1) }
            .overlay(alignment: .trailing) {
                arrow("chevron.right", visible: offset + viewport < contentWidth - 4, direction: 1)
            }
            .onHover { hovering = $0 }
        }
    }

    private func arrow(_ symbol: String, visible: Bool, direction: CGFloat) -> some View {
        Button {
            let target = min(max(0, offset + direction * viewport * 0.85), max(0, contentWidth - viewport))
            withAnimation(.smooth(duration: 0.45)) { position.scrollTo(x: target) }
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .frame(width: 38, height: 38)
                .background(.regularMaterial, in: .circle)
                .shadow(radius: 6)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .opacity(hovering && visible ? 1 : 0)
        .animation(.easeInOut(duration: 0.15), value: hovering && visible)
    }
}

/// Étagère d'affiches TMDB.
struct MediaShelf: View {
    let title: String
    let results: [TMDBSearchResult]
    var isSeen: (TMDBSearchResult) -> Bool = { _ in false }

    var body: some View {
        if !results.isEmpty {
            Shelf(title: title) {
                ForEach(results, id: \.uniqueKey) { result in
                    PosterCard(result: result, seen: isSeen(result))
                        .frame(width: 160)
                }
            }
        }
    }
}

// MARK: - Mise en page

enum Metrics {
    /// Marge horizontale des pages.
    static let margin: CGFloat = 32
}

struct SectionHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory

    init(_ title: String, subtitle: String? = nil, @ViewBuilder accessory: @escaping () -> Accessory) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.weight(.bold))
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            accessory()
        }
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

/// Carte à fond de matériau pour regrouper un bloc de contenu.
struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.separator.opacity(0.5), lineWidth: 0.5)
            }
    }
}

// MARK: - Boutons

/// Bouton principal « Regarder » sur une image : capsule blanche, texte noir.
struct PlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.black)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(.white.opacity(configuration.isPressed ? 0.75 : hovering ? 0.92 : 1), in: .capsule)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 }
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Étiquettes

/// Étiquettes d'une release (2160p, HDR, VF…).
struct ReleaseTagsView: View {
    let release: ReleaseInfo

    var body: some View {
        FlowRow(spacing: 4) {
            ForEach(release.tags, id: \.label) { tag in
                Text(tag.label)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tag.strong ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                                in: .rect(cornerRadius: 4))
                    .foregroundStyle(tag.strong ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
        }
    }
}

/// Pastille de filtre (activée / désactivée).
struct FilterChip: View {
    let label: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.15), value: isOn)
    }
}

// MARK: - Erreurs

extension View {
    /// Alerte d'erreur liée à un message optionnel.
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("Une erreur est survenue", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

// MARK: - Formats

enum Formats {
    static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()

    static func runtime(_ minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        return minutes >= 60 ? String(format: "%d h %02d", minutes / 60, minutes % 60) : "\(minutes) min"
    }
}
