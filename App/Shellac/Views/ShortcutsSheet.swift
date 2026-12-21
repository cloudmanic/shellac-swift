//
// ShortcutsSheet.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import SwiftUI

/// One line of the Keyboard Shortcuts sheet: what a key does, and the keys to press.
struct ShortcutRow: Identifiable {
    let title: String
    /// Each entry is drawn as one key cap.
    let keys: [String]

    var id: String { title }

    /// A row for a menu key.
    init(_ title: String, _ shortcut: KeyboardShortcut) {
        self.title = title
        keys = [shortcut.label]
    }

    /// A row for keys that work only in one place, such as a text box, and so are in no menu.
    init(_ title: String, keys: String...) {
        self.title = title
        self.keys = keys
    }
}

/// A heading of the Keyboard Shortcuts sheet and the rows under it.
struct ShortcutGroup: Identifiable {
    let title: String
    let rows: [ShortcutRow]

    var id: String { title }

    /// Every group, in the order the sheet shows them.
    static let all: [ShortcutGroup] = [
        ShortcutGroup(title: "General", rows: [
            ShortcutRow("Command Palette", Shortcuts.palette),
            ShortcutRow("Keyboard Shortcuts", Shortcuts.shortcuts),
            ShortcutRow("Settings", Shortcuts.settings),
            ShortcutRow("Agents", Shortcuts.agents),
            ShortcutRow("Reconnect All Machines", Shortcuts.reconnect),
        ]),
        ShortcutGroup(title: "Spaces and Tabs", rows: [
            ShortcutRow("New Space", Shortcuts.newSpace),
            ShortcutRow("New Worktree", Shortcuts.newWorktree),
            ShortcutRow("New Tab", Shortcuts.newTab),
            ShortcutRow("New Browser Tab", Shortcuts.newBrowserTab),
            ShortcutRow("Close Tab", Shortcuts.closeTab),
            ShortcutRow("Next Tab", Shortcuts.nextTab),
            ShortcutRow("Previous Tab", Shortcuts.previousTab),
            ShortcutRow("Go to Tab 1 to 9", keys: "\(Shortcuts.tab(1).label) – \(Shortcuts.tab(9).label)"),
        ]),
        ShortcutGroup(title: "Terminals", rows: [
            ShortcutRow("Split Right", Shortcuts.splitRight),
            ShortcutRow("Split Down", Shortcuts.splitDown),
            ShortcutRow("Zoom Pane or Show All", Shortcuts.zoomPane),
            ShortcutRow("Next Terminal", Shortcuts.nextTerminal),
            ShortcutRow("Previous Terminal", Shortcuts.previousTerminal),
            ShortcutRow("Close Terminal", Shortcuts.closeTerminal),
            ShortcutRow("Bigger Text", Shortcuts.biggerText),
            ShortcutRow("Smaller Text", Shortcuts.smallerText),
        ]),
        ShortcutGroup(title: "Chat", rows: [
            ShortcutRow("Show Chat or Terminal", Shortcuts.toggleChat),
            ShortcutRow("Full Width or Column", Shortcuts.chatWidth),
            ShortcutRow("Send", keys: "↩"),
            ShortcutRow("New Line", keys: "⌥↩"),
            ShortcutRow("Messages You Sent Before", keys: "↑", "↓"),
            ShortcutRow("Paste a Picture", keys: "⌘V"),
            ShortcutRow("Command List: Move", keys: "↑", "↓"),
            ShortcutRow("Command List: Fill In", keys: "⇥"),
            ShortcutRow("Command List: Close", keys: "esc"),
        ]),
        ShortcutGroup(title: "Files", rows: [
            ShortcutRow("Show or Hide the Panel", Shortcuts.files),
            ShortcutRow("Find File", Shortcuts.findFile),
            ShortcutRow("Search: Move and Open", keys: "↑", "↓", "↩"),
            ShortcutRow("Back", keys: "esc"),
        ]),
        ShortcutGroup(title: "Git", rows: [
            ShortcutRow("Show Changes", Shortcuts.changes),
            ShortcutRow("Show History", Shortcuts.history),
            ShortcutRow("Pull, Rebase and Push", Shortcuts.sync),
            ShortcutRow("Update All Main Branches", Shortcuts.updateMain),
            ShortcutRow("Commit the Message", keys: "⌘↩"),
            ShortcutRow("Back", keys: "esc"),
        ]),
        ShortcutGroup(title: "Browser", rows: [
            ShortcutRow("Reload Page", Shortcuts.reloadPage),
            ShortcutRow("Show or Hide the Toolbar", Shortcuts.browserToolbar),
            ShortcutRow("Type an Address", Shortcuts.openLocation),
        ]),
    ]
}

/// The list of every key the app answers to, in groups. It opens from the Help menu.
struct ShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    /// How many groups go in the left column. The rest go in the right one.
    private static let leftGroups = 3

    var body: some View {
        VStack(spacing: 0) {
            Text("Keyboard Shortcuts")
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
            Divider()
            // No scroll area: the whole list fits on any Mac screen, and is read at a glance.
            HStack(alignment: .top, spacing: 32) {
                column(ShortcutGroup.all.prefix(Self.leftGroups))
                column(ShortcutGroup.all.dropFirst(Self.leftGroups))
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 720)
        // Escape closes the sheet too.
        .background(Button("") { dismiss() }.keyboardShortcut(.cancelAction).opacity(0))
    }

    /// A column of groups, each with its heading.
    private func column(_ groups: ArraySlice<ShortcutGroup>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 0) {
                    Text(group.title.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .kerning(0.5)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                    ForEach(group.rows) { row in line(row) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One row: what the key does on the left, its key caps on the right.
    private func line(_ row: ShortcutRow) -> some View {
        HStack(spacing: 4) {
            Text(row.title)
                .font(.system(size: 13))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .lineLimit(1)
            Spacer(minLength: 12)
            ForEach(row.keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 22, minHeight: 20)
                    .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .frame(minHeight: 23)
        .accessibilityElement(children: .combine)
    }
}
