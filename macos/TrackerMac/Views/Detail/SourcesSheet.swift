//
//  SourcesSheet.swift
//  TrackerMac
//
//  « Autres sources » : recherche Prowlarr sur le titre (ou la saison complète), filtres
//  par définition et langue, lecture d'une source précise, ou ses fichiers à débrider.
//

import SwiftUI

struct SourcesSheet: View {
    let target: StreamTarget

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [TorrentResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var resolution: String?
    @State private var language: String?
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var filesFor: TorrentResult?

    private let launcher = PlaybackLauncher.shared

    private var resolutions: [String] { distinct(results.compactMap { $0.release?.resolution }) }
    private var languages: [String] { distinct(results.compactMap { $0.release?.language }) }
    private var filtered: [TorrentResult] {
        results.filter {
            (resolution == nil || $0.release?.resolution == resolution) &&
            (language == nil || $0.release?.language == language)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider()
                content
            }
            .navigationTitle(target.episodeCode.map { "Sources · \(target.title) \($0)" } ?? "Sources · \(target.title)")
            .navigationDestination(item: $filesFor) { result in
                SourceFilesView(result: result, target: target) { dismiss() }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .frame(minWidth: 760, idealWidth: 860, minHeight: 560, idealHeight: 680)
        .errorAlert($errorMessage)
        .task {
            guard !hasSearched else { return }
            query = target.defaultQuery
            search()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField("Rechercher une source", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(search)
                if isSearching { ProgressView().controlSize(.small) }
                if target.isEpisode {
                    Button("Saison complète", systemImage: "square.stack") {
                        query = target.seasonPackQuery
                        search()
                    }
                    .disabled(isSearching)
                }
                Button("Rechercher", action: search)
                    .keyboardShortcut(.defaultAction)
            }
            if resolutions.count > 1 || languages.count > 1 {
                HStack(spacing: 6) {
                    ForEach(resolutions, id: \.self) { value in
                        FilterChip(label: value, isOn: resolution == value) {
                            resolution = resolution == value ? nil : value
                        }
                    }
                    if !resolutions.isEmpty && !languages.isEmpty { Divider().frame(height: 18) }
                    ForEach(languages, id: \.self) { value in
                        FilterChip(label: value, isOn: language == value) {
                            language = language == value ? nil : value
                        }
                    }
                }
            }
            Text("La lecture immédiate n'est possible que pour les torrents déjà en cache AllDebrid.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
    }

    @ViewBuilder
    private var content: some View {
        if hasSearched && !isSearching && filtered.isEmpty {
            ContentUnavailableView(results.isEmpty ? "Aucune source" : "Aucune source pour ces filtres",
                                   systemImage: "magnifyingglass")
                .frame(maxHeight: .infinity)
        } else {
            List(filtered, id: \.magnetUrl) { result in
                SourceRow(result: result,
                          play: {
                              launcher.playSource(target, magnet: result.magnetUrl, release: result.release)
                              dismiss()
                          },
                          showFiles: { filesFor = result })
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searchTask?.cancel()
        isSearching = true
        hasSearched = true
        resolution = nil
        language = nil
        searchTask = Task {
            defer { if !Task.isCancelled { isSearching = false } }
            do {
                results = try await APIService.shared.searchTorrents(query: text, indexerIds: [], categoryId: nil)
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

private struct SourceRow: View {
    let result: TorrentResult
    let play: () -> Void
    let showFiles: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                if let release = result.release, !release.tags.isEmpty {
                    ReleaseTagsView(release: release)
                }
                Text(result.title).font(.callout).lineLimit(2).textSelection(.enabled)
                HStack(spacing: 12) {
                    Label(ByteFormat.string(result.size), systemImage: "internaldrive")
                    Label("\(result.seeders)", systemImage: "arrow.up.circle")
                        .foregroundStyle(result.seeders > 10 ? .green : .secondary)
                    Label(result.indexer, systemImage: "server.rack")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
            Spacer(minLength: 8)
            Button("Fichiers", systemImage: "arrow.down.circle", action: showFiles)
                .labelStyle(.iconOnly)
                .help("Voir les fichiers et récupérer les liens")
            Button("Lire", systemImage: "play.fill", action: play)
                .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Lire", systemImage: "play.fill", action: play)
            Button("Fichiers…", systemImage: "arrow.down.circle", action: showFiles)
            Button("Copier le magnet", systemImage: "link") { Clipboard.copy(result.magnetUrl) }
        }
    }
}

/// Fichiers d'un torrent débridé : lecture d'un fichier vidéo précis ou lien direct.
private struct SourceFilesView: View {
    let result: TorrentResult
    let target: StreamTarget
    let didPlay: () -> Void

    @State private var files: [DebridFile] = []
    @State private var links: [String: String] = [:]
    @State private var unlocking: String?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @Environment(\.openURL) private var openURL

    private let launcher = PlaybackLauncher.shared
    private static let videoExtensions: Set<String> = ["MKV", "MP4", "M4V", "AVI", "MOV", "WEBM", "TS", "M2TS", "WMV"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(result.title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(20)
            Divider()
            if isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(files, id: \.link) { file in
                    row(file)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .navigationTitle("Fichiers")
        .toolbar {
            let resolved = files.compactMap { links[$0.link] }
            if !resolved.isEmpty {
                Button("Copier \(resolved.count) lien(s)", systemImage: "doc.on.doc") {
                    Clipboard.copy(resolved.joined(separator: "\n"))
                }
            }
        }
        .errorAlert($errorMessage)
        .task { await load() }
    }

    private func row(_ file: DebridFile) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isVideo(file) ? "film" : "doc")
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.filename).lineLimit(2).textSelection(.enabled)
                Text(ByteFormat.string(file.size)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isVideo(file) {
                Button("Lire", systemImage: "play.fill") {
                    launcher.playSource(target, magnet: result.magnetUrl, fileName: file.filename, release: result.release)
                    didPlay()
                }
            }
            if let link = links[file.link], let url = URL(string: link) {
                Button("Copier", systemImage: "doc.on.doc") { Clipboard.copy(link) }
                Button("Télécharger", systemImage: "arrow.down.to.line") { openURL(url) }
                    .help("Ouvrir le lien direct dans le navigateur")
            } else if unlocking == file.link {
                ProgressView().controlSize(.small)
            } else {
                Button("Obtenir le lien") { Task { await unlock(file) } }
                    .disabled(unlocking != nil)
            }
        }
        .padding(.vertical, 4)
    }

    private func isVideo(_ file: DebridFile) -> Bool {
        Self.videoExtensions.contains(file.filename.fileExtensionUppercased)
    }

    private func load() async {
        guard files.isEmpty else { return }
        defer { isLoading = false }
        do {
            let debrid = try await APIService.shared.debridMagnet(result.magnetUrl)
            files = debrid.files.sorted { a, b in
                let va = isVideo(a), vb = isVideo(b)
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
        }
    }
}
