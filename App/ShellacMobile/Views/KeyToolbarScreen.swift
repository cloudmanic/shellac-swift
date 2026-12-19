//
// KeyToolbarScreen.swift
// Shellac
//
// Created on 2026-12-17.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The settings of the key toolbar: whether it shows, its buttons in order, and the buttons
/// that can be added, by group. The list is always in edit mode, so a button can be dragged
/// or taken off at once.
struct KeyToolbarScreen: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var setup = KeyToolbarSetup.shared
    /// The shortcut that is being made or changed.
    @State private var editing: ToolbarButton?

    var body: some View {
        Form {
            Section {
                Toggle("Show Key Toolbar", isOn: $setup.shown)
            } footer: {
                Text("The toolbar sits under each terminal, and its keys go to the program in it. Swipe down on the message box to hide it, and swipe up to bring it back. A tap on the small line above the box does the same. Swipe down once more to hide the message box too, and give its room to the terminal.")
            }
            Section {
                ForEach(setup.buttons) { button in current(button) }
                    .onMove { setup.buttons.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { setup.buttons.remove(atOffsets: $0) }
            } header: {
                Text("On the Toolbar")
            } footer: {
                Text("Drag a button to move it. Tap a shortcut to change it.")
            }
            ForEach(ToolbarKey.Group.allCases) { group in
                let keys = ToolbarKey.allCases.filter { $0.group == group && !setup.has($0) }
                if !keys.isEmpty {
                    Section(group.rawValue) {
                        ForEach(keys) { key in
                            addRow { setup.add(.key(key)) } label: { KeyRowLabel(title: key.title, symbol: key.symbol, name: key.name, detail: key.detail) }
                        }
                    }
                }
            }
            commands(.claude)
            commands(.codex)
            Section {
                Button { editing = .shortcut(text: "", sends: true) } label: { Label("Add a Shortcut", systemImage: "plus") }
            } header: {
                Text("Your Own")
            } footer: {
                Text("A shortcut types its text, such as a command you use often. With Send on, it also presses Return, as the send button does.")
            }
            Section {
                Button("Reset to Defaults", role: .destructive) { setup.reset() }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Key Toolbar")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { ShortcutEditor(button: $0) }
    }

    /// A button that is on the toolbar. A shortcut opens its editor when tapped.
    @ViewBuilder private func current(_ button: ToolbarButton) -> some View {
        if let key = button.key {
            KeyRowLabel(title: key.title, symbol: key.symbol, name: key.name, detail: key.detail)
        } else {
            Button { editing = button } label: {
                KeyRowLabel(title: button.shortcutTitle, name: button.text, detail: button.sends ? "Sends" : "Types only")
            }
            .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
        }
    }

    /// The commands of an agent that are not on the toolbar, to add.
    @ViewBuilder private func commands(_ program: PaneProgram) -> some View {
        let left = program.commands.filter { !setup.has(text: $0.text) }
        if !left.isEmpty {
            Section(program.name) {
                ForEach(left) { command in
                    addRow { setup.toggle(command: command) } label: { KeyRowLabel(title: command.text, name: command.text, detail: command.detail) }
                }
            }
        }
    }

    /// A row that adds a button to the toolbar.
    private func addRow<Label: View>(_ add: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: add) {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.white, .green)
                label()
            }
        }
        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
    }
}

/// A key as the toolbar draws it, with its name and what it does beside it.
private struct KeyRowLabel: View {
    @Environment(\.theme) private var theme
    var title: String?
    var symbol: String?
    let name: String
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let symbol { Image(systemName: symbol) } else { Text(title ?? "").lineLimit(1) }
            }
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 8)
            .frame(minWidth: 40, minHeight: 30)
            .background(SwiftUI.Color(theme.interface.textPrimary).opacity(theme.isDark ? 0.13 : 0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .fixedSize()
            VStack(alignment: .leading, spacing: 1) {
                // A key that shows its name on its face needs no name beside it.
                if title != name { Text(name).lineLimit(1) }
                if let detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        .lineLimit(2)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Makes or changes a shortcut: what it types, what its button shows, and whether it sends.
private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var setup = KeyToolbarSetup.shared
    @State private var button: ToolbarButton

    /// Edits a copy of the shortcut, which is saved only on Save.
    init(button: ToolbarButton) {
        _button = State(initialValue: button)
    }

    /// True when the shortcut is not on the toolbar yet.
    private var isNew: Bool { !setup.buttons.contains { $0.id == button.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Text, such as /clear", text: $button.text)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Label (optional)", text: $button.label)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("The text is what the shortcut types. The label is what its button shows. With no label, the button shows the text.")
                }
                Section {
                    Toggle("Send", isOn: $button.sends)
                } footer: {
                    Text("On: presses Return after the text, so it is sent at once. Off: types the text for you to finish.")
                }
                if !isNew {
                    Section {
                        Button("Remove from Toolbar", role: .destructive) {
                            setup.remove(button.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Shortcut" : "Shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        button.label = button.label.trimmingCharacters(in: .whitespaces)
                        setup.update(button)
                        dismiss()
                    }
                    .disabled(button.text.isEmpty)
                }
            }
        }
    }
}
