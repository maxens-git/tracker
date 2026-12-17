//
//  LogsView.swift
//  TrackerMac
//
//  Journal système du serveur : tableau filtrable (niveau, recherche), détail de
//  l'entrée sélectionnée (exception, trace) et purge.
//

import SwiftUI

struct LogsView: View {
    @State private var viewModel = LogsViewModel()
    @State private var selection: SystemLog.ID?
    @State private var confirmClear = false

    private var selected: SystemLog? { viewModel.logs.first { $0.id == selection } }

    var body: some View {
        HSplitView {
            table
                .frame(minWidth: 560)
            detail
                .frame(minWidth: 300, idealWidth: 380, maxWidth: 560)
        }
        .navigationTitle("Journal")
        .navigationSubtitle(viewModel.totalCount > 0 ? "\(viewModel.totalCount) entrées" : "")
        .searchable(text: $viewModel.search, placement: .toolbar, prompt: "Message, catégorie, route…")
        .onSubmit(of: .search) { Task { await viewModel.applyFilters() } }
        .onChange(of: viewModel.search) { _, value in
            if value.isEmpty { Task { await viewModel.applyFilters() } }
        }
        .onChange(of: viewModel.level) { Task { await viewModel.applyFilters() } }
        .toolbar {
            ToolbarItemGroup {
                Picker("Niveau", selection: $viewModel.level) {
                    ForEach(LogLevelFilter.allCases) { Text($0.label).tag($0) }
                }
                .fixedSize()
                Button("Actualiser", systemImage: "arrow.clockwise") { Task { await viewModel.refresh() } }
                    .keyboardShortcut("r")
                Button("Vider", systemImage: "trash") { confirmClear = true }
                    .disabled(viewModel.isClearing || viewModel.isLoading || viewModel.logs.isEmpty)
            }
        }
        .confirmationDialog("Vider tout le journal ?", isPresented: $confirmClear) {
            Button("Vider", role: .destructive) { Task { await viewModel.clear() } }
        } message: {
            Text("Toutes les entrées sont supprimées du serveur.")
        }
        .task { await viewModel.loadInitial() }
        .errorAlert($viewModel.errorMessage)
    }

    @ViewBuilder
    private var table: some View {
        if viewModel.logs.isEmpty {
            Group {
                if viewModel.isLoading {
                    ProgressView()
                } else {
                    ContentUnavailableView("Journal vide", systemImage: "doc.text.magnifyingglass")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(viewModel.logs, selection: $selection) {
                TableColumn("") { log in
                    LevelIcon(level: log.level)
                }
                .width(22)
                TableColumn("Date") { log in
                    Text(log.createdAt?.formatted(.dateTime.day().month(.abbreviated).hour().minute().second()) ?? "—")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .task {
                            if log.id == viewModel.logs.last?.id, viewModel.canLoadMore { await viewModel.loadMore() }
                        }
                }
                .width(min: 120, ideal: 140)
                TableColumn("Requête") { log in
                    if let path = log.path {
                        HStack(spacing: 4) {
                            if let method = log.method { Text(method).font(.caption.weight(.bold)).foregroundStyle(.secondary) }
                            Text(path).lineLimit(1)
                            if let code = log.statusCode {
                                Text("\(code)").monospacedDigit()
                                    .foregroundStyle(code >= 500 ? .red : code >= 400 ? .orange : .secondary)
                            }
                        }
                    }
                }
                .width(min: 120, ideal: 220)
                TableColumn("Message") { log in
                    Text(log.message).lineLimit(1).help(log.message)
                }
                TableColumn("Catégorie") { log in
                    Text(log.category.components(separatedBy: ".").last ?? log.category)
                        .foregroundStyle(.secondary)
                        .help(log.category)
                }
                .width(min: 90, ideal: 140)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let log = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        LevelIcon(level: log.level)
                        Text(log.level).font(.headline)
                        Spacer()
                        Button("Copier", systemImage: "doc.on.doc") { Clipboard.copy(text(for: log)) }
                    }
                    Text(log.message).textSelection(.enabled)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        row("Date", log.createdAt?.formatted(date: .complete, time: .standard))
                        row("Catégorie", log.category)
                        row("Requête", [log.method, log.path].compactMap { $0 }.joined(separator: " "))
                        row("Statut", log.statusCode.map(String.init))
                        row("Durée", log.elapsedMs.map { String(format: "%.0f ms", $0) })
                        row("Trace", log.traceId)
                    }
                    .font(.callout)
                    if let exception = log.exception, !exception.isEmpty {
                        Text("Exception").font(.headline)
                        Text(exception)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                    }
                }
                .padding(18)
            }
        } else {
            ContentUnavailableView("Aucune entrée sélectionnée", systemImage: "sidebar.right")
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }

    private func text(for log: SystemLog) -> String {
        [log.createdAt?.formatted(date: .numeric, time: .standard), log.level, log.category,
         [log.method, log.path].compactMap { $0 }.joined(separator: " "), log.message, log.exception, log.traceId]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

private struct LevelIcon: View {
    let level: String

    var body: some View {
        switch level {
        case "Error", "Critical":
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case "Warning":
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        default:
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
    }
}
