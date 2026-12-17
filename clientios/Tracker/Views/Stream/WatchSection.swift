//
//  WatchSection.swift
//  Tracker
//
//  Section « Regarder » d'une fiche : reprise ou lecture en un clic (le backend
//  choisit la meilleure source en cache selon les préférences), puis « Autres
//  sources » : étiquettes lisibles, filtres, lecture d'une source précise,
//  téléchargement des fichiers et copie du magnet.
//

import SwiftUI

struct WatchSection: View {
    let target: StreamTarget
    let progress: PlaybackProgress?
    let launcher: PlaybackLauncher

    private var resumable: PlaybackProgress? {
        guard let progress, progress.isResumable else { return nil }
        return progress
    }

    private var playLabel: String {
        guard let code = target.episodeCode else { return "Lecture" }
        return "Lecture · \(code)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Regarder")

            if let resumable {
                Button {
                    launcher.resume(target, progress: resumable)
                } label: {
                    Label(resumeLabel(resumable), systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: resumable.fraction)
                    HStack {
                        Text("\(Timecode.string(resumable.positionSeconds)) / \(Timecode.string(resumable.durationSeconds))")
                            .monospacedDigit()
                        Spacer()
                        Button("Depuis le début", systemImage: "arrow.counterclockwise") {
                            launcher.resume(target, progress: resumable, fromStart: true)
                        }
                        .buttonStyle(.borderless)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    launcher.autoPlay(target)
                } label: {
                    VStack(spacing: 2) {
                        Label(playLabel, systemImage: "play.fill")
                        if let name = target.episodeName, !name.isEmpty {
                            Text(name).font(.caption).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }

            NavigationLink {
                SourcesView(target: target, launcher: launcher)
            } label: {
                HStack {
                    Label("Autres sources", systemImage: "list.bullet")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
        }
        .padding(.horizontal)
    }

    private func resumeLabel(_ progress: PlaybackProgress) -> String {
        var parts = ["Reprendre"]
        if let code = target.episodeCode { parts.append(code) }
        parts.append("· \(Timecode.string(progress.positionSeconds))")
        return parts.joined(separator: " ")
    }
}

// MARK: - Autres sources

struct SourcesView: View {
    let target: StreamTarget
    let launcher: PlaybackLauncher

    @State private var query = ""
    @State private var results: [TorrentResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var resolution: String?
    @State private var language: String?
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    /// Source dont on ouvre la liste des fichiers (téléchargement).
    @State private var filesFor: TorrentResult?

    private var resolutions: [String] { distinct(results.compactMap { $0.release?.resolution }) }
    private var languages: [String] { distinct(results.compactMap { $0.release?.language }) }
    private var filtered: [TorrentResult] {
        results.filter {
            (resolution == nil || $0.release?.resolution == resolution) &&
            (language == nil || $0.release?.language == language)
        }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Rechercher une source", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit(search)
                    if isSearching { ProgressView() }
                }
                if target.isEpisode {
                    Button("Chercher la saison complète", systemImage: "square.stack") {
                        query = target.seasonPackQuery
                        search()
                    }
                    .disabled(isSearching)
                }
            } footer: {
                Text("Lecture et téléchargement immédiats uniquement pour les torrents déjà en cache AllDebrid.")
            }

            if resolutions.count > 1 || languages.count > 1 {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(resolutions, id: \.self) { value in
                                FilterChip(label: value, isOn: resolution == value) {
                                    resolution = resolution == value ? nil : value
                                }
                            }
                            if !resolutions.isEmpty && !languages.isEmpty {
                                Divider().frame(height: 20)
                            }
                            ForEach(languages, id: \.self) { value in
                                FilterChip(label: value, isOn: language == value) {
                                    language = language == value ? nil : value
                                }
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }

            if hasSearched && !isSearching && filtered.isEmpty {
                ContentUnavailableView(results.isEmpty ? "Aucune source" : "Aucune source pour ces filtres",
                                       systemImage: "magnifyingglass")
            } else if !filtered.isEmpty {
                Section("Sources (\(filtered.count))") {
                    ForEach(filtered, id: \.magnetUrl) { result in
                        SourceRow(result: result, target: target, launcher: launcher) {
                            filesFor = result
                        }
                    }
                }
            }
        }
        // Navigation déclarée hors des lignes : un NavigationLink dans une ligne de liste prend toute
        // la largeur restante (chevron compris) et écrase le texte.
        .navigationDestination(item: $filesFor) { result in
            SourceFilesView(result: result, target: target, launcher: launcher)
        }
        .navigationTitle(target.episodeCode.map { "Sources · \($0)" } ?? "Sources")
        .navigationBarTitleDisplayMode(.inline)
        .errorToast($errorMessage)
        .task {
            guard !hasSearched else { return }
            query = target.defaultQuery
            search()
        }
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchTask?.cancel()
        isSearching = true
        hasSearched = true
        resolution = nil
        language = nil
        searchTask = Task {
            defer { if !Task.isCancelled { isSearching = false } }
            do {
                results = try await APIService.shared.searchTorrents(query: q, indexerIds: [], categoryId: nil)
            } catch {
                guard !error.isCancellation else { return }
                results = []
                errorMessage = error.localizedDescription
            }
        }
    }

    private func distinct(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}

private struct FilterChip: View {
    let label: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isOn ? Color.accentColor : Color.secondary.opacity(0.15), in: .capsule)
                .foregroundStyle(isOn ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Étiquettes compactes d'une release (1080p · HDR · VF · HEVC…), sur plusieurs lignes si besoin :
/// une étiquette n'est jamais coupée en plein mot.
struct ReleaseTagsView: View {
    let release: ReleaseInfo

    var body: some View {
        FlowRow(spacing: 4) {
            ForEach(release.tags, id: \.label) { tag in
                Text(tag.label)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.4)))
                    .foregroundStyle(tag.strong ? .primary : .secondary)
            }
        }
    }
}

private struct SourceRow: View {
    let result: TorrentResult
    let target: StreamTarget
    let launcher: PlaybackLauncher
    let showFiles: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                if let release = result.release, !release.tags.isEmpty {
                    ReleaseTagsView(release: release)
                }
                Text("\(ByteFormat.string(result.size)) · \(result.seeders) seeders · \(result.indexer)")
                    .font(.subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(result.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Deux actions compactes, alignées à droite : fichiers (téléchargement) puis lecture.
            HStack(spacing: 2) {
                Button(action: showFiles) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Télécharger")

                Button {
                    launcher.playSource(target, magnet: result.magnetUrl, release: result.release)
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(.tint)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Lire cette source")
            }
            .buttonStyle(.borderless)
        }
        .contextMenu {
            Button("Lire", systemImage: "play.fill") {
                launcher.playSource(target, magnet: result.magnetUrl, release: result.release)
            }
            Button("Télécharger", systemImage: "arrow.down.circle", action: showFiles)
            Button("Copier le magnet", systemImage: "link") {
                UIPasteboard.general.string = result.magnetUrl
                Haptics.success()
            }
        }
    }
}

// MARK: - Fichiers (téléchargement)

/// Fichiers d'une source débridée : lien direct à la demande, puis partage / copie / ouverture.
private struct SourceFilesView: View {
    let result: TorrentResult
    let target: StreamTarget
    let launcher: PlaybackLauncher

    @State private var files: [DebridFile] = []
    @State private var links: [String: String] = [:]
    @State private var unlocking: String?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private static let videoExtensions: Set<String> = ["MKV", "MP4", "M4V", "AVI", "MOV", "WEBM", "TS", "M2TS", "WMV"]

    var body: some View {
        List {
            Section {
                Text(result.title).font(.footnote).foregroundStyle(.secondary)
            }
            if isLoading {
                HStack { Spacer(); ProgressView(); Spacer() }
            } else if !files.isEmpty {
                Section("Fichiers") {
                    ForEach(files, id: \.link) { file in
                        fileRow(file)
                    }
                }
                let resolved = files.compactMap { links[$0.link] }
                if !resolved.isEmpty {
                    Section {
                        Button("Copier les \(resolved.count) lien(s)", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = resolved.joined(separator: "\n")
                            Haptics.success()
                        }
                    }
                }
            }
        }
        .navigationTitle("Télécharger")
        .navigationBarTitleDisplayMode(.inline)
        .errorToast($errorMessage)
        .task { await load() }
    }

    @ViewBuilder
    private func fileRow(_ file: DebridFile) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(file.filename).font(.subheadline).lineLimit(3)
                Text(ByteFormat.string(file.size)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if Self.videoExtensions.contains(file.filename.fileExtensionUppercased) {
                Button {
                    launcher.playSource(target, magnet: result.magnetUrl, fileName: file.filename, release: result.release)
                } label: {
                    Image(systemName: "play.circle").font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Lire")
            }
            if let link = links[file.link], let url = URL(string: link) {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up").font(.title3)
                }
                .buttonStyle(.borderless)
                .contextMenu {
                    Button("Copier le lien", systemImage: "doc.on.doc") { UIPasteboard.general.string = link }
                    Link(destination: url) { Label("Ouvrir dans Safari", systemImage: "safari") }
                }
            } else if unlocking == file.link {
                ProgressView()
            } else {
                Button("Lien") { Task { await unlock(file) } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(unlocking != nil)
            }
        }
    }

    private func load() async {
        guard files.isEmpty else { return }
        defer { isLoading = false }
        do {
            let debrid = try await APIService.shared.debridMagnet(result.magnetUrl)
            // Vidéos d'abord (les plus grosses en tête), le reste (.nfo, .srt…) ensuite.
            files = debrid.files.sorted { a, b in
                let va = Self.videoExtensions.contains(a.filename.fileExtensionUppercased)
                let vb = Self.videoExtensions.contains(b.filename.fileExtensionUppercased)
                return va != vb ? va : a.size > b.size
            }
            if files.isEmpty { errorMessage = "Aucun fichier débridable dans ce torrent." }
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
        }
    }

    private func unlock(_ file: DebridFile) async {
        unlocking = file.link
        defer { unlocking = nil }
        do {
            links[file.link] = try await APIService.shared.unlockLink(file.link).directLink
        } catch {
            if !error.isCancellation { errorMessage = error.localizedDescription }
            Haptics.error()
        }
    }
}
