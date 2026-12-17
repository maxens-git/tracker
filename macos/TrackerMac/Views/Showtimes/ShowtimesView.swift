//
//  ShowtimesView.swift
//  TrackerMac
//
//  Séances des cinémas favoris (Allociné) : choix du jour, cinémas actifs, films avec
//  leurs horaires par salle et par format (Normal, IMAX, Dolby…), réservation.
//

import SwiftUI

private let formatLabels: [String: String] = [
    "IMAX": "IMAX", "IMAX_3D": "IMAX 3D", "DOLBY_CINEMA": "Dolby", "DOLBY_ATMOS": "Atmos",
    "ICE": "ICE", "4DX": "4DX", "SCREENX": "ScreenX", "3D": "3D",
]

private func formatLabel(_ format: String) -> String {
    formatLabels[format] ?? format.replacingOccurrences(of: "_", with: " ")
}

struct ShowtimesView: View {
    @State private var viewModel = ShowtimesViewModel()
    @State private var editorOpen = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                dayStrip
                theaters
                content
            }
            .padding(Metrics.margin)
            // Pleine largeur même vide : sinon les messages superposés passent à un mot par ligne.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Séances")
        .toolbar {
            ToolbarItemGroup {
                Button("Cinémas…", systemImage: "building.2") { editorOpen = true }
                Button("Actualiser", systemImage: "arrow.clockwise") { Task { await viewModel.load() } }
                    .keyboardShortcut("r")
            }
        }
        .sheet(isPresented: $editorOpen) { TheatersEditor(viewModel: viewModel) }
        .task { await viewModel.start() }
        .onChange(of: viewModel.pickedDate) { Task { await viewModel.load() } }
        .errorAlert($viewModel.errorMessage)
    }

    // ── Jour ──────────────────────────────────────────────────────────────

    /// Les 7 prochains jours en pastilles, plus un sélecteur pour aller plus loin.
    private var dayStrip: some View {
        let calendar = Calendar.current
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: viewModel.today) }
        return HStack(spacing: 8) {
            ForEach(days, id: \.self) { day in
                let selected = calendar.isDate(day, inSameDayAs: viewModel.pickedDate)
                Button {
                    viewModel.pickedDate = day
                } label: {
                    VStack(spacing: 2) {
                        Text(calendar.isDateInToday(day) ? "Auj." : day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.caption.weight(.semibold))
                            .textCase(.uppercase)
                        Text(day, format: .dateTime.day()).font(.title3.bold())
                    }
                    .frame(width: 58, height: 54)
                    .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.5)),
                                in: .rect(cornerRadius: 10, style: .continuous))
                    .foregroundStyle(selected ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
            DatePicker("Autre jour", selection: $viewModel.pickedDate, in: viewModel.today..., displayedComponents: .date)
                .labelsHidden()
                .fixedSize()
            Spacer()
        }
    }

    // ── Cinémas ───────────────────────────────────────────────────────────

    @ViewBuilder
    private var theaters: some View {
        if !viewModel.favorites.isEmpty {
            HStack(spacing: 8) {
                ForEach(viewModel.favorites) { favorite in
                    FilterChip(label: viewModel.codeLabel(favorite.code), isOn: favorite.isActive) {
                        viewModel.toggleActive(favorite)
                    }
                }
            }
        }
    }

    // ── Films ─────────────────────────────────────────────────────────────

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading && viewModel.programs.isEmpty {
            ProgressView().frame(maxWidth: .infinity, minHeight: 300)
        } else if viewModel.loaded && viewModel.favorites.isEmpty {
            ContentUnavailableView {
                Label("Aucun cinéma", systemImage: "ticket")
            } description: {
                Text("Ajoutez vos cinémas favoris avec leur code Allociné.")
            } actions: {
                Button("Ajouter un cinéma…") { editorOpen = true }.buttonStyle(.borderedProminent)
            }
        } else if viewModel.loaded && viewModel.activeCount == 0 {
            ContentUnavailableView("Aucun cinéma sélectionné", systemImage: "building.2",
                                   description: Text("Activez au moins un cinéma ci-dessus."))
        } else if viewModel.loaded && viewModel.mergedMovies.isEmpty {
            ContentUnavailableView("Aucune séance ce jour-là", systemImage: "calendar.badge.exclamationmark")
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 460, maximum: 700), spacing: 18, alignment: .top)],
                      alignment: .leading, spacing: 18) {
                ForEach(viewModel.mergedMovies) { movie in
                    MovieCard(movie: movie, showTheaterName: viewModel.activeCount > 1)
                }
            }
        }
    }
}

private struct MovieCard: View {
    let movie: MergedMovie
    let showTheaterName: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 16) {
                RemoteImage(url: movie.poster.flatMap(URL.init(string:)))
                    .frame(width: 90, height: 135)
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(movie.title).font(.title3.bold())
                        let meta = [movie.runtime, movie.genres.joined(separator: ", ")]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        if !meta.isEmpty {
                            Text(meta).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(movie.byTheater) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            if showTheaterName {
                                Label(group.theater.label, systemImage: "mappin.and.ellipse")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(lines(group.shows), id: \.label) { line in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(line.label)
                                        .font(.caption2.weight(.bold))
                                        .textCase(.uppercase)
                                        .foregroundStyle(line.isPremium ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                        .frame(width: 64, alignment: .leading)
                                    FlowRow(spacing: 6) {
                                        ForEach(line.shows) { show in
                                            TimeChip(show: show)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .contextMenu {
            if let url = movie.url.flatMap(URL.init(string:)) {
                Button("Ouvrir sur Allociné", systemImage: "safari") { openURL(url) }
            }
        }
    }

    private struct Line {
        let label: String
        let isPremium: Bool
        let shows: [Showtime]
    }

    /// Séances regroupées par format, « Normal » en tête, chacune triée par heure.
    private func lines(_ shows: [Showtime]) -> [Line] {
        var order: [String] = []
        var buckets: [String: [Showtime]] = [:]
        for show in shows {
            let key = show.formats.map(formatLabel).joined(separator: " ")
            if buckets[key] == nil { order.append(key); buckets[key] = [] }
            buckets[key]?.append(show)
        }
        return order
            .map { Line(label: $0.isEmpty ? "Normal" : $0, isPremium: !$0.isEmpty,
                        shows: (buckets[$0] ?? []).sorted { $0.time < $1.time }) }
            .sorted { $0.isPremium != $1.isPremium ? !$0.isPremium : $0.label < $1.label }
    }
}

private struct TimeChip: View {
    let show: Showtime
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = show.ticketingUrl.flatMap(URL.init(string:)) { openURL(url) }
        } label: {
            HStack(spacing: 5) {
                Text(show.time).font(.callout.weight(.semibold)).monospacedDigit()
                if let version = show.version {
                    Text(version).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                if show.isPreview {
                    Image(systemName: "sparkles").font(.caption2).foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(show.isPreview ? Color.accentColor.opacity(0.6) : .clear)
            }
        }
        .buttonStyle(.plain)
        .disabled(show.ticketingUrl == nil)
        .help(show.isPreview ? "Avant-première · réserver" : "Réserver")
    }
}

/// Ajout (code Allociné) et suppression des cinémas favoris.
private struct TheatersEditor: View {
    let viewModel: ShowtimesViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var isAdding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Cinémas favoris").font(.title2.bold())
            HStack {
                TextField("Code Allociné (ex. P0057)", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Ajouter", action: add)
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty || isAdding)
            }
            Text("Le code figure dans l'adresse de la page du cinéma sur allocine.fr (…/salle_gen_csalle=P0057.html).")
                .font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(viewModel.favorites) { favorite in
                    HStack {
                        Text(viewModel.codeLabel(favorite.code))
                        Spacer()
                        Text(favorite.code).foregroundStyle(.secondary).monospaced()
                        Button(role: .destructive) {
                            Task { await viewModel.removeFavorite(favorite) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .frame(minHeight: 200)
            HStack {
                Spacer()
                Button("Terminé") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480, height: 460)
    }

    private func add() {
        let value = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard value.range(of: #"^[A-Z]\d{4}$"#, options: .regularExpression) != nil else {
            viewModel.errorMessage = "Code cinéma invalide (ex. P0057)."
            return
        }
        isAdding = true
        Task {
            if await viewModel.addFavorite(code: value) { code = "" }
            isAdding = false
        }
    }
}
