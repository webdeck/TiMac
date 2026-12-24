//
//  FavoritesView.swift
//  TiMac
//

import SwiftUI

/// The Favorites menu.
struct FavoritesCommands: Commands {
    private let model = FavoritesModel.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Favorites") {
            ForEach(Array(model.favorites.enumerated()), id: \.element.id) { index, favorite in
                let button = Button(favorite.name) { model.switchTo(favorite) }
                if (index < 9) {
                    button.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .control])
                } else {
                    button
                }
            }
            if (!model.favorites.isEmpty) {
                Divider()
            }
            Button("Add Current Setup…") { model.addWithPrompt() }
            if let current = model.current {
                Button("Update “\(current.name)”…") { model.updateWithPrompt(current) }
            }
            Button("Import…") { model.importWithPanel() }
            Button("Manage Favorites…") { openWindow(id: AppWindowId.favorites.rawValue) }
        }
    }
}


/// Window > Favorites: the list in the menu's order, and what the selected one sets up.
struct FavoritesView: View {
    private let model = FavoritesModel.shared
    @State private var selection: UUID?

    private var selected: Favorite? { model.favorites.first { $0.id == selection } }
    private var index: Int? { model.favorites.firstIndex { $0.id == selection } }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                List(selection: $selection) {
                    ForEach(model.favorites) { favorite in
                        Text(favorite.name).tag(favorite.id)
                    }
                    .onMove { model.move(from: $0, to: $1) }
                }
                .frame(width: 240)
                .onDeleteCommand { selected.map(model.removeWithPrompt) }
                GroupBox {
                    ScrollView {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                            ForEach(selected?.summary ?? [], id: \.title) { row in
                                GridRow {
                                    Text(row.title).foregroundStyle(.secondary)
                                    Text(row.value).textSelection(.enabled)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(6)
                    }
                    .overlay {
                        if (selected == nil) {
                            Text(model.favorites.isEmpty ? "Add keeps every setting and what is inserted now." : "Select a favorite to see its setup.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                Button("Add…") { model.addWithPrompt() }
                    .help("Add the current settings, cartridge, disks and tapes")
                Button("Import…") { model.importWithPanel() }
                Spacer()
                Group {
                    Button("Move Up", systemImage: "arrow.up") { move(by: -1) }
                        .labelStyle(.iconOnly)
                        .disabled((index ?? 0) == 0)
                    Button("Move Down", systemImage: "arrow.down") { move(by: 1) }
                        .labelStyle(.iconOnly)
                        .disabled(index == model.favorites.count - 1)
                    Button("Rename…") { selected.map(model.renameWithPrompt) }
                    Button("Duplicate") { selection = selected.flatMap { model.duplicate($0.id)?.id } }
                    Button("Update…") { selected.map(model.updateWithPrompt) }
                        .help("Replace it with the current settings, cartridge, disks and tapes")
                    Button("Export…") { selected.map(model.exportWithPanel) }
                    Button("Remove…") { selected.map(model.removeWithPrompt) }
                    Button("Switch To") { selected.map(model.switchTo) }
                        .keyboardShortcut(.defaultAction)
                }
                .disabled(selected == nil)
            }
        }
        .padding()
    }

    private func move(by offset: Int) {
        guard let index else { return }
        model.move(from: [index], to: offset < 0 ? index - 1 : index + 2)
    }
}
