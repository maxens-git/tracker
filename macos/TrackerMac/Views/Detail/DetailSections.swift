//
//  DetailSections.swift
//  TrackerMac
//
//  Sections du bas de la fiche : casting et équipe, bandes-annonces, informations.
//

import SwiftUI

// MARK: - Casting

struct PeopleShelf: View {
    let cast: [TMDBCastMember]
    let crew: [TMDBCrewMember]

    var body: some View {
        if !cast.isEmpty || !crew.isEmpty {
            Shelf(title: "Casting et équipe") {
                ForEach(crew, id: \.stableId) { member in
                    PersonCard(id: member.id, name: member.name, role: member.job, profilePath: member.profilePath)
                }
                ForEach(cast.prefix(30), id: \.stableId) { member in
                    PersonCard(id: member.id, name: member.name, role: member.character, profilePath: member.profilePath)
                }
            }
        }
    }
}

struct PersonCard: View {
    let id: Int
    let name: String
    let role: String?
    let profilePath: String?

    var body: some View {
        NavigationLink(value: PersonRoute(personId: id)) {
            VStack(spacing: 8) {
                RemoteImage(url: TMDBService.profileURL(profilePath), systemImage: "person.fill")
                    .frame(width: 104, height: 104)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(.white.opacity(0.08)) }
                    .hoverLift(1.05)
                VStack(spacing: 2) {
                    Text(name).font(.callout.weight(.medium)).lineLimit(1)
                    if let role, !role.isEmpty {
                        Text(role).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .multilineTextAlignment(.center)
            }
            .frame(width: 120)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bandes-annonces

struct TrailersShelf: View {
    let trailers: [TMDBVideo]
    @Environment(\.openURL) private var openURL

    var body: some View {
        if !trailers.isEmpty {
            Shelf(title: "Bandes-annonces") {
                ForEach(trailers, id: \.id) { video in
                    Button {
                        if let url = TMDBService.youtubeWatch(video.key) { openURL(url) }
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            RemoteImage(url: TMDBService.youtubeThumbnail(video.key))
                                .frame(width: 300, height: 169)
                                .overlay {
                                    Image(systemName: "play.fill")
                                        .font(.title2)
                                        .foregroundStyle(.white)
                                        .padding(16)
                                        .background(.ultraThinMaterial, in: .circle)
                                }
                                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                                .hoverLift()
                            Text(video.name).font(.callout.weight(.medium)).lineLimit(1)
                                .frame(width: 300, alignment: .leading)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Ouvrir sur YouTube")
                }
            }
        }
    }
}

// MARK: - Informations

struct InfoSection: View {
    let viewModel: MediaDetailViewModel

    private var rows: [(String, String)] {
        var rows: [(String, String)] = []
        if let original = viewModel.movie?.originalTitle ?? viewModel.show?.originalName, original != viewModel.title {
            rows.append(("Titre original", original))
        }
        if let date = viewModel.releaseDateDisplay {
            rows.append((viewModel.type == .movie ? "Sortie" : "Première diffusion", date))
        }
        if let runtime = Formats.runtime(viewModel.movie?.runtime) { rows.append(("Durée", runtime)) }
        if let show = viewModel.show {
            if let seasons = show.numberOfSeasons { rows.append(("Saisons", "\(seasons)")) }
            if let episodes = show.numberOfEpisodes { rows.append(("Épisodes", "\(episodes)")) }
        }
        if let status = viewModel.showStatusLabel { rows.append(("Statut", status)) }
        if let budget = viewModel.formattedBudget { rows.append(("Budget", budget)) }
        if let revenue = viewModel.formattedRevenue { rows.append(("Recettes", revenue)) }
        return rows
    }

    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Informations")
                Card {
                    Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 10) {
                        ForEach(rows, id: \.0) { label, value in
                            GridRow {
                                Text(label).foregroundStyle(.secondary)
                                Text(value).textSelection(.enabled)
                            }
                        }
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
            }
        }
    }
}
