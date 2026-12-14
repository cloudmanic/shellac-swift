//
// ShellacApp.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import ShellacKit
import SwiftUI

/// Handles the app-level events SwiftUI has no hook for.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Connects to every machine once the app is running.
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            AppModel.shared.start()
            CrashReporter.shared.start(model: AppModel.shared)
            #if DEBUG
            DebugBridge.shared.start()
            #endif
        }
    }

    /// Updates the Dock badge and seen state when the person comes back to the app.
    func applicationDidBecomeActive(_ notification: Notification) {
        Task { @MainActor in
            AppModel.shared.focusCurrentTerminal()
            AppModel.shared.notifier.updateBadge(model: AppModel.shared)
        }
    }

    /// Saves window state and any layout change still in flight before quitting. Terminals
    /// are not closed: they keep running in Core.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await AppModel.shared.flush()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Closing the window leaves the app running so notifications still arrive.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct ShellacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("Shellac", id: "main") {
            RootView()
                .environmentObject(model)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 800)
        .commands { AppCommands(model: model) }
    }
}

/// The menu bar. Every action has a menu item and a shortcut, so the whole app can be
/// driven from the keyboard.
struct AppCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
        // Settings is a page in the main window and not a window of its own.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { model.showSettings() }.keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { if let ref = model.selection { model.addTab(to: ref) } }
                .keyboardShortcut("t")
                .disabled(model.selection == nil)
            Button("New Space…") { model.sheet = .newSpace(project: nil) }
                .keyboardShortcut("n")
            Button("New Worktree…") { if let ref = model.selection { model.sheet = .newWorktree(parent: ref) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.selection == nil)
            Button("New Project…") {
                model.sheet = .textPrompt(TextPrompt(title: "New Project", placeholder: "Project name", confirm: "Create") { model.createProject($0) })
            }
            Divider()
            Button("Add Machine…") { model.sheet = .addMachine }
            Divider()
            Button("Close Terminal") { model.closeFocusedPane() }
                .keyboardShortcut("w")
                .disabled(model.selection == nil)
            Button("Close Tab") {
                if let ref = model.selection, let tab = model.selectedTab(in: ref) { model.confirmCloseTab(tab.id, in: ref) }
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
            .disabled(model.selection == nil)
        }
        CommandMenu("Terminal") {
            Button("Split Right") { model.splitFocusedPane(axis: .horizontal) }
                .keyboardShortcut("d")
            Button("Split Down") { model.splitFocusedPane(axis: .vertical) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Split Left") { model.splitFocusedPane(axis: .horizontal, before: true) }
            Button("Split Up") { model.splitFocusedPane(axis: .vertical, before: true) }
            Button(model.focusedPaneIsZoomed ? "Show All Panes" : "Zoom Pane") { model.toggleZoomFocused() }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
            Divider()
            Button(model.focusedPaneIsChat ? "Show Terminal" : "Show Chat") { model.toggleChat() }
                .keyboardShortcut("/")
                .disabled(model.selection == nil)
            Button(model.settings.chatFullWidth ? "Chat in a Centered Column" : "Chat at Full Width") { model.settings.chatFullWidth.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Divider()
            Button("Next Terminal") { model.focusAdjacentPane(forward: true) }
                .keyboardShortcut("]")
            Button("Previous Terminal") { model.focusAdjacentPane(forward: false) }
                .keyboardShortcut("[")
            Divider()
            Button("Next Tab") { model.selectAdjacentTab(forward: true) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { model.selectAdjacentTab(forward: false) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            ForEach(0..<9, id: \.self) { index in
                Button("Tab \(index + 1)") { model.selectTab(index: index) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
        }
        CommandGroup(after: .toolbar) {
            Button("Command Palette") { model.paletteVisible.toggle() }
                .keyboardShortcut("k")
            Button(model.state.filePanelVisible ? "Hide Files" : "Show Files") { model.toggleFilePanel() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.selection == nil)
            Button("Find File…") { model.findFile() }
                .keyboardShortcut("p")
                .disabled(model.selection == nil)
            Button("Show Changes") { model.showPanel(.changes) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model.selection.flatMap { model.gitStatus($0) } == nil)
            Button("Show History") { model.showPanel(.history) }
                .keyboardShortcut("y", modifiers: [.command, .shift])
                .disabled(model.selection.flatMap { model.gitStatus($0) } == nil)
            Button("Pull, Rebase and Push") { model.syncSelectedSpace() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.selection.flatMap { model.gitStatus($0) } == nil)
            Button("Agents") { model.inboxVisible.toggle() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Bigger Text") { model.settings.terminalFontSize = min(model.settings.terminalFontSize + 1, 28) }
                .keyboardShortcut("+")
            Button("Smaller Text") { model.settings.terminalFontSize = max(model.settings.terminalFontSize - 1, 9) }
                .keyboardShortcut("-")
            Button("Reconnect All Machines") { model.sessions.values.forEach { $0.forceReconnect() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
        }
    }
}
