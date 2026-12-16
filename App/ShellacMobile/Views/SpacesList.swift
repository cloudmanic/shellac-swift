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
            ToolbarItem(placement: .topBarLeading) {
                Button { model.sheet = .settings } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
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

    /// The projects, with the machines that cannot be reached listed first.
    private var list: some View {
        List(selection: Binding(get: { model.selection }, set: { model.selection = $0 })) {
            let troubled = model.troubledMachines
            if !troubled.isEmpty {
                Section {
                    ForEach(troubled) { machine in
                        Button { model.sheet = .machine(machine.id) } label: { TroubleRow(machine: machine) }
                            .listRowBackground(SwiftUI.Color(theme.status.blocked).opacity(0.12))
                    }
                }
            }
            ForEach(model.projects) { project in
                Section {
                    ForEach(project.spaces) { entry in
                        row(entry, nested: false)
                        ForEach(entry.worktrees) { row($0, nested: true) }
                    }
                } header: {
                    HStack {
                        Text(project.name)
                        Spacer()
                        Button { model.sheet = .newSpace(project: project.name == ProjectTree.unnamedProject ? nil : project.name) } label: {
                            Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                        }
                        .accessibilityLabel("New space in \(project.name)")
                    }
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
        // The row of the space that shows is already marked, so the keyboard's ring is not drawn too.
        .focusEffectDisabled()
        .refreshable { await model.refreshGit() }
    }

    /// One space, with what a long press and a swipe can do to it.
    private func row(_ entry: SpaceEntry, nested: Bool) -> some View {
        // Beside the space on a wide screen, the row of the space that shows is marked.
        let shows = width == .regular && model.selection == entry.ref
        return SpaceRow(entry: entry, nested: nested)
            .tag(entry.ref)
            .listRowBackground(SwiftUI.Color(theme.interface.elevated).overlay(SwiftUI.Color(theme.interface.selection).opacity(shows ? 1 : 0)))
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", role: .destructive) { model.confirmDeleteSpace(entry.ref) }
                Button("Rename", systemImage: "pencil") { rename(entry) }.tint(SwiftUI.Color(theme.interface.accent))
            }
            .contextMenu {
                Button("Rename", systemImage: "pencil") { rename(entry) }
                Button("Delete", systemImage: "trash", role: .destructive) { model.confirmDeleteSpace(entry.ref) }
            }
    }

    /// Asks for a space's new name.
    private func rename(_ entry: SpaceEntry) {
        model.prompt = MobilePrompt(title: "Rename Space", value: entry.space.name) { model.renameSpace(entry.ref, to: $0) }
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
        HStack(spacing: 12) {
            if nested {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
            StatusDot(state: state, unseen: model.hasUnseen(entry.ref), size: 9)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.space.name)
                    .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(1)
                detail
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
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

/// A machine that cannot be reached, and why.
private struct TroubleRow: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let machine: MachineConfig

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(SwiftUI.Color(theme.status.blocked))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(machine.name)
                    .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                Text(model.statusText(machine))
                    .font(.system(size: theme.metrics.uiFontSize - 3))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
        }
        .padding(.vertical, 3)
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
