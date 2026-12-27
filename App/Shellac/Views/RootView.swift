//
// RootView.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// What the window shows before there is any space to show.
struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let local = model.machines.first { $0.isLocal }
        let localPhase = local.flatMap { model.session($0.id)?.phase }
        let anyConnected = model.sessions.values.contains { $0.phase == .connected }
        VStack(spacing: 18) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 46, weight: .ultraLight))
                .foregroundStyle(SwiftUI.Color(theme.interface.accent))
            Text("Welcome to Shellac")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            Text("Create a space for a piece of work. A space keeps its tabs and terminals running on the machine, even when this app is closed.")
                .font(.system(size: 14))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            HStack(spacing: 10) {
                Button("New Space…") { model.sheet = .newSpace(project: nil) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!anyConnected)
                Button("Add Machine…") { model.sheet = .addMachine }
            }
            .controlSize(.large)
            if case .waiting(.coreMissing, _)? = localPhase {
                VStack(spacing: 6) {
                    Text("Herdr Core is not installed on this Mac.")
                        .font(.system(size: 13, weight: .medium))
                    Text("curl -fsSL https://releases.herdr.dev/core/install.sh | sh")
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: 6))
                    if let local, let working = model.cores.working[local.id] {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(working) }
                    } else if let local {
                        Button("Install Herdr Core") { Task { await model.cores.install(local, session: model.session(local.id), updating: false) } }
                            .controlSize(.large)
                    }
                    if let local, let failure = model.cores.failures[local.id] {
                        Text(failure).font(.system(size: 12)).foregroundStyle(SwiftUI.Color(theme.status.error))
                    }
                    Text("The button runs the line above. You can also add a remote machine.")
                        .font(.system(size: 12))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                }
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .padding(.top, 8)
            } else if !anyConnected {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting…").foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SwiftUI.Color(theme.interface.content))
    }
}

/// The main window: sidebar on the left, the selected space on the right, and the overlays
/// that sit above both.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var crashes = CrashReporter.shared
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        let theme = model.theme
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 240, max: 380)
        } detail: {
            Group {
                if model.usageShown {
                    AgentUsageView(usage: model.usage)
                } else if model.settingsShown {
                    SettingsView()
                } else if let ref = model.selection {
                    SpaceDetailView(ref: ref, files: model.files, git: model.gitPanel)
                } else {
                    WelcomeView()
                }
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar { toolbar }
        }
        .overlay {
            if model.paletteVisible { CommandPalette().transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.12), value: model.paletteVisible)
        .environment(\.theme, theme)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .tint(SwiftUI.Color(theme.interface.accent))
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .newSpace(let project): NewSpaceSheet(project: project)
                case .addMachine: AddMachineSheet()
                case .machineSetup(let id): MachineSetupSheet(machineID: id)
                case .newWorktree(let parent): NewWorktreeSheet(parent: parent)
                case .textPrompt(let prompt): TextPromptSheet(prompt: prompt)
                case .picture(let picture): PictureSheet(picture: picture)
                case .shortcuts: ShortcutsSheet()
                }
            }
            .environmentObject(model)
            .environment(\.theme, theme)
        }
        .alert(model.confirm?.title ?? "", isPresented: Binding(get: { model.confirm != nil }, set: { if !$0 { model.confirm = nil } }), presenting: model.confirm) { prompt in
            Button(prompt.confirm, role: prompt.destructive ? .destructive : nil) { prompt.action() }
            Button("Cancel", role: .cancel) {}
        } message: { prompt in
            Text(prompt.message)
        }
        .alert("Shellac quit unexpectedly last time", isPresented: Binding(get: { crashes.pending != nil }, set: { if !$0 { crashes.dismiss() } })) {
            Button("Send Report…") { crashes.send() }
            Button("Show Report") { crashes.reveal() }
            Button("Don’t Send", role: .cancel) { crashes.dismiss() }
        } message: {
            Text("You can send the crash report to help fix the problem. It holds technical details about the app and this Mac. Nothing is sent unless you choose to send it.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .modifier(SkillQuestion(skills: model.skills, name: { model.machine($0)?.name }, free: model.sheet == nil))
        .frame(minWidth: 760, minHeight: 440)
    }

    /// The window title: the settings page or the selected space.
    private var title: String {
        if model.usageShown { return "Agent Usage" }
        if model.settingsShown { return "Settings" }
        return model.selection.flatMap { model.space($0)?.name } ?? "Shellac"
    }

    /// The window subtitle: where the space is.
    private var subtitle: String {
        guard !model.settingsShown, !model.usageShown, let ref = model.selection, let space = model.space(ref) else { return "" }
        let machine = model.machine(ref.machineID)?.name ?? ""
        let folder = space.worktree.map { "⎇ \($0.branch)" } ?? space.cwd
        return model.machines.count > 1 ? "\(machine) · \(folder)" : folder
    }

    /// The buttons in the window's title bar.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.settings.showAgentsInbox { agentsButton }
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.toggleFilePanel()
            } label: {
                Label("Files", systemImage: "sidebar.right")
            }
            .help("\(model.state.filePanelVisible ? "Hide Files" : "Show Files")  \(Shortcuts.files.label)")
            .disabled(model.selection == nil || model.settingsShown || model.usageShown)
        }
    }

    /// The Agents button: how many agents wait for the person, and the list of every agent.
    @ToolbarContentBuilder private var agentsButton: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.inboxVisible.toggle()
            } label: {
                let count = model.needsYouCount
                Label("Agents", systemImage: count > 0 ? "tray.full.fill" : "tray")
                    .foregroundStyle(count > 0 ? SwiftUI.Color(model.theme.status.blocked) : SwiftUI.Color(model.theme.interface.textSecondary))
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(SwiftUI.Color(model.theme.status.blocked), in: Capsule())
                                .offset(x: 8, y: -6)
                        }
                    }
            }
            .help("Agents  \(Shortcuts.agents.label)")
            .popover(isPresented: $model.inboxVisible, arrowEdge: .bottom) {
                InboxView().environmentObject(model).environment(\.theme, model.theme)
            }
        }
    }
}
