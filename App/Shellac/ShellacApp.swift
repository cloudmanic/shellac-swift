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
            Button("Settings…") { model.showSettings() }.keyboardShortcut(Shortcuts.settings)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { if let ref = model.selection { model.addTab(to: ref) } }
                .keyboardShortcut(Shortcuts.newTab)
                .disabled(model.selection == nil)
            Button("New Browser Tab") { if let ref = model.selection { model.addBrowserTab(to: ref) } }
                .keyboardShortcut(Shortcuts.newBrowserTab)
                .disabled(model.selection == nil)
            Button("New Space…") { model.sheet = .newSpace(project: nil) }
                .keyboardShortcut(Shortcuts.newSpace)
            Button("New Worktree…") { if let ref = model.selection { model.sheet = .newWorktree(parent: ref) } }
                .keyboardShortcut(Shortcuts.newWorktree)
                .disabled(model.selection == nil)
            Button("New Project…") {
                model.sheet = .textPrompt(TextPrompt(title: "New Project", placeholder: "Project name", confirm: "Create") { model.createProject($0) })
            }
            Divider()
            Button("Add Machine…") { model.sheet = .addMachine }
            Divider()
            Button("Close Terminal") { model.closeFocusedPane() }
                .keyboardShortcut(Shortcuts.closeTerminal)
                .disabled(model.selection == nil)
            Button("Close Tab") {
                if let ref = model.selection, let tab = model.selectedTab(in: ref) { model.confirmCloseTab(tab.id, in: ref) }
            }
            .keyboardShortcut(Shortcuts.closeTab)
            .disabled(model.selection == nil)
        }
        CommandMenu("Terminal") {
            Button("Split Right") { model.splitFocusedPane(axis: .horizontal) }
                .keyboardShortcut(Shortcuts.splitRight)
            Button("Split Down") { model.splitFocusedPane(axis: .vertical) }
                .keyboardShortcut(Shortcuts.splitDown)
            Button("Split Left") { model.splitFocusedPane(axis: .horizontal, before: true) }
            Button("Split Up") { model.splitFocusedPane(axis: .vertical, before: true) }
            Button(model.focusedPaneIsZoomed ? "Show All Panes" : "Zoom Pane") { model.toggleZoomFocused() }
                .keyboardShortcut(Shortcuts.zoomPane)
            Divider()
            Button(model.focusedPaneIsChat ? "Show Terminal" : "Show Chat") { model.toggleChat() }
                .keyboardShortcut(Shortcuts.toggleChat)
                .disabled(model.selection == nil)
            Button(model.settings.chatFullWidth ? "Chat in a Centered Column" : "Chat at Full Width") { model.settings.chatFullWidth.toggle() }
                .keyboardShortcut(Shortcuts.chatWidth)
            Divider()
            Button("Next Terminal") { model.focusAdjacentPane(forward: true) }
                .keyboardShortcut(Shortcuts.nextTerminal)
            Button("Previous Terminal") { model.focusAdjacentPane(forward: false) }
                .keyboardShortcut(Shortcuts.previousTerminal)
            Divider()
            Button("Next Tab") { model.selectAdjacentTab(forward: true) }
                .keyboardShortcut(Shortcuts.nextTab)
            Button("Previous Tab") { model.selectAdjacentTab(forward: false) }
                .keyboardShortcut(Shortcuts.previousTab)
            Divider()
            ForEach(0..<9, id: \.self) { index in
                Button("Tab \(index + 1)") { model.selectTab(index: index) }
                    .keyboardShortcut(Shortcuts.tab(index + 1))
            }
        }
        CommandGroup(after: .toolbar) {
            Button("Command Palette") { model.paletteVisible.toggle() }
                .keyboardShortcut(Shortcuts.palette)
            Divider()
            // The browser keys act on the pane the person is in, so they do nothing in a terminal.
            Button("Reload Page") { model.reloadFocusedPage() }
                .keyboardShortcut(Shortcuts.reloadPage)
                .disabled(model.focusedBrowser == nil)
            Button(model.focusedBrowser?.page.isChromeless == true ? "Show Browser Toolbar" : "Hide Browser Toolbar") { model.toggleChromelessFocused() }
                .keyboardShortcut(Shortcuts.browserToolbar)
                .disabled(model.focusedBrowser == nil)
            Button("Open Location…") { model.openLocationFocused() }
                .keyboardShortcut(Shortcuts.openLocation)
                .disabled(model.focusedBrowser.map { $0.page.isChromeless } ?? true)
            Divider()
            Button(model.state.filePanelVisible ? "Hide Files" : "Show Files") { model.toggleFilePanel() }
                .keyboardShortcut(Shortcuts.files)
                .disabled(model.selection == nil)
            Button("Find File…") { model.findFile() }
                .keyboardShortcut(Shortcuts.findFile)
                .disabled(model.selection == nil)
            Button("Show Changes") { model.showPanel(.changes) }
                .keyboardShortcut(Shortcuts.changes)
                .disabled(model.selection.flatMap { model.gitStatus($0) } == nil)
            Button("Show History") { model.showPanel(.history) }
                .keyboardShortcut(Shortcuts.history)
                .disabled(model.selection.flatMap { model.gitStatus($0) } == nil)
            Button("Pull, Rebase and Push") { model.syncSelectedSpace() }
                .keyboardShortcut(Shortcuts.sync)
                .disabled(model.selection.flatMap { model.gitStatus($0) } == nil)
            Button("Update All Main Branches") { model.updateAllMainBranches() }
                .keyboardShortcut(Shortcuts.updateMain)
                .disabled(model.updatingMain)
            if model.settings.showAgentsInbox {
                Button("Agents") { model.inboxVisible.toggle() }
                    .keyboardShortcut(Shortcuts.agents)
            }
            Button("Bigger Text") { model.settings.terminalFontSize = min(model.settings.terminalFontSize + 1, 28) }
                .keyboardShortcut(Shortcuts.biggerText)
            Button("Smaller Text") { model.settings.terminalFontSize = max(model.settings.terminalFontSize - 1, 9) }
                .keyboardShortcut(Shortcuts.smallerText)
            Button("Reconnect All Machines") { model.sessions.values.forEach { $0.forceReconnect() } }
                .keyboardShortcut(Shortcuts.reconnect)
            Divider()
        }
        // The app has no help book, so the Help menu holds the list of keys and the website instead.
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.sheet = .shortcuts }
                .keyboardShortcut(Shortcuts.shortcuts)
            Button("Shellac Website") { NSWorkspace.shared.open(AppLinks.website) }
        }
    }
}
