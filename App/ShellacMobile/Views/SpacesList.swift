//
// SpacesList.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The list of projects and their spaces, from every machine. It is the first screen on an
/// iPhone and the side column on an iPad.
struct SpacesList: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.spaceChrome) private var chrome
    @Environment(\.listBesideSpace) private var listBesideSpace
    /// The text in the search box. The list shows only what matches it.
    @State private var search = ""
    @FocusState private var searchHasKeyboard: Bool

    var body: some View {
        Group {
            if model.machines.isEmpty {
                Welcome()
            } else {
                list
            }
        }
        // Beside a space, the space's side shows the card, so it is not shown twice.
        .connectionBar(enabled: !listBesideSpace)
        .background(SwiftUI.Color(theme.interface.sidebar))
        .navigationTitle(titleInList ? "" : "Spaces")
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button { model.sheet = .settings } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
                if !model.machines.isEmpty {
                    Button { model.sheet = .usage } label: { Image(systemName: "gauge.with.dots.needle.33percent") }
                        .accessibilityLabel("Agent Usage")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !model.machines.isEmpty {
                    if model.settings.showAgentsInbox { AgentsButton() }
                    Button { model.sheet = .newSpace(project: nil) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New Space")
                }
            }
            if chrome == .strip, listBesideSpace {
                if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
                ToolbarItem(placement: .topBarTrailing) { SidebarSwitch() }
            }
        }
        // With a side strip the space screen has no bar of its own, and the system's button
        // for the list would bring a tall one back. The app's own buttons stand in for it.
        .toolbar(removing: chrome == .strip ? .sidebarToggle : nil)
        .task(id: model.machines.count) {
            // The branch line of each space is read again now and then, as a checkout changes.
            while !Task.isCancelled {
                await model.refreshGit()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    /// True on a phone whose list sits beside a space, such as an open iPhone Duo. Its toolbar
    /// buttons are wide capsules that squeeze an inline title to "Sp…", and the system keeps a
    /// side column's title inline, so the list shows the title itself.
    private var titleInList: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && listBesideSpace && !model.machines.isEmpty
    }

    /// True while the search box has text. Every project then shows open, so no match hides.
    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The projects. A machine that cannot be reached and has no space in the list is listed
    /// first, since no greyed space tells of it.
    private var list: some View {
        let all = model.projects
        let shown = ProjectTree.filter(all, query: search)
        return List(selection: Binding(get: { model.selection }, set: { model.selection = $0 })) {
            Section {
                searchBox(shown)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(SwiftUI.Color.clear)
            }
            let listed = Set(all.flatMap { $0.spaces.flatMap { [$0.ref.machineID] + $0.worktrees.map(\.ref.machineID) } })
            let troubled = model.troubledMachines.filter { !listed.contains($0.id) }
            if !troubled.isEmpty {
                Section {
                    ForEach(troubled) { machine in
                        TroubleRow(machine: machine)
                            .listRowBackground(SwiftUI.Color(theme.interface.elevated))
                    }
                }
            }
            ForEach(shown) { project in
                let collapsed = !searching && model.state.collapsedProjects.contains(project.name)
                Section {
                    if !collapsed {
                        ForEach(project.spaces) { entry in
                            row(entry, nested: false)
                            ForEach(entry.worktrees) { row($0, nested: true) }
                        }
                    }
                } header: {
                    ProjectHeader(project: project, collapsed: collapsed, searching: searching)
                }
            }
            if searching, shown.isEmpty {
                Section {
                    Text("No projects or spaces match.")
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        .listRowBackground(SwiftUI.Color.clear)
                }
            }
            if model.projects.isEmpty {
                Section {
                    Text(model.machines.contains { model.session($0.id)?.phase == .connected }
                        ? "No spaces yet. Tap + to make the first one."
                        : "Connecting to your machines…")
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        .listRowBackground(SwiftUI.Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) {
            if titleInList {
                // Sized and placed like an iPhone's large title.
                Text("Spaces")
                    .font(.largeTitle.bold())
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 2)
                    .background(SwiftUI.Color(theme.interface.sidebar))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ChatTesting.spacesSearch)) { search = $0.object as? String ?? "" }
        // The row of the space that shows is already marked, so the keyboard's ring is not drawn too.
        .focusEffectDisabled()
        .refreshable { await model.refreshGit() }
    }

    /// The box that finds a project or a space by name, at the top of the list. Search on the
    /// keyboard opens the first space that matches.
    private func searchBox(_ shown: [ProjectEntry]) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            TextField("Find a project or space", text: $search)
                .focused($searchHasKeyboard)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit {
                    guard searching, let first = shown.first?.spaces.first else { return }
                    model.selection = first.ref
                    search = ""
                }
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .font(.system(size: theme.metrics.uiFontSize))
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture { searchHasKeyboard = true }
    }

    /// One space, with what a long press and a swipe can do to it.
    private func row(_ entry: SpaceEntry, nested: Bool) -> some View {
        // Beside the space on a wide screen, the row of the space that shows is marked.
        let shows = width == .regular && model.selection == entry.ref
        // A space on a machine that cannot be reached has nothing to show and cannot be
        // changed, so it does not open and has no actions.
        let down = model.unreachable.contains(entry.ref.machineID)
        return SpaceRow(entry: entry, nested: nested)
            .tag(entry.ref)
            .selectionDisabled(down)
            .listRowBackground(SwiftUI.Color(theme.interface.elevated).overlay(SwiftUI.Color(theme.interface.selection).opacity(shows ? 1 : 0)))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !down {
                    Button("Delete", systemImage: "trash", role: .destructive) { model.confirmDeleteSpace(entry.ref) }
                    Button("Rename", systemImage: "pencil") { rename(entry) }.tint(SwiftUI.Color(theme.interface.accent))
                }
            }
            .contextMenu {
                if !down {
                    Button("Rename", systemImage: "pencil") { rename(entry) }
                    Button("Delete", systemImage: "trash", role: .destructive) { model.confirmDeleteSpace(entry.ref) }
                }
            }
    }

    /// Asks for a space's new name.
    private func rename(_ entry: SpaceEntry) {
        model.prompt = MobilePrompt(title: "Rename Space", value: entry.space.name) { model.renameSpace(entry.ref, to: $0) }
    }
}

/// The heading of a project in the list. A tap shows or hides the project's spaces, and a
/// hidden project shows how many spaces it holds.
private struct ProjectHeader: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let project: ProjectEntry
    let collapsed: Bool
    /// True while the search box has text. The project then stays open.
    let searching: Bool

    var body: some View {
        let count = project.spaces.reduce(0) { $0 + 1 + $1.worktrees.count }
        HStack(spacing: 6) {
            Button {
                guard !searching else { return }
                withAnimation(.easeOut(duration: 0.2)) { model.toggleCollapsed(project.name) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .frame(width: 12)
                    Text(project.name)
                    if collapsed, count > 0 {
                        Text("\(count)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 6)
                            .frame(minHeight: 18)
                            .background(SwiftUI.Color(theme.interface.elevated), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(project.name)
            .accessibilityValue(collapsed ? "Hidden, \(count) spaces" : "Shown")
            .accessibilityHint(searching ? "" : collapsed ? "Shows the spaces" : "Hides the spaces")
            Button { model.sheet = .newSpace(project: project.name == ProjectTree.unnamedProject ? nil : project.name) } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
            }
            .accessibilityLabel("New space in \(project.name)")
        }
    }
}

/// One space in the list: the state of its agents, its name, and where it lives.
private struct SpaceRow: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let entry: SpaceEntry
    let nested: Bool

    var body: some View {
        let state = model.aggregateState(machineID: entry.ref.machineID, paneIDs: entry.space.paneIDs)
        let down = model.unreachable.contains(entry.ref.machineID)
        HStack(spacing: 12) {
            if nested {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
            StatusDot(state: state, unseen: model.hasUnseen(entry.ref), size: 9)
                .frame(width: 16)
                .opacity(down ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    Text(entry.space.name)
                        .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        .lineLimit(1)
                    detail
                }
                .opacity(down ? 0.4 : 1)
                if down { UnreachableLine(machineID: entry.ref.machineID) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if down { UnreachableLine.action(model, machineID: entry.ref.machineID) }
        }
    }

    /// The line under the name: the machine, then the branch and how far it is from the server.
    private var detail: some View {
        HStack(spacing: 6) {
            Text(entry.machineName)
            if let git = model.gitStatus(entry.ref) {
                Text("·")
                Image(systemName: "arrow.triangle.branch").font(.system(size: theme.metrics.uiFontSize - 5))
                Text(git.branch).lineLimit(1).truncationMode(.middle)
                if git.ahead > 0 { Text("↑\(git.ahead)") }
                if git.behind > 0 { Text("↓\(git.behind)") }
            }
        }
        .font(.system(size: theme.metrics.uiFontSize - 3))
        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
    }
}

/// A machine that cannot be reached and has no space this device knows of, greyed out like
/// a space. A tap shows the machine's details and why it cannot be reached.
private struct TroubleRow: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let machine: MachineConfig

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(machine.name)
                    .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(1)
                    .opacity(0.4)
                UnreachableLine(machineID: machine.id)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { model.sheet = .machine(machine.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the machine's details")
        .accessibilityActions { UnreachableLine.action(model, machineID: machine.id) }
    }
}

/// The line under a space or machine that cannot be reached: a few words on why, and a button
/// that tries again now. While an attempt runs, a spinner takes the button's place. A machine
/// that needs the person's sign-in gets a button to its details instead.
private struct UnreachableLine: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let machineID: String

    var body: some View {
        let trying = model.session(machineID)?.phase == .connecting
        HStack(spacing: 8) {
            Text(model.unreachableWords(machineID))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .lineLimit(1)
            if trying {
                ProgressView().controlSize(.mini)
            } else {
                Self.action(model, machineID: machineID)
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
            }
        }
        .font(.system(size: theme.metrics.uiFontSize - 3))
        .frame(height: CGFloat(theme.metrics.uiFontSize) + 2)
    }

    /// The button the line offers: Sign In for a machine that needs the person, else Retry.
    static func action(_ model: MobileModel, machineID: String) -> Button<Text> {
        if model.needsSignIn(machineID) {
            return Button("Sign In") { model.sheet = .machine(machineID) }
        }
        return Button("Retry") { model.retry(machineID) }
    }
}

/// The button that opens the Agents list. It carries the count of agents that wait for the
/// person. It shows only while the Agents list is turned on in settings.
struct AgentsButton: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme

    var body: some View {
        let count = model.needsYouCount
        if #available(iOS 26.0, *) {
            // The system's own badge. A label drawn with its own badge is too much for the
            // iPhone Duo's side strip, so the system moves the button up into a bar that hides
            // the tab row.
            Button { model.sheet = .agents } label: { Image(systemName: count > 0 ? "tray.full" : "tray") }
                .badge(count)
                .accessibilityLabel(count > 0 ? "Agents, \(count) need you" : "Agents")
        } else {
            Button { model.sheet = .agents } label: {
                Image(systemName: count > 0 ? "tray.full" : "tray")
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 17, minHeight: 17)
                                .background(SwiftUI.Color(theme.status.blocked), in: Capsule())
                                .offset(x: 10, y: -8)
                        }
                    }
            }
            .accessibilityLabel(count > 0 ? "Agents, \(count) need you" : "Agents")
        }
    }
}

/// The first screen of a device that knows no machine yet.
private struct Welcome: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "desktopcomputer.and.arrow.down")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(SwiftUI.Color(theme.interface.accent))
            Text("Your agents, in your pocket")
                .font(.system(size: theme.metrics.uiFontSize + 6, weight: .semibold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .multilineTextAlignment(.center)
            Text("Add a machine that runs your agents. This device connects to it with SSH.")
                .font(.system(size: theme.metrics.uiFontSize))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
            Button { model.sheet = .addMachine } label: {
                Text("Add a Machine").font(.system(size: theme.metrics.uiFontSize, weight: .semibold)).frame(maxWidth: 260)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 8)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
