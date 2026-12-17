//
//  ReleaseCalendarView.swift
//  TrackerMac
//
//  Sorties des films et séries suivis : agenda groupé par jour, ou vue mensuelle avec
//  les affiches dans les cases. Les annonces sans date sont regroupées à part.
//

import SwiftUI

struct ReleaseCalendarView: View {
    private enum Mode: String { case agenda, month }

    @State private var viewModel = ReleaseCalendarViewModel()
    @AppStorage("releases.mode") private var mode = Mode.agenda
    @State private var month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()

    private var days: [(date: String, items: [ReleaseCalendarItem])] {
        Dictionary(grouping: viewModel.items, by: \.date)
            .map { ($0.key, $0.value) }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Picker("Affichage", selection: $mode) {
                    Text("Agenda").tag(Mode.agenda)
                    Text("Mois").tag(Mode.month)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                switch mode {
                case .agenda: agenda
                case .month: MonthGrid(month: $month, items: viewModel.items)
                }
                if !viewModel.pendingItems.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeader("À venir", subtitle: "Annoncés, date à confirmer")
                        releaseGrid(viewModel.pendingItems)
                    }
                }
            }
            .padding(Metrics.margin)
            // Pleine largeur même vide : sinon les messages superposés passent à un mot par ligne.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if viewModel.isLoading && viewModel.items.isEmpty && viewModel.pendingItems.isEmpty {
                ProgressView()
            } else if viewModel.trackedCount == 0 && !viewModel.isLoading {
                ContentUnavailableView("Aucun suivi", systemImage: "calendar",
                                       description: Text("Ajoutez des films et séries à « À voir » pour suivre leurs sorties."))
            } else if viewModel.items.isEmpty && viewModel.pendingItems.isEmpty && !viewModel.isLoading {
                ContentUnavailableView("Aucune sortie à venir", systemImage: "calendar")
            }
        }
        .navigationTitle("Sorties")
        .toolbar {
            ToolbarItem {
                Button("Actualiser", systemImage: "arrow.clockwise") {
                    Task { await viewModel.load(forceRefresh: true) }
                }
                .keyboardShortcut("r")
                .disabled(viewModel.isLoading)
            }
        }
        .task { await viewModel.load() }
        .errorAlert($viewModel.errorMessage)
    }

    private var agenda: some View {
        LazyVStack(alignment: .leading, spacing: 30) {
            ForEach(days, id: \.date) { day in
                HStack(alignment: .top, spacing: 24) {
                    DayBadge(date: day.date)
                        .frame(width: 70)
                    releaseGrid(day.items)
                }
            }
        }
    }

    private func releaseGrid(_ items: [ReleaseCalendarItem]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 14)], alignment: .leading,
                  spacing: 14) {
            ForEach(items) { item in
                ReleaseCard(item: item)
                    .contextMenu {
                        Button("Ne plus suivre", systemImage: "bell.slash", role: .destructive) {
                            Task { await viewModel.remove(item) }
                        }
                    }
            }
        }
    }
}

/// Date d'un groupe de l'agenda : jour du mois en grand, jour de la semaine et mois.
private struct DayBadge: View {
    let date: String

    var body: some View {
        if let value = DateOnlyFormatter.date(from: date) {
            let isToday = Calendar.current.isDateInToday(value)
            VStack(spacing: 0) {
                Text(value, format: .dateTime.weekday(.abbreviated))
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                Text(value, format: .dateTime.day())
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Text(value, format: .dateTime.month(.abbreviated))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text(date).font(.caption)
        }
    }
}

private struct ReleaseCard: View {
    let item: ReleaseCalendarItem

    var body: some View {
        NavigationLink(value: MediaRoute(tmdbId: item.tmdbId, type: item.type)) {
            HStack(spacing: 14) {
                PosterImage(path: item.posterPath, size: "w185", cornerRadius: 6)
                    .frame(width: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.kind.uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(.tint)
                    Text(item.title).font(.headline).lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(.background.secondary, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5) }
            .hoverLift(1.015)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Mois

private struct MonthGrid: View {
    @Binding var month: Date
    let items: [ReleaseCalendarItem]

    private let calendar = Calendar.current

    private var byDay: [Date: [ReleaseCalendarItem]] {
        Dictionary(grouping: items.compactMap { item in
            DateOnlyFormatter.date(from: item.date).map { (calendar.startOfDay(for: $0), item) }
        }, by: \.0).mapValues { $0.map(\.1) }
    }

    /// Cases du mois, en commençant au premier jour de la semaine (nil = case vide).
    private var cells: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: interval.start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let days = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        return Array(repeating: nil, count: leading) + days
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return Array(symbols[start...] + symbols[..<start])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.title.bold())
                    .textCase(nil)
                Spacer()
                Button("Aujourd'hui") {
                    month = calendar.dateInterval(of: .month, for: Date())?.start ?? Date()
                }
                ControlGroup {
                    Button("Mois précédent", systemImage: "chevron.left") { shift(-1) }
                    Button("Mois suivant", systemImage: "chevron.right") { shift(1) }
                }
                .fixedSize()
            }

            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    ForEach(weekdaySymbols, id: \.self) { symbol in
                        Text(symbol.capitalized)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(Array(stride(from: 0, to: cells.count, by: 7)), id: \.self) { start in
                    GridRow {
                        ForEach(0..<7, id: \.self) { offset in
                            let index = start + offset
                            if index < cells.count, let day = cells[index] {
                                DayCell(day: day, items: byDay[day] ?? [])
                            } else {
                                Color.clear.frame(maxWidth: .infinity, minHeight: 110)
                            }
                        }
                    }
                }
            }
        }
    }

    private func shift(_ months: Int) {
        withAnimation(.smooth) {
            month = calendar.date(byAdding: .month, value: months, to: month) ?? month
        }
    }
}

private struct DayCell: View {
    let day: Date
    let items: [ReleaseCalendarItem]

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        VStack(alignment: .leading, spacing: 6) {
            Text(day, format: .dateTime.day())
                .font(.callout.weight(isToday ? .bold : .medium))
                .foregroundStyle(isToday ? .white : .primary)
                .frame(width: 26, height: 26)
                .background(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .circle)
            HStack(spacing: 4) {
                ForEach(items.prefix(3)) { item in
                    NavigationLink(value: MediaRoute(tmdbId: item.tmdbId, type: item.type)) {
                        PosterImage(path: item.posterPath, size: "w92", cornerRadius: 4)
                            .frame(width: 34)
                    }
                    .buttonStyle(.plain)
                    .help("\(item.title) · \(item.subtitle)")
                }
                if items.count > 3 {
                    Text("+\(items.count - 3)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        .background(.background.secondary.opacity(items.isEmpty ? 0.4 : 1), in: .rect(cornerRadius: 10, style: .continuous))
    }
}
