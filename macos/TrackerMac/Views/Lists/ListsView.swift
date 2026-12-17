//
//  ListsView.swift
//  TrackerMac
//
//  Toutes les listes : listes système (à voir, vus, j'aime) et listes perso, avec
//  création, renommage et suppression. Le modèle est partagé avec la barre latérale.
//

import SwiftUI

struct ListsView: View {
    let model: ListsViewModel

    @State private var editor: ListEditor?
    @State private var listToDelete: MediaListSummary?

    private struct ListEditor: Identifiable {
        let id = UUID()
        var list: MediaListSummary?
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                section("Bibliothèque", model.lists.filter(\.isSystem))
                section("Mes listes", model.lists.filter { !$0.isSystem })
            }
            .padding(Metrics.margin)
            // Pleine largeur même vide : sinon les messages superposés passent à un mot par ligne.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            if model.isLoading && model.lists.isEmpty {
                ProgressView()
            } else if let error = model.errorMessage, model.lists.isEmpty {
                ContentUnavailableView("Listes indisponibles", systemImage: "wifi.slash", description: Text(error))
            }
        }
        .navigationTitle("Listes")
        .toolbar {
            Button("Nouvelle liste", systemImage: "plus") { editor = ListEditor() }
                .keyboardShortcut("n")
        }
        .sheet(item: $editor) { editor in
            ListEditorSheet(list: editor.list) { name, description in
                if let list = editor.list {
                    await model.update(list, name: name, description: description)
                } else {
                    await model.createList(name: name, description: description)
                }
            }
        }
        .confirmationDialog("Supprimer la liste « \(listToDelete?.displayName ?? "") » ?",
                            isPresented: Binding(get: { listToDelete != nil }, set: { if !$0 { listToDelete = nil } })) {
            Button("Supprimer", role: .destructive) {
                if let list = listToDelete { Task { await model.delete(list) } }
                listToDelete = nil
            }
        } message: {
            Text("Les films et séries ne sont pas supprimés, seulement la liste.")
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private func section(_ title: String, _ lists: [MediaListSummary]) -> some View {
        if !lists.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: 16)], spacing: 16) {
                    ForEach(lists) { list in
                        NavigationLink(value: ListRoute(listId: list.routeId, title: list.displayName)) {
                            ListCard(list: list)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !list.isSystem {
                                Button("Modifier…", systemImage: "pencil") { editor = ListEditor(list: list) }
                                Button("Supprimer…", systemImage: "trash", role: .destructive) { listToDelete = list }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ListCard: View {
    let list: MediaListSummary

    private var symbol: String {
        switch list.routeId {
        case "watchlist": "bookmark.fill"
        case "seen": "checkmark.circle.fill"
        case "liked": "heart.fill"
        default: "list.bullet"
        }
    }

    private var tint: Color {
        switch list.routeId {
        case "watchlist": .orange
        case "seen": .green
        case "liked": .pink
        default: .accentColor
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(tint.gradient, in: .rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(list.displayName).font(.headline).lineLimit(1)
                Text(list.itemsCount == 1 ? "1 titre" : "\(list.itemsCount) titres")
                    .font(.callout).foregroundStyle(.secondary)
                if let description = list.description, !description.isEmpty {
                    Text(description).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(.background.secondary, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5) }
        .hoverLift(1.02)
    }
}

/// Création / modification d'une liste.
private struct ListEditorSheet: View {
    let list: MediaListSummary?
    let save: (String, String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(list == nil ? "Nouvelle liste" : "Modifier la liste").font(.title2.bold())
            Form {
                TextField("Nom", text: $name)
                TextField("Description", text: $description, prompt: Text("Optionnelle"), axis: .vertical)
                    .lineLimit(3...5)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Annuler", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(list == nil ? "Créer" : "Enregistrer") {
                    isSaving = true
                    Task {
                        await save(name.trimmingCharacters(in: .whitespaces), description)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
            }
        }
        .padding(22)
        .frame(width: 440)
        .onAppear {
            name = list?.name ?? ""
            description = list?.description ?? ""
        }
    }
}
