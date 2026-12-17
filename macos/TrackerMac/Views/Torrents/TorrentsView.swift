//
//  TorrentsView.swift
//  TrackerMac
//
//  Recherche Prowlarr (indexeurs et catégorie au choix) dans un tableau triable,
//  marque-pages, et débridage AllDebrid : fichiers, liens directs, copie groupée.
//

import SwiftUI

struct TorrentsView: View {
    @State private var viewModel = TorrentsViewModel()
    @State private var selection: TorrentResult.ID?
    @State private var sortOrder = [TorrentSort(field: .seeders, order: .reverse)]

    private var rows: [TorrentResult] {
        let source = viewModel.tab == .results ? viewModel.results : viewModel.bookmarks.map(\.asResult)
        return source.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()
            table
        }
        .navigationTitle("Torrents")
        .searchable(text: $viewModel.query, placement: .toolbar, prompt: "Rechercher un torrent…")
        .onSubmit(of: .search) {
            viewModel.tab = .results
            Task { await viewModel.search() }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Affichage", selection: $viewModel.tab) {
                    Text("Résultats").tag(TorrentsTab.results)
                    Text("Marque-pages · \(viewModel.bookmarks.count)").tag(TorrentsTab.bookmarks)
                }
                .pickerStyle(.segmented)
            }
        }
        .sheet(isPresented: $viewModel.showingDebrid) { DebridSheet(viewModel: viewModel) }
        .task {
            await viewModel.loadFilters()
            await viewModel.loadBookmarks()
        }
        .errorAlert($viewModel.errorMessage)
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Tous les indexeurs") {
                    viewModel.selectedIndexers = []
                    Task { await viewModel.onFilterChange() }
                }
                Divider()
                ForEach(viewModel.indexers) { indexer in
                    Toggle(indexer.name, isOn: Binding(
                        get: { viewModel.selectedIndexers.contains(indexer.id) },
                        set: { on in
                            if on { viewModel.selectedIndexers.insert(indexer.id) } else { viewModel.selectedIndexers.remove(indexer.id) }
                            Task { await viewModel.onFilterChange() }
                        }))
                }
            } label: {
                Label(viewModel.indexersLabel, systemImage: "server.rack")
            }
            .fixedSize()

            Picker(selection: $viewModel.selectedCategory) {
                Text("Toutes les catégories").tag(Int?.none)
                ForEach(viewModel.categories) { Text($0.name).tag(Int?.some($0.id)) }
            } label: {
                Label("Catégorie", systemImage: "square.grid.2x2")
            }
            .fixedSize()
            .onChange(of: viewModel.selectedCategory) { Task { await viewModel.onFilterChange() } }

            Spacer()
            if viewModel.isLoading { ProgressView().controlSize(.small) }
            Text(viewModel.tab == .results ? "\(viewModel.results.count) résultats" : "\(viewModel.bookmarks.count) marque-pages")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var table: some View {
        if viewModel.tab == .results && !viewModel.hasSearched && !viewModel.isLoading {
            ContentUnavailableView("Rechercher un torrent", systemImage: "magnifyingglass",
                                   description: Text("Tapez une recherche dans la barre d'outils, puis ↩."))
                .frame(maxHeight: .infinity)
        } else if rows.isEmpty && !viewModel.isLoading {
            ContentUnavailableView(viewModel.tab == .results ? "Aucun résultat" : "Aucun marque-page",
                                   systemImage: viewModel.tab == .results ? "magnifyingglass" : "bookmark")
                .frame(maxHeight: .infinity)
        } else {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Titre", sortUsing: TorrentSort(field: .title)) { torrent in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(torrent.title).lineLimit(1).help(torrent.title)
                        if let release = torrent.release, !release.tags.isEmpty {
                            ReleaseTagsView(release: release)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .width(min: 320, ideal: 560)
                TableColumn("Taille", sortUsing: TorrentSort(field: .size)) { Text(ByteFormat.string($0.size)).monospacedDigit() }
                    .width(80)
                TableColumn("Seeders", sortUsing: TorrentSort(field: .seeders, order: .reverse)) { torrent in
                    Text("\(torrent.seeders)").monospacedDigit()
                        .foregroundStyle(torrent.seeders >= 10 ? .green : torrent.seeders == 0 ? .red : .primary)
                }
                .width(70)
                TableColumn("Leechers", sortUsing: TorrentSort(field: .leechers, order: .reverse)) { Text("\($0.leechers)").monospacedDigit().foregroundStyle(.secondary) }
                    .width(70)
                TableColumn("Indexeur", sortUsing: TorrentSort(field: .indexer)) { Text($0.indexer).foregroundStyle(.secondary) }
                    .width(min: 80, ideal: 110)
                TableColumn("") { torrent in
                    HStack(spacing: 6) {
                        Button {
                            Task { await viewModel.toggleBookmark(torrent) }
                        } label: {
                            Image(systemName: viewModel.isBookmarked(torrent.magnetUrl) ? "bookmark.fill" : "bookmark")
                        }
                        .disabled(viewModel.isBookmarking(torrent.magnetUrl))
                        .help("Marque-page")
                        Button {
                            Task { await viewModel.debrid(torrent) }
                        } label: {
                            if viewModel.debridingMagnet == torrent.magnetUrl {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.down.circle")
                            }
                        }
                        .help("Débrider avec AllDebrid")
                    }
                    .buttonStyle(.borderless)
                }
                .width(56)
            }
            .contextMenu(forSelectionType: TorrentResult.ID.self) { ids in
                if let torrent = rows.first(where: { ids.contains($0.id) }) {
                    Button("Débrider…", systemImage: "arrow.down.circle") { Task { await viewModel.debrid(torrent) } }
                    Button(viewModel.isBookmarked(torrent.magnetUrl) ? "Retirer le marque-page" : "Ajouter un marque-page",
                           systemImage: "bookmark") { Task { await viewModel.toggleBookmark(torrent) } }
                    Divider()
                    Button("Copier le magnet", systemImage: "link") { Clipboard.copy(torrent.magnetUrl) }
                }
            } primaryAction: { ids in
                if let torrent = rows.first(where: { ids.contains($0.id) }) {
                    Task { await viewModel.debrid(torrent) }
                }
            }
        }
    }
}

/// Tri du tableau (Sendable, contrairement à un KeyPathComparator).
nonisolated struct TorrentSort: SortComparator, Hashable {
    enum Field: Hashable { case title, size, seeders, leechers, indexer }
    var field: Field
    var order: SortOrder = .forward

    func compare(_ lhs: TorrentResult, _ rhs: TorrentResult) -> ComparisonResult {
        let result: ComparisonResult = switch field {
        case .title: lhs.title.localizedStandardCompare(rhs.title)
        case .size: Self.compare(lhs.size, rhs.size)
        case .seeders: Self.compare(lhs.seeders, rhs.seeders)
        case .leechers: Self.compare(lhs.leechers, rhs.leechers)
        case .indexer: lhs.indexer.localizedStandardCompare(rhs.indexer)
        }
        return order == .forward ? result : result.reversed
    }

    private static func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
    }
}

nonisolated private extension ComparisonResult {
    var reversed: ComparisonResult {
        switch self {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
    }
}

extension TorrentResult: Identifiable {
    public var id: String { magnetUrl }
}

/// Débridage : fichiers du torrent, obtention des liens directs, copie groupée.
private struct DebridSheet: View {
    let viewModel: TorrentsViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Débridage").font(.title2.bold())
                if let torrent = viewModel.debridTorrent {
                    Text(torrent.title).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(2)
                    HStack(spacing: 14) {
                        Label(ByteFormat.string(viewModel.totalDebridSize > 0 ? viewModel.totalDebridSize : torrent.size),
                              systemImage: "internaldrive")
                        Label("\(viewModel.debridFiles.count) fichier\(viewModel.debridFiles.count > 1 ? "s" : "")",
                              systemImage: "doc.on.doc")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(20)

            HStack(spacing: 10) {
                if viewModel.hasUnresolved {
                    Button {
                        Task { await viewModel.resolveAll() }
                    } label: {
                        if viewModel.resolvingAll {
                            Label("Obtention… (\(viewModel.resolvedCount)/\(viewModel.debridFiles.count))", systemImage: "hourglass")
                        } else {
                            Label("Obtenir tous les liens", systemImage: "link")
                        }
                    }
                    .disabled(viewModel.unlockingLink != nil || viewModel.resolvingAll)
                }
                if viewModel.resolvedCount > 0 {
                    Button(viewModel.allResolvedSelected ? "Tout décocher" : "Tout cocher") { viewModel.toggleSelectAll() }
                    Button(viewModel.selectedCount > 0 ? "Copier (\(viewModel.selectedCount))" : "Copier",
                           systemImage: "doc.on.doc") { viewModel.copySelected() }
                        .disabled(viewModel.selectedCount == 0 || viewModel.resolvingAll)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Divider()
            List(viewModel.debridFiles, id: \.link) { file in
                let link = viewModel.resolvedLink(file)
                HStack(spacing: 12) {
                    Toggle("", isOn: Binding(get: { viewModel.isSelected(file) }, set: { _ in viewModel.toggleSelection(file) }))
                        .labelsHidden()
                        .disabled(link == nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.filename).lineLimit(2).textSelection(.enabled)
                        Text(ByteFormat.string(file.size)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let link, let url = URL(string: link) {
                        Button("Copier", systemImage: "doc.on.doc") { viewModel.copy(link) }
                        Button("Télécharger", systemImage: "arrow.down.to.line") { openURL(url) }
                    } else if viewModel.unlockingLink == file.link {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Obtenir le lien") { Task { await viewModel.resolve(file) } }
                            .disabled(viewModel.unlockingLink != nil)
                    }
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            Divider()
            HStack {
                Spacer()
                Button("Terminé") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(minWidth: 720, minHeight: 520)
    }
}
