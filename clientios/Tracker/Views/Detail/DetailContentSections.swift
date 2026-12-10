//
//  DetailContentSections.swift
//  Tracker
//
//  Sections de contenu d'une fiche : genres, synopsis, chiffres financiers,
//  et les étagères horizontales (bandes-annonces, distribution, similaires).
//  Chacune reçoit uniquement les valeurs qu'elle affiche.
//

import SwiftUI

// MARK: - Genres

struct GenresRow: View {
    let genres: [TMDBGenre]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(genres) { genre in
                    TagChip(label: genre.name)
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 16, for: .scrollContent)
    }
}

// MARK: - Notes externes

/// Notes IMDb, Rotten Tomatoes, Metacritic… (MDBList), en bandeau
/// d'informations façon App Store : des colonnes séparées par un filet, sans
/// fond de carte. Logo et nom court en tête, la note dans son échelle native
/// au centre, le nombre de votes en pied. Toucher une colonne ouvre la fiche
/// sur le site de la source.
struct RatingsRow: View {
    let ratings: [ExternalRating]
    /// Vrai pendant le premier chargement : on réserve la place avec un
    /// squelette pour que le contenu en dessous ne saute pas.
    var isLoading: Bool = false
    let open: (URL) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                if ratings.isEmpty && isLoading {
                    ForEach(0..<4, id: \.self) { index in
                        if index > 0 { ColumnDivider() }
                        RatingColumn(rating: .placeholder)
                    }
                    .redacted(reason: .placeholder)
                    .accessibilityHidden(true)
                } else {
                    ForEach(Array(ratings.enumerated()), id: \.element.id) { index, rating in
                        if index > 0 { ColumnDivider() }
                        if let url = rating.url {
                            Button { open(url) } label: { RatingColumn(rating: rating) }
                                .buttonStyle(.pressableCard)
                                .accessibilityHint("Ouvre la fiche sur \(rating.label)")
                        } else {
                            RatingColumn(rating: rating)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .animation(.smooth, value: ratings)
    }
}

private struct ColumnDivider: View {
    var body: some View {
        Divider()
            .frame(height: 36)
            .accessibilityHidden(true)
    }
}

private struct RatingColumn: View {
    let rating: ExternalRating
    /// Logo et largeur minimale à l'échelle du texte (Dynamic Type).
    @ScaledMetric(relativeTo: .caption) private var iconSize: CGFloat = 12
    @ScaledMetric(relativeTo: .title3) private var minWidth: CGFloat = 84

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                if let icon = rating.iconName {
                    Image(icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                }
                Text(rating.shortLabel)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            // « 9,3 » en grand, l'échelle « /10 » en petit : on lit la note
            // d'un coup d'œil sans confondre les barèmes.
            Text("\(Text(rating.value).font(.title3.weight(.semibold)).foregroundStyle(.primary))\(Text(rating.unit).font(.caption.weight(.medium)).foregroundStyle(.secondary))")
                .monospacedDigit()

            // Ligne toujours présente pour que les colonnes restent alignées.
            Text(rating.votesDisplay ?? " ")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(minWidth: minWidth)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([rating.accessibilityValue, rating.votesDisplay].compactMap { $0 }.joined(separator: ", "))
    }
}

private extension ExternalRating {
    /// Colonne factice du squelette de chargement.
    static let placeholder = ExternalRating(
        source: "placeholder", label: "Note", shortLabel: "Source", value: "8,5", unit: "/10",
        accessibilityValue: "", votes: 12_000, url: nil, iconName: nil)
}

// MARK: - Synopsis

struct SynopsisSection: View {
    let overview: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Synopsis")
            ExpandableText(text: overview)
        }
        .padding(.horizontal)
    }
}

/// Texte tronqué à `collapsedLimit` lignes avec un bouton « Voir plus / Voir moins ».
/// Le bouton n'apparaît que si le texte dépasse réellement la limite : on mesure
/// hors écran le rendu complet et le rendu tronqué à la même largeur.
private struct ExpandableText: View {
    let text: String
    var collapsedLimit: Int = 4

    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var limitedHeight: CGFloat = 0

    private var isTruncated: Bool { fullHeight > limitedHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .foregroundStyle(.secondary)
                .lineLimit(expanded ? nil : collapsedLimit)
                .fixedSize(horizontal: false, vertical: true)

            if isTruncated {
                Button(expanded ? "Voir moins" : "Voir plus") {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                }
                .font(.subheadline)
            }
        }
        .background {
            ZStack(alignment: .top) {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullHeight = $0 }
                Text(text)
                    .lineLimit(collapsedLimit)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { limitedHeight = $0 }
            }
            .hidden()
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Budget / recettes

struct FinancialSection: View {
    let budget: String?
    let revenue: String?

    var body: some View {
        CardGroup {
            if let budget {
                FinancialRow(title: "Budget", value: budget)
                if revenue != nil { RowDivider() }
            }
            if let revenue {
                FinancialRow(title: "Recettes", value: revenue)
            }
        }
        .padding(.horizontal)
    }
}

private struct FinancialRow: View {
    let title: String
    let value: String

    var body: some View {
        LabeledContent(title) {
            Text(value).monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }
}

// MARK: - Bandes-annonces

struct TrailersShelf: View {
    let trailers: [TMDBVideo]
    @Environment(\.openURL) private var openURL

    var body: some View {
        Shelf("Bandes-annonces") {
            ForEach(trailers) { video in
                Button {
                    if let url = TMDBService.youtubeWatch(video.key) { openURL(url) }
                } label: {
                    TrailerCard(videoKey: video.key, name: video.name)
                }
                .buttonStyle(.pressableCard)
                .accessibilityLabel("Bande-annonce : \(video.name)")
            }
        }
    }
}

/// Vignette YouTube + titre, avec un bouton lecture en verre superposé.
private struct TrailerCard: View {
    let videoKey: String
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.appPlaceholder
                .frame(width: 220, height: 124)
                .overlay {
                    RemoteImage(url: TMDBService.youtubeThumbnail(videoKey)) {
                        Image(systemName: "play.rectangle")
                            .foregroundStyle(.tertiary)
                    }
                }
                .overlay { PlayBadge() }
                .clipShape(.rect(cornerRadius: AppRadius.medium, style: .continuous))

            Text(name)
                .font(.caption)
                .lineLimit(2)
                .frame(width: 220, alignment: .leading)
                .foregroundStyle(.primary)
        }
    }
}

// MARK: - Distribution / équipe

/// Personne affichée dans une étagère : valeur légère, commune à la
/// distribution et à l'équipe technique.
struct PersonCredit: Identifiable, Hashable {
    let id: String
    let personId: Int
    let name: String
    let role: String?
    let profilePath: String?

    init(_ member: TMDBCastMember) {
        id = member.stableId
        personId = member.id
        name = member.name
        role = member.character
        profilePath = member.profilePath
    }

    init(_ member: TMDBCrewMember) {
        id = member.stableId
        personId = member.id
        name = member.name
        role = member.localizedJob
        profilePath = member.profilePath
    }
}

struct PeopleShelf: View {
    let title: String
    let people: [PersonCredit]
    @Environment(\.zoomNamespace) private var zoomNamespace

    var body: some View {
        Shelf(title) {
            ForEach(people) { person in
                let route = PersonRoute(personId: person.personId)
                NavigationLink(value: route) {
                    PersonCard(name: person.name, role: person.role, profilePath: person.profilePath)
                        .zoomSource(route, in: zoomNamespace)
                }
                .buttonStyle(.pressableCard)
            }
        }
    }
}

private struct PersonCard: View {
    let name: String
    let role: String?
    let profilePath: String?

    var body: some View {
        VStack(spacing: 6) {
            Color.appPlaceholder
                .overlay {
                    RemoteImage(url: TMDBService.profileURL(profilePath)) {
                        Image(systemName: "person.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 80, height: 80)
                .clipShape(.circle)

            Text(name)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if let role, !role.isEmpty {
                Text(role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(width: 90)
        .accessibilityElement(children: .combine)
    }
}
