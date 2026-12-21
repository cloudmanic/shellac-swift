//
// SidebarView.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The tree line in front of a worktree row: down from the row above, then across to the
/// row's name. It runs on to the next row unless this is the last worktree.
struct TreeBranch: Shape {
    let isLast: Bool

    /// Draws the line a little past the row's edges, so the lines of rows in a list meet.
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let x = rect.minX + 8
        path.move(to: CGPoint(x: x, y: rect.minY - 3))
        path.addLine(to: CGPoint(x: x, y: isLast ? rect.midY : rect.maxY + 3))
        path.move(to: CGPoint(x: x, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

/// How far a checkout is from its branch on the server: a down arrow with the commits to
/// pull, and an up arrow with the commits to push. It shows nothing when they are level.
struct GitDrift: View {
    @Environment(\.theme) private var theme
    let status: GitStatus

    var body: some View {
        HStack(spacing: 4) {
            if status.behind > 0 {
                Text("↓\(status.behind)")
                    .foregroundStyle(SwiftUI.Color(theme.status.blocked))
                    .help("\(status.behind) to pull: the server has commits that are not here. Counted from the last fetch.")
            }
            if status.ahead > 0 {
                Text("↑\(status.ahead)")
                    .foregroundStyle(SwiftUI.Color(theme.status.done))
                    .help("\(status.ahead) to push: commits here that the server does not have.")
            }
        }
        .monospacedDigit()
        .fixedSize()
        .accessibilityLabel("\(status.behind) behind, \(status.ahead) ahead")
    }
}

/// What the update of every main branch is doing to a space: a spinner while it waits or
/// runs, and a warning when it had a conflict or could not update. The warning's tooltip
/// says why.
struct MainUpdateMark: View {
    @Environment(\.theme) private var theme
    let progress: MainUpdateProgress

    var body: some View {
        switch progress {
        case .waiting, .working:
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.7)
                .frame(width: 12, height: 12)
                .help(progress == .working ? "Updating from the server…" : "Waiting its turn to update…")
        case .finished(let result) where result.needsLook:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
                .foregroundStyle(SwiftUI.Color(theme.status.error))
                .help(result.summary)
        case .finished:
            EmptyView()
        }
    }
}

/// One space (or worktree) row in the sidebar.
struct SpaceRow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let entry: SpaceEntry
    let isWorktree: Bool
    /// True for the last worktree of a space, where the tree line ends.
    var isLast = false
    /// The edge where a dragged item would land, when it would land beside this row.
    var landing: VerticalEdge?
    @State private var hovering = false

    var body: some View {
        let selected = model.selection == entry.ref
        let state = model.aggregateState(machineID: entry.ref.machineID, paneIDs: entry.space.paneIDs)
        let offline = model.session(entry.ref.machineID)?.phase != .connected
        let git = model.gitStatus(entry.ref)
        let update = model.mainUpdate(entry.ref)
        // The machine is named only when there is more than one, to keep rows quiet.
        let machine = model.machines.count > 1 && !isWorktree ? entry.machineName : nil
        HStack(spacing: 8) {
            if isWorktree {
                // The line comes down from the space's icon and turns to this row.
                TreeBranch(isLast: isLast)
                    .stroke(SwiftUI.Color(theme.interface.textTertiary).opacity(0.6), lineWidth: 1)
                    .frame(width: 20)
            } else {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(selected ? theme.interface.accent : theme.interface.textTertiary))
                    .frame(width: 16)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.space.name)
                    .font(.system(size: theme.metrics.uiFontSize - (isWorktree ? 1 : 0), weight: selected ? .medium : .regular))
                    .foregroundStyle(SwiftUI.Color(isWorktree && !selected ? theme.interface.textSecondary : theme.interface.textPrimary))
                    .lineLimit(1)
                // A worktree's name is its branch, so only a space gets the line under its name.
                if !isWorktree, machine != nil || git != nil {
                    HStack(spacing: 5) {
                        if let machine {
                            Text(machine).lineLimit(1).layoutPriority(1)
                        }
                        if machine != nil, git != nil {
                            Text("·")
                        }
                        if let git {
                            Text(git.branch)
                                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            GitDrift(status: git).layoutPriority(2)
                            if let update { MainUpdateMark(progress: update) }
                        }
                    }
                    .font(.system(size: theme.metrics.uiFontSize - 1))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
            }
            Spacer(minLength: 4)
            if isWorktree, let git {
                GitDrift(status: git).font(.system(size: theme.metrics.uiFontSize - 1))
                if let update { MainUpdateMark(progress: update) }
            }
            if offline {
                Image(systemName: "bolt.slash")
                    .font(.system(size: 9))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .help("Not connected")
            } else if state != nil {
                StatusDot(state: state)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .frame(height: isWorktree ? theme.metrics.sidebarRowHeight - 4 : nil)
        .frame(minHeight: isWorktree ? nil : theme.metrics.sidebarRowHeight + (machine != nil || git != nil ? 9 : 0))
        .background(
            RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius)
                .fill(SwiftUI.Color(selected ? theme.interface.selection : theme.interface.hover).opacity(selected || hovering ? 1 : 0))
        )
        .contentShape(Rectangle())
        .overlay(alignment: landing == .top ? .top : .bottom) { if landing != nil { LandingLine() } }
        .onHover { hovering = $0 }
        .onTapGesture { model.select(entry.ref) }
        .sidebarItem(.space(entry.ref), model: model)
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

/// The line that shows where a dragged project or space will land. It sits in the gap
/// between two rows, so it belongs to neither.
struct LandingLine: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Capsule()
            .fill(SwiftUI.Color(theme.interface.accent))
            .frame(height: 2)
            .padding(.horizontal, 6)
            .allowsHitTesting(false)
    }
}

/// The place of each sidebar row that can be dragged, in the list's own space.
struct SidebarFramesKey: PreferenceKey {
    static let defaultValue: [SidebarItem: CGRect] = [:]

    /// Joins the frames reported by each row.
    static func reduce(value: inout [SidebarItem: CGRect], nextValue: () -> [SidebarItem: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// The name of the space that sidebar rows report their frames in.
    static var sidebarList: String { "sidebar-list" }

    /// Makes a sidebar row something that can be dragged, and a place to drop on. The drag
    /// is a plain gesture and not a system drag, so a click on the row still selects it.
    func sidebarItem(_ item: SidebarItem, model: AppModel) -> some View {
        opacity(model.sidebarDrag == item ? 0.4 : 1)
            .background(GeometryReader { box in
                SwiftUI.Color.clear.preference(key: SidebarFramesKey.self, value: [item: box.frame(in: .named(Self.sidebarList))])
            })
            .simultaneousGesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.sidebarList))
                    .onChanged { model.dragSidebar(item, to: $0.location.y) }
                    .onEnded { _ in model.dropSidebarItem() }
            )
    }
}

/// A project heading with its spaces under it.
struct ProjectSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let project: ProjectEntry
    /// True while the sidebar search has text. Every project then shows open, so no match hides.
    var searching = false
    @State private var hovering = false

    /// The edge of a space's row where the dragged item would land, if it lands beside it.
    /// "After" a space with worktrees means under its last worktree.
    private func landing(row: SpaceEntry, under space: SpaceEntry) -> VerticalEdge? {
        guard let drop = model.sidebarDrop, case .space(let target) = drop.target else { return nil }
        if target == row.ref, row.ref != space.ref || !drop.after || space.worktrees.isEmpty { return drop.after ? .bottom : .top }
        return target == space.ref && drop.after && row.ref == space.worktrees.last?.ref ? .bottom : nil
    }

    var body: some View {
        let collapsed = !searching && model.state.collapsedProjects.contains(project.name)
        let drop = model.sidebarDrop?.target == .project(project.name) ? model.sidebarDrop : nil
        // A project lands above or below this whole project; a space lands under the heading.
        let draggingProject = { if case .project = model.sidebarDrag { return true }; return false }()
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
            .onTapGesture {
                if !searching { withAnimation(.easeOut(duration: 0.15)) { model.toggleCollapsed(project.name) } }
            }
            .overlay(alignment: .bottom) { if drop != nil, !draggingProject { LandingLine() } }
            .sidebarItem(.project(project.name), model: model)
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
                    // A gap above each space but the first keeps a space and its worktrees
                    // together as one group, apart from the next space.
                    SpaceRow(entry: entry, isWorktree: false, landing: landing(row: entry, under: entry))
                        .padding(.top, entry.id == project.spaces.first?.id ? 0 : theme.metrics.spacing * 0.75)
                    ForEach(entry.worktrees) { worktree in
                        SpaceRow(entry: worktree, isWorktree: true, isLast: worktree.id == entry.worktrees.last?.id, landing: landing(row: worktree, under: entry))
                    }
                }
            }
        }
        .overlay(alignment: drop?.after == true ? .bottom : .top) { if drop != nil, draggingProject { LandingLine() } }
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
                Text("Terminals that were started outside Shellac. Click one to open it.")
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

/// The strip at the bottom of the sidebar: one small Machines button with a menu for each
/// machine and the Agent Usage page, a notice when a machine's Herdr Core is old, and the
/// gear that opens Settings.
/// It stays one line high however many machines there are.
struct MachineStrip: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
            if !model.outdatedMachines.isEmpty { updateNotice }
            HStack(spacing: 4) {
                machinesMenu
                Spacer(minLength: 0)
                IconButton(symbol: "gearshape", help: "Settings  \(Shortcuts.settings.label)", size: 24) { show("general") }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    /// True when every machine is connected.
    private var allConnected: Bool {
        model.machines.allSatisfy { model.session($0.id)?.phase == .connected }
    }

    /// The Machines button. Its menu has one entry per machine, and each entry opens the
    /// things that can be done with that machine.
    private var machinesMenu: some View {
        Menu {
            ForEach(model.machines) { machine in
                Menu {
                    actions(for: machine)
                } label: {
                    Label(machine.name, systemImage: symbol(for: machine))
                }
            }
            Divider()
            Button("Agent Usage…") { model.showUsage() }
            Button("Add Machine…") { model.sheet = .addMachine }
            Button("Machine Settings…") { show("machines") }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(SwiftUI.Color(allConnected ? theme.status.done : theme.status.blocked))
                    .frame(width: 7, height: 7)
                Text("Machines")
                    .font(.system(size: theme.metrics.uiFontSize - 1))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                Image(systemName: "chevron.up")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(allConnected ? "All machines are connected" : "A machine is not connected")
        .accessibilityLabel("Machines")
    }

    /// The picture beside a machine's name: how its connection is.
    private func symbol(for machine: MachineConfig) -> String {
        if model.cores.working[machine.id] != nil { return "arrow.down.circle" }
        switch model.session(machine.id)?.phase ?? .idle {
        case .connected: return model.cores.isOutdated(model.session(machine.id)) ? "arrow.up.circle" : "checkmark.circle"
        case .connecting: return "circle.dotted"
        default: return "exclamationmark.circle"
        }
    }

    /// What can be done with one machine.
    @ViewBuilder private func actions(for machine: MachineConfig) -> some View {
        let session = model.session(machine.id)
        let phase = session?.phase ?? .idle
        let connected = phase == .connected
        // The first line says how the machine is. It is not a button.
        Text(model.cores.working[machine.id] ?? status(machine, session: session))
        Divider()
        Button("New Space…") {
            model.newSpaceMachine = machine.id
            model.sheet = .newSpace(project: nil)
        }
        .disabled(!connected)
        Divider()
        if case .waiting(.coreMissing, _) = phase {
            Button("Install Herdr Core") { install(machine, updating: false) }
        }
        if model.cores.isOutdated(session), let latest = model.cores.latest {
            Button("Update Herdr Core to \(latest)") { install(machine, updating: true) }
        }
        Button(connected ? "Reconnect" : "Try to Connect Now") { session?.forceReconnect() }
        Button("Rename…") {
            model.sheet = .textPrompt(TextPrompt(title: "Rename Machine", placeholder: "Name", initial: machine.name) { model.renameMachine(machine.id, to: $0) })
        }
        if !machine.isLocal {
            Divider()
            Button("Remove", role: .destructive) { model.removeMachine(machine.id) }
        }
    }

    /// One line that says how a machine is: its Herdr Core when connected, else the problem.
    private func status(_ machine: MachineConfig, session: MachineSession?) -> String {
        let phase = session?.phase ?? .idle
        if phase == .connected, let version = session?.hello?.version {
            return "Connected · Herdr Core \(version)"
        }
        return ConnectionText(phase: phase, machine: machine).title
    }

    /// Installs or updates Herdr Core on a machine.
    private func install(_ machine: MachineConfig, updating: Bool) {
        Task { await model.cores.install(machine, session: model.session(machine.id), updating: updating) }
    }

    /// One line that says a newer Herdr Core is ready. A click opens the Machines settings.
    private var updateNotice: some View {
        Button { show("machines") } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.circle.fill")
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                Text("Herdr Core update ready")
                    .font(.system(size: theme.metrics.uiFontSize - 1))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .help("For \(model.outdatedMachines.map(\.name).joined(separator: ", ")). Open the Machines settings to update.")
    }

    /// Opens the settings page on one of its tabs.
    private func show(_ tab: String) {
        model.showSettings(tab)
    }
}

/// The line at the top of the sidebar: a box that narrows the list to the projects and spaces
/// whose names match, a button that updates every main branch, and a plus button that makes
/// a new project.
struct SidebarSearchBar: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Binding var text: String
    /// Runs when Return is pressed in the box.
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                TextField("Search", text: $text)
                    .textFieldStyle(.plain)
                    .onSubmit(onSubmit)
                    .onKeyPress(.escape) {
                        // The first press empties the box. The next one gives the keys back to the terminal.
                        if text.isEmpty { model.focusCurrentPane() } else { text = "" }
                        return .handled
                    }
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    }
                    .buttonStyle(.plain)
                    .help("Clear")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Search projects and spaces")
            if model.updatingMain {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
                    .help("Updating main branches…")
            } else {
                IconButton(symbol: "arrow.triangle.2.circlepath", help: "Update All Main Branches  \(Shortcuts.updateMain.label)", size: 28) {
                    model.updateAllMainBranches()
                }
            }
            IconButton(symbol: "plus", help: "New Project", size: 28) {
                model.sheet = .textPrompt(TextPrompt(title: "New Project", placeholder: "Project name", confirm: "Create") { model.createProject($0) })
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }
}

/// The line under the search box while every main branch is updated, and afterwards how it
/// went. A note with a problem stays until it is closed; the rows with the problem carry a
/// warning whose tooltip says why.
struct MainUpdateBanner: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        if model.updatingMain || model.mainUpdateNote != nil {
            HStack(alignment: .top, spacing: 8) {
                if model.updatingMain {
                    ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                    Text("Updating main branches…")
                } else if let note = model.mainUpdateNote {
                    Image(systemName: note.problem ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(SwiftUI.Color(note.problem ? theme.status.error : theme.status.done))
                        .frame(width: 14, height: 14)
                    Text(note.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !model.updatingMain {
                    Button { model.closeMainUpdateNote() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Close")
                }
            }
            .font(.system(size: theme.metrics.uiFontSize - 1.5))
            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 1))
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The left side of the window: projects, spaces, worktrees, unsorted terminals and machines.
struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var search = ""

    var body: some View {
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let shown = ProjectTree.filter(model.projects, query: search)
        VStack(spacing: 0) {
            SidebarSearchBar(text: $search) {
                // Return opens the top space in the list and puts the sidebar back as it was.
                guard let first = shown.first?.spaces.first else { return }
                model.select(first.ref)
                search = ""
            }
            MainUpdateBanner()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { project in
                        ProjectSection(project: project, searching: searching)
                    }
                    if searching, shown.isEmpty {
                        Text("No projects or spaces match.")
                            .font(.system(size: theme.metrics.uiFontSize - 1))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                            .padding(.leading, 8)
                            .frame(height: 26)
                    }
                    // Terminals outside a space are neither projects nor spaces, so a search hides them.
                    if !searching { UnsortedSection() }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .coordinateSpace(name: Self.sidebarList)
                .onPreferenceChange(SidebarFramesKey.self) { model.sidebarFrames = $0 }
            }
            MachineStrip()
        }
        .background(SwiftUI.Color(theme.interface.sidebar))
        // Branches change in terminals, where the app does not see it, so they are read again
        // on a short beat while the sidebar shows.
        .task {
            while !Task.isCancelled {
                await model.refreshGit()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        // A command that just ended, such as a pull, is read at once and not on the next beat.
        .task(id: model.foregroundSignature) {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { await model.refreshGit() }
        }
        .contextMenu {
            Button("New Space…") { model.sheet = .newSpace(project: nil) }
            Button("New Project…") {
                model.sheet = .textPrompt(TextPrompt(title: "New Project", placeholder: "Project name", confirm: "Create") { model.createProject($0) })
            }
            Button("Add Machine…") { model.sheet = .addMachine }
        }
    }
}
