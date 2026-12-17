//
//  ContinueCard.swift
//  Tracker
//
//  Carte paysage de la section « En cours » : photogramme 16:9 (sans pastille
//  lecture : l'app ne lit rien, le toucher ouvre la fiche), barre de progression au bas de la vignette, puis
//  titre et prochain épisode dessous (comme la rangée « À suivre » de l'app TV).
//

import SwiftUI

struct ContinueCard: View {
    let item: ContinueWatchingItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            thumbnail

            Text(item.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            HStack(spacing: 6) {
                Label(item.nextLabel, systemImage: "play.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let progress = item.progress {
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var thumbnail: some View {
        backdrop
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay(alignment: .bottom) { progressBar }
            .clipShape(.rect(cornerRadius: AppRadius.medium, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.medium, style: .continuous)
                    .strokeBorder(Color.appStroke.opacity(0.3), lineWidth: 0.5)
            }
    }

    private var backdrop: some View {
        Color.appPlaceholder
            .overlay {
                RemoteImage(url: TMDBService.backdropURL(item.backdropPath, size: "w780")
                    ?? TMDBService.posterURL(item.posterPath, size: "w500")) {
                    placeholderIcon
                }
            }
            .clipped()
    }

    @ViewBuilder
    private var progressBar: some View {
        if let progress = item.progress {
            ProgressStripe(progress: progress)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        }
    }

    private var placeholderIcon: some View {
        Image(systemName: "tv")
            .font(.title2)
            .foregroundStyle(.secondary)
    }
}
