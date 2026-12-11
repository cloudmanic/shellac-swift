//
// SidebarView.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import HerdrKit
import SwiftUI

/// One space (or worktree) row in the sidebar.
struct SpaceRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let entry: SpaceEntry
    let isWorktree: Bool
    @State private var hovering = false

    var body: some View {
        let selected = model.selection == entry.ref
        let state = model.aggregateState(machineID: entry.ref.machineID, paneIDs: entry.space.paneIDs)
        let offline = model.session(entry.ref.machineID)?.phase != .connected
        HStack(spacing: 8) {
            Image(systemName: isWorktree ? "arrow.triangle.branch" : "square.stack.3d.up")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SwiftUI.Color(selected ? theme.interface.accent : theme.interface.textTertiary))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.space.name)
                    .font(.system(size: theme.metrics.uiFontSize, weight: selected ? .medium : .regular))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(1)
                // The machine is named only when there is more than one, to keep rows quiet.
                if model.machines.count > 1, !isWorktree {
                    Text(entry.machineName)
                        .font(.system(size: theme.metrics.uiFontSize - 2.5))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if offline {
                Image(systemName: "bolt.slash")
                    .font(.system(size: 9))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .help("Not connected")
            } else if state != nil {
                StatusDot(state: state)
            }
        }
        .padding(.leading, isWorktree ? 26 : 10)
        .padding(.trailing, 10)
        .frame(minHeight: theme.metrics.sidebarRowHeight + (model.machines.count > 1 && !isWorktree ? 6 : 0))
        .background(
            RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius)
                .fill(SwiftUI.Color(selected ? theme.interface.selection : theme.interface.hover).opacity(selected || hovering ? 1 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.select(entry.ref) }
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityLabel("\(isWorktree ? "Worktree" : "Space") \(entry.space.name)\(state.map { ", \($0.title)" } ?? "")")
    }

    /// The right-click menu for a space.
    @ViewBuilder private var menu: some View {
        Button("New Worktree…") { model.sheet = .newWorktree(parent: entry.ref) }
        Button("Rename…") {
            model.sheet = .textPrompt(TextPrompt(title: "Rename Space", placeholder: "Space name", initial: entry.space.name) { name in
                model.renameSpace(entry.ref, to: name)
            })
        }
        if !isWorktree {
            Menu("Move to Project") {
                ForEach(model.projectNames.filter { $0 != entry.space.project }, id: \.self) { name in
                    Button(name) { model.moveSpace(entry.ref, toProject: name) }
                }
                Divider()
                Button("New Project…") {
                    model.sheet = .textPrompt(TextPrompt(title: "New Project", placeholder: "Project name", confirm: "Create") { name in
                        model.createProject(name)
                        model.moveSpace(entry.ref, toProject: name.trimmingCharacters(in: .whitespaces))
                    })
                }
            }
        }
        Divider()
        Button(isWorktree ? "Remove Worktree…" : "Remove Space…", role: .destructive) { model.confirmDeleteSpace(entry.ref) }
    }
}

/// A project heading with its spaces under it.
struct ProjectSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let project: ProjectEntry
    @State private var hovering = false

    var body: some View {
        let collapsed = model.state.collapsedProjects.contains(project.name)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .frame(width: 10)
                Text(project.name.uppercased())
                    .font(.system(size: theme.metrics.uiFontSize - 2.5, weight: .semibold))
                    .kerning(0.5)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(1)
                Spacer()
                IconButton(symbol: "plus", help: "New Space in \(project.name)", size: 20) {
                    model.sheet = .newSpace(project: project.name == ProjectTree.unnamedProject ? nil : project.name)
                }
                .opacity(hovering ? 1 : 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .frame(height: 26)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { model.toggleCollapsed(project.name) } }
            .draggable("project:" + project.name)
            .dropDestination(for: String.self) { items, _ in
                guard let item = items.first, item.hasPrefix("project:") else { return false }
                model.moveProject(String(item.dropFirst(8)), before: project.name)
                return true
            }
            .contextMenu {
                Button("New Space…") { model.sheet = .newSpace(project: project.name == ProjectTree.unnamedProject ? nil : project.name) }
                if project.name != ProjectTree.unnamedProject {
                    Button("Rename Project…") {
                        model.sheet = .textPrompt(TextPrompt(title: "Rename Project", placeholder: "Project name", initial: project.name) { name in
                            model.renameProject(project.name, to: name)
                        })
                    }
                    if project.spaces.isEmpty {
                        Button("Remove Project", role: .destructive) { model.deleteEmptyProject(project.name) }
                    }
                }
            }
            .accessibilityAddTraits(.isHeader)

            if !collapsed {
                if project.spaces.isEmpty {
                    Text("No spaces yet")
                        .font(.system(size: theme.metrics.uiFontSize - 1))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                        .padding(.leading, 28)
                        .frame(height: 24)
                }
                ForEach(project.spaces) { entry in
                    SpaceRow(entry: entry, isWorktree: false)
                    ForEach(entry.worktrees) { worktree in
                        SpaceRow(entry: worktree, isWorktree: true)
                    }
                }
            }
        }
        .padding(.bottom, 10)
    }
}

/// Terminals that are in no space, with a way to open each one.
struct UnsortedSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let groups: [(MachineConfig, [CoreTerminal])] = model.machines.compactMap { machine in
            // Until a machine's layout has loaded, every terminal would look unsorted.
            guard let store = model.store(machine.id), store.loaded else { return nil }
            let list = store.unsortedTerminals
            return list.isEmpty ? nil : (machine, list)
        }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                Text("NOT IN A SPACE")
                    .font(.system(size: theme.metrics.uiFontSize - 2.5, weight: .semibold))
                    .kerning(0.5)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .padding(.leading, 23)
                    .frame(height: 26)
                Text("Terminals that were started outside Herdr Plus. Click one to open it.")
                    .font(.system(size: theme.metrics.uiFontSize - 2.5))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 23)
                    .padding(.trailing, 10)
                    .padding(.bottom, 4)
                ForEach(groups, id: \.0.id) { machine, terminals in
                    ForEach(terminals) { terminal in
                        UnsortedRow(machine: machine, terminal: terminal)
                    }
                }
            }
            .padding(.bottom, 10)
        }
    }
}

/// One terminal that is in no space. A click opens it.
struct UnsortedRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let machine: MachineConfig
    let terminal: CoreTerminal
    @State private var hovering = false

    var body: some View {
        let canAdopt = model.selection?.machineID == machine.id
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(terminal.displayName)
                    .font(.system(size: theme.metrics.uiFontSize - 0.5))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(1)
                Text(model.machines.count > 1 ? "\(machine.name) · \(folder)" : folder)
                    .font(.system(size: theme.metrics.uiFontSize - 2.5))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            if terminal.agentState != nil { StatusDot(state: terminal.agentState) }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: theme.metrics.sidebarRowHeight + 4)
        .background(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius).fill(SwiftUI.Color(theme.interface.hover).opacity(hovering ? 1 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.open(terminal: terminal, machineID: machine.id) }
        .contextMenu {
            Button("Open") { model.open(terminal: terminal, machineID: machine.id) }
            Button("Open in Current Space") {
                if let ref = model.selection { model.adopt(terminal: terminal, machineID: machine.id, into: ref) }
            }
            .disabled(!canAdopt)
            Button("Open in New Space") { model.openInNewSpace(terminal: terminal, machineID: machine.id) }
            Divider()
            Button("Close Terminal", role: .destructive) { model.kill(terminal: terminal, machineID: machine.id) }
        }
        .help("Click to open this terminal in a space")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// The folder the terminal is in, which tells a person more than the terminal's address.
    private var folder: String {
        let path = terminal.currentDirectory ?? ""
        let home = "/Users/"
        // A path in a home folder is shown from `~`, the way a shell prompt shows it.
        if path.hasPrefix(home), let slash = path.dropFirst(home.count).firstIndex(of: "/") { return "~" + path[slash...] }
        return path.isEmpty ? terminal.address : path
    }
}

/// The strip at the bottom of the sidebar that shows each machine's connection.
struct MachineStrip: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
            VStack(spacing: 1) {
                ForEach(model.machines) { machine in
                    MachineRow(machine: machine)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }
}

/// One machine in the bottom strip.
struct MachineRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let machine: MachineConfig
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        let phase = model.session(machine.id)?.phase ?? .idle
        let info = ConnectionText(phase: phase, machine: machine)
        HStack(spacing: 8) {
            Group {
                if info.busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(phase == .connected ? SwiftUI.Color(theme.status.done) : SwiftUI.Color(theme.status.blocked)).frame(width: 7, height: 7)
                }
            }
            .frame(width: 16)
            Text(machine.name)
                .font(.system(size: theme.metrics.uiFontSize - 1))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius).fill(SwiftUI.Color(theme.interface.hover).opacity(hovering ? 1 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { showing = true }
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 8) {
                Text(machine.name).font(.headline)
                Text(machine.sshHost.map { "ssh \($0)" } ?? "This Mac")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(info.title)
                if let detail = info.detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if let hello = model.session(machine.id)?.hello, phase == .connected {
                    Text("Herdr Core \(hello.version) · \(model.session(machine.id)?.terminals.count ?? 0) terminals")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if phase != .connected {
                    Button("Try Now") { model.session(machine.id)?.reconnectNow() }
                }
            }
            .padding(14)
            .frame(width: 300, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(machine.name): \(info.title)")
    }
}

/// The left side of the window: projects, spaces, worktrees, unsorted terminals and machines.
struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.projects) { project in
                        ProjectSection(project: project)
                    }
                    UnsortedSection()
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
            }
            TrialBanner()
            MachineStrip()
        }
        .background(SwiftUI.Color(theme.interface.sidebar))
        .contextMenu {
            Button("New Space…") { model.sheet = .newSpace(project: nil) }
            Button("New Project…") {
                model.sheet = .textPrompt(TextPrompt(title: "New Project", placeholder: "Project name", confirm: "Create") { model.createProject($0) })
            }
            Button("Add Machine…") { model.sheet = .addMachine }
        }
    }
}
