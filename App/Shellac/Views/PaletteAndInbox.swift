//
// PaletteAndInbox.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// One thing the command palette can do.
struct PaletteItem: Identifiable {
    var title: String
    var subtitle: String = ""
    var symbol: String
    var shortcut: String = ""
    /// Tells the item apart when its title does not, such as two spaces with the same name.
    var key: String?
    var action: () -> Void

    /// The same every time the list is built. A new id on each build lets the list keep a
    /// row drawn for an item that is no longer there.
    var id: String { key ?? title }
}

extension AppModel {
    /// Everything the palette offers right now: commands first, then every space to jump to.
    var paletteItems: [PaletteItem] {
        var items: [PaletteItem] = []
        if let ref = selection {
            items += [
                PaletteItem(title: "New Tab", symbol: "plus.rectangle", shortcut: Shortcuts.newTab.label) { self.addTab(to: ref) },
                PaletteItem(title: "New Browser Tab", symbol: "globe", shortcut: Shortcuts.newBrowserTab.label) { self.addBrowserTab(to: ref) },
                PaletteItem(title: "Split Right", symbol: "rectangle.split.2x1", shortcut: Shortcuts.splitRight.label) { self.splitFocusedPane(axis: .horizontal) },
                PaletteItem(title: "Split Down", symbol: "rectangle.split.1x2", shortcut: Shortcuts.splitDown.label) { self.splitFocusedPane(axis: .vertical) },
                PaletteItem(title: "Split Left", symbol: "rectangle.split.2x1") { self.splitFocusedPane(axis: .horizontal, before: true) },
                PaletteItem(title: "Split Up", symbol: "rectangle.split.1x2") { self.splitFocusedPane(axis: .vertical, before: true) },
                PaletteItem(title: self.focusedPaneIsZoomed ? "Show All Panes" : "Zoom Pane", symbol: "arrow.up.left.and.arrow.down.right", shortcut: Shortcuts.zoomPane.label) { self.toggleZoomFocused() },
                PaletteItem(title: "Close Terminal", symbol: "xmark.rectangle", shortcut: Shortcuts.closeTerminal.label) { self.closeFocusedPane() },
                PaletteItem(title: self.state.filePanelVisible ? "Hide Files" : "Show Files", symbol: "sidebar.right", shortcut: Shortcuts.files.label) { self.toggleFilePanel() },
                PaletteItem(title: "Find File…", symbol: "magnifyingglass", shortcut: Shortcuts.findFile.label) { self.findFile() },
                PaletteItem(title: "Show Changes", symbol: "plus.forwardslash.minus", shortcut: Shortcuts.changes.label) { self.showPanel(.changes) },
                PaletteItem(title: "Show History", symbol: "clock.arrow.circlepath", shortcut: Shortcuts.history.label) { self.showPanel(.history) },
                PaletteItem(title: "Pull, Rebase and Push", symbol: "arrow.triangle.2.circlepath", shortcut: Shortcuts.sync.label) { self.syncSelectedSpace() },
                PaletteItem(title: self.settings.chatFullWidth ? "Chat in a Centered Column" : "Chat at Full Width", symbol: "arrow.left.and.right", shortcut: Shortcuts.chatWidth.label) { self.settings.chatFullWidth.toggle() },
                PaletteItem(title: "New Worktree…", symbol: "arrow.triangle.branch", shortcut: Shortcuts.newWorktree.label) { self.sheet = .newWorktree(parent: ref) },
            ]
        }
        items += [
            // The words beside the title let a search for "pull" or "push" find it too.
            PaletteItem(title: "Update All Main Branches", subtitle: "Pull and push every space on main", symbol: "arrow.triangle.2.circlepath", shortcut: Shortcuts.updateMain.label) { self.updateAllMainBranches() },
            PaletteItem(title: "New Space…", symbol: "square.stack.3d.up", shortcut: Shortcuts.newSpace.label) { self.sheet = .newSpace(project: nil) },
            PaletteItem(title: "New Project…", symbol: "folder.badge.plus") {
                self.sheet = .textPrompt(TextPrompt(title: "New Project", placeholder: "Project name", confirm: "Create") { self.createProject($0) })
            },
            PaletteItem(title: "Add Machine…", symbol: "server.rack") { self.sheet = .addMachine },
            PaletteItem(title: "Reconnect All Machines", symbol: "arrow.clockwise", shortcut: Shortcuts.reconnect.label) { self.sessions.values.forEach { $0.forceReconnect() } },
            PaletteItem(title: "Keyboard Shortcuts", symbol: "keyboard", shortcut: Shortcuts.shortcuts.label) { self.sheet = .shortcuts },
            PaletteItem(title: "Appearance: System", symbol: "circle.lefthalf.filled") { self.settings.themeMode = ThemeMode.system.rawValue },
            PaletteItem(title: "Appearance: Light", symbol: "sun.max") { self.settings.themeMode = ThemeMode.light.rawValue },
            PaletteItem(title: "Appearance: Dark", symbol: "moon") { self.settings.themeMode = ThemeMode.dark.rawValue },
        ]
        if settings.showAgentsInbox {
            items.append(PaletteItem(title: "Show Agents", symbol: "tray", shortcut: Shortcuts.agents.label) { self.inboxVisible = true })
        }
        for project in projects {
            for entry in project.spaces {
                for item in [entry] + entry.worktrees {
                    let prefix = project.name == ProjectTree.unnamedProject ? "" : "\(project.name) › "
                    items.append(PaletteItem(
                        title: "Go to \(prefix)\(item.space.name)",
                        subtitle: machines.count > 1 ? item.machineName : "",
                        symbol: item.space.worktree == nil ? "arrow.right.square" : "arrow.triangle.branch",
                        key: "space \(item.ref.machineID)/\(item.ref.spaceID)"
                    ) { self.select(item.ref) })
                }
            }
        }
        return items
    }
}

/// The ⌘K palette: type to filter, arrows to move, Return to run.
struct CommandPalette: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    /// Items whose title contains every word typed, in any order.
    private var matches: [PaletteItem] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return model.paletteItems }
        return model.paletteItems.filter { item in
            let hay = (item.title + " " + item.subtitle).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    var body: some View {
        let items = matches
        ZStack(alignment: .top) {
            SwiftUI.Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    TextField("Type a command or a space name", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16))
                        .focused($focused)
                        .onSubmit { run(items) }
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                row(item, selected: index == highlighted)
                                    .onTapGesture {
                                        highlighted = index
                                        run(items)
                                    }
                            }
                            if items.isEmpty {
                                Text("No matches").foregroundStyle(SwiftUI.Color(theme.interface.textTertiary)).padding(20)
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 340)
                    .onChange(of: highlighted) { _, new in
                        if items.indices.contains(new) { proxy.scrollTo(items[new].id) }
                    }
                }
            }
            .frame(width: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 10)
            .padding(.top, 90)
        }
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in highlighted = 0 }
        .onKeyPress(.downArrow) {
            highlighted = min(highlighted + 1, max(items.count - 1, 0))
            return .handled
        }
        .onKeyPress(.upArrow) {
            highlighted = max(highlighted - 1, 0)
            return .handled
        }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
    }

    /// One row of the palette.
    private func row(_ item: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .frame(width: 20)
                .foregroundStyle(SwiftUI.Color(selected ? theme.interface.accent : theme.interface.textSecondary))
            Text(item.title).foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            if !item.subtitle.isEmpty {
                Text(item.subtitle).foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
            Spacer()
            Text(item.shortcut).foregroundStyle(SwiftUI.Color(theme.interface.textTertiary)).font(.system(size: 12))
        }
        .font(.system(size: 13.5))
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 7).fill(SwiftUI.Color(theme.interface.selection).opacity(selected ? 1 : 0)))
        .contentShape(Rectangle())
    }

    /// Runs the highlighted item and closes the palette.
    private func run(_ items: [PaletteItem]) {
        guard items.indices.contains(highlighted) else { return }
        let action = items[highlighted].action
        close()
        action()
    }

    /// Closes the palette and returns the keyboard to the terminal.
    private func close() {
        model.paletteVisible = false
        model.focusCurrentTerminal()
    }
}

/// The list of every agent on every machine, most urgent first.
struct InboxView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let items = model.inbox
        VStack(alignment: .leading, spacing: 0) {
            Text("Agents")
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
            Divider()
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
                    Text("No agents are running").foregroundStyle(.secondary)
                    Text("Start Claude Code or another agent in a terminal and it will show here.")
                        .font(.callout).foregroundStyle(.tertiary).multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    let waiting = items.filter(\.needsYou)
                    VStack(alignment: .leading, spacing: 1) {
                        // The rows the badge counts get their own group, so they are easy to find.
                        if !waiting.isEmpty {
                            InboxHeading(text: "Needs You")
                            ForEach(waiting) { item in InboxRow(item: item) }
                            if waiting.count < items.count { InboxHeading(text: "Others").padding(.top, 6) }
                        }
                        ForEach(items.filter { !$0.needsYou }) { item in InboxRow(item: item) }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 420)
            }
        }
        .frame(width: 360)
    }
}

/// The small heading above a group of agents in the inbox.
struct InboxHeading: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: theme.metrics.uiFontSize - 2.5, weight: .semibold))
            .kerning(0.5)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
    }
}

/// One agent in the inbox.
struct InboxRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let item: AppModel.InboxItem
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(state: item.state, unseen: item.unseen && item.state == .done)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.terminal.status?.app.map(Notifier.agentName) ?? item.terminal.displayName)
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Text(item.state.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.color(for: item.state))
                }
                Text(model.machines.count > 1 ? "\(item.location) · \(item.machineName)" : item.location)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let text = item.terminal.status?.msg ?? item.terminal.status?.title, !text.isEmpty {
                    Text(text).font(.system(size: 11.5)).foregroundStyle(.tertiary).lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 7).fill(SwiftUI.Color(theme.interface.hover).opacity(hovering ? 1 : 0)))
        // A row that waits for the person carries a tint of its state's color.
        .background(RoundedRectangle(cornerRadius: 7).fill(theme.color(for: item.state).opacity(item.needsYou ? 0.12 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.reveal(machineID: item.machineID, address: item.terminal.address) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
