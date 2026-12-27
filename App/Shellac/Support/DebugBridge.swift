//
// DebugBridge.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

#if DEBUG
import AppKit
import SwiftUI
import UserNotifications
import ShellacKit

/// Lets a script drive a development build, for automated checks. It reads commands, one per
/// line, from `cache/debug-commands` under the app's home folder. It is compiled only into
/// debug builds and does nothing unless `SHELLAC_DEBUG_BRIDGE` is set.
@MainActor
final class DebugBridge {
    static let shared = DebugBridge()
    private var timer: Timer?
    private var offset: UInt64 = 0
    private var url: URL { AppModel.shared.config.paths.cache.appendingPathComponent("debug-commands") }

    /// Starts watching the command file.
    func start() {
        guard ProcessInfo.processInfo.environment["SHELLAC_DEBUG_BRIDGE"] != nil else { return }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    /// Reads and runs any lines added since the last look.
    private func poll() {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return }
        offset += UInt64(data.count)
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") { run(String(line)) }
    }

    /// Runs one command.
    private func run(_ line: String) {
        let model = AppModel.shared
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "space":
            // space <project>|<name>|<cwd>
            let f = arg.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            // An optional fourth field names the machine; the first machine is used otherwise.
            let machine = f.count > 3 ? model.machines.first { $0.name == f[3] } : model.machines.first
            if f.count >= 3, let machine { model.createSpace(machineID: machine.id, name: f[1], project: f[0], cwd: f[2]) }
        case "tab": if let ref = model.selection { model.addTab(to: ref) }
        case "browser-tab": if let ref = model.selection { model.addBrowserTab(to: ref) }
        case "web-open":
            // Opens an address in the focused browser pane, as if the person typed it.
            if let found = model.focusedBrowser { model.webController(machineID: found.machineID, paneID: found.paneID).open(arg) }
        case "web-click":
            // Follows the first link in the focused page whose address holds the text, the
            // way a click does.
            if let found = model.focusedBrowser {
                let browser = model.webController(machineID: found.machineID, paneID: found.paneID)
                browser.personActed()
                let text = arg.replacingOccurrences(of: "'", with: "")
                browser.webView.evaluateJavaScript("(function(){var a=[...document.querySelectorAll('a')].find(function(l){return l.href.indexOf('\(text)')>=0}); if(a){a.click(); return a.href} return 'none'})()") { _, _ in }
            }
        case "web-chromeless":
            if let found = model.focusedBrowser { model.setChromeless(arg == "on", machineID: found.machineID, paneID: found.paneID) }
        case "web-reload": model.reloadFocusedPage()
        case "web-dump":
            // Writes the focused browser pane's page as the layout has it and as it shows.
            if let found = model.focusedBrowser, let ref = model.selection, let tab = model.selectedTab(in: ref) {
                let browser = model.webController(machineID: found.machineID, paneID: found.paneID)
                let lines = [
                    "layout=\(found.page.url)", "chromeless=\(found.page.isChromeless)",
                    "shown=\(browser.webView.url?.absoluteString ?? "")", "title=\(browser.title)",
                    "tab=\(tab.name)", "tabs=\(model.space(ref)?.tabs.count ?? 0)",
                ]
                try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
            } else {
                try? "none".write(toFile: arg, atomically: true, encoding: .utf8)
            }
        case "split-right": model.splitFocusedPane(axis: .horizontal)
        case "split-down": model.splitFocusedPane(axis: .vertical)
        case "split-left": model.splitFocusedPane(axis: .horizontal, before: true)
        case "zoom": model.toggleZoomFocused()
        case "tab-drag":
            // Holds a tab in the middle of a drag: the tab's place, then how far it has come.
            // With no numbers the drag ends without a drop.
            let parts = arg.split(separator: " ").compactMap { Double($0) }
            if parts.count == 2, let ref = model.selection, let space = model.space(ref), space.tabs.indices.contains(Int(parts[0])) {
                model.tabDrag = TabDrag(tabID: space.tabs[Int(parts[0])].id, x: CGFloat(parts[1]), translation: CGFloat(parts[1]) - 60)
            } else {
                model.tabDrag = nil
            }
        case "tab-move":
            // Moves the tab at a place into a gap, the way a drop does.
            let parts = arg.split(separator: " ").compactMap { Int($0) }
            if parts.count == 2, let ref = model.selection, let space = model.space(ref), space.tabs.indices.contains(parts[0]) {
                model.moveTab(space.tabs[parts[0]].id, toSlot: parts[1], in: ref)
            }
        case "pane-menu":
            // Writes the titles of the focused pane's right-click menu to a file.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                let titles = model.paneActions(machineID: ref.machineID, paneID: pane).map { $0?.title ?? "---" }
                try? titles.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
            }
        case "pane-action":
            // Runs the item of the focused pane's right-click menu that has this title.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                model.paneActions(machineID: ref.machineID, paneID: pane).compactMap { $0 }.first { $0.title == arg }?.action()
            }
        case "close": model.closeFocusedPane()
        case "next-pane": model.focusAdjacentPane(forward: true)
        case "select-tab": model.selectTab(index: Int(arg) ?? 0)
        case "select-space":
            if let entry = model.projects.flatMap(\.spaces).flatMap({ [$0] + $0.worktrees }).first(where: { $0.space.name == arg }) { model.select(entry.ref) }
        case "worktree":
            if let ref = model.selection {
                Task { do { try await model.createWorktree(parent: ref, branch: arg, base: nil) } catch { model.report(error) } }
            }
        case "theme": model.settings.themeMode = arg
        case "palette": model.paletteVisible.toggle()
        case "inbox": model.inboxVisible.toggle()
        case "sheet-space":
            // `p` opens the sheet the way a project does, `m` the way a machine does.
            if arg == "m" { model.newSpaceMachine = model.machines.first?.id }
            model.sheet = .newSpace(project: arg == "p" ? "Demo" : nil)
        case "sheet-machine": model.sheet = .addMachine
        case "sheet-close": model.sheet = nil
        case "type":
            // Types into the focused terminal; `<CR>` in the text is a Return.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                model.controller(machineID: ref.machineID, paneID: pane).view.send(txt: arg.replacingOccurrences(of: "<CR>", with: "\r"))
            }
        case "keys":
            // Sends real key-down events through the window, so the test covers the same
            // path as the keyboard: whichever view holds the focus gets them.
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }) else { break }
            for ch in arg.replacingOccurrences(of: "<CR>", with: "\r") {
                let text = String(ch)
                if let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                    isARepeat: false, keyCode: ch == "\r" ? 36 : 0
                ) { window.sendEvent(event) }
            }
        case "rename-space": if let ref = model.selection { model.renameSpace(ref, to: arg) }
        case "rename-tab": if let ref = model.selection, let tab = model.selectedTab(in: ref) { model.renameTab(tab.id, in: ref, to: arg) }
        case "paste-image":
            // Runs the same path as pasting a picture, without touching the real clipboard.
            // The argument, when given, is a picture file to paste instead of a blank one.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                if let data = arg.isEmpty ? rep?.representation(using: .png, properties: [:]) : FileManager.default.contents(atPath: arg) {
                    model.controller(machineID: ref.machineID, paneID: pane).view.onPasteImage?(data)
                }
            }
        case "notifications":
            // Writes what macOS allows and which notifications are on screen.
            let center = UNUserNotificationCenter.current()
            center.getNotificationSettings { settings in
                center.getDeliveredNotifications { shown in
                    var out = "authorization=\(settings.authorizationStatus.rawValue) alert=\(settings.alertSetting.rawValue) center=\(settings.notificationCenterSetting.rawValue)\n"
                    for item in shown { out += "shown \(item.date) \(item.request.identifier) | \(item.request.content.title) | \(item.request.content.subtitle) | \(item.request.content.body)\n" }
                    try? out.write(toFile: arg, atomically: true, encoding: .utf8)
                }
            }
        case "click-picture":
            // Clicks the first picture a program drew in the focused pane.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                clickPicture(model.controller(machineID: ref.machineID, paneID: pane).view)
            }
        case "reconnect":
            // Drops every machine's line, so each pane attaches again.
            for machine in model.machines { model.session(machine.id)?.forceReconnect() }
        case "crash": fatalError("Crash asked for by a test.")
        case "snapshot": snapshot(to: arg)
        case "picture":
            // Shows a picture file large, the way a click on a pasted picture does.
            if let image = NSImage(contentsOfFile: arg) { model.preview(image, name: (arg as NSString).lastPathComponent) }
        case "sidebar-drag", "sidebar-hover":
            // "project:NAME" or "space:NAME"; a hover adds "|upper" or "|lower".
            let parts = arg.split(separator: "|").map(String.init)
            guard let first = parts.first else { break }
            var item: SidebarItem?
            if first.hasPrefix("project:") { item = .project(String(first.dropFirst(8))) }
            if first.hasPrefix("space:") {
                let name = String(first.dropFirst(6))
                let all = model.projects.flatMap(\.spaces).flatMap { [$0] + $0.worktrees }
                item = all.first { $0.space.name == name }.map { .space($0.ref) }
            }
            guard let item else { break }
            if parts.count == 1 { model.sidebarDrag = item; break }
            // Goes through the rows' reported frames, as a real drag does.
            guard let drag = model.sidebarDrag, let frame = model.sidebarFrames[item] else { break }
            model.dragSidebar(drag, to: parts.last == "lower" ? frame.maxY - 1 : frame.minY + 1)
        case "sidebar-drop": model.dropSidebarItem()
        case "sidebar-dump":
            // Writes the sidebar's order: each project, its spaces and their worktrees.
            let lines = model.projects.map { project in
                project.name + ": " + project.spaces.map { $0.space.name + ($0.worktrees.isEmpty ? "" : "[" + $0.worktrees.map(\.space.name).joined(separator: ",") + "]") }.joined(separator: ", ")
            }
            try? (lines + ["landing: \(String(describing: model.sidebarDrop))"]).joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "machine-remove": model.removeMachine(arg)
        case "machine-add":
            // `machine-add HOST|NAME|SESSION` adds a machine the way the Add Machine sheet does.
            let parts = arg.components(separatedBy: "|")
            model.addMachine(name: parts.count > 1 ? parts[1] : parts[0], sshHost: parts[0], session: parts.count > 2 ? parts[2] : nil)
        case "machine-sign-in":
            // `machine-sign-in NAME|PASSWORD` gives the password the setup asked for.
            let parts = arg.components(separatedBy: "|")
            if parts.count == 2, let machine = model.machines.first(where: { $0.name == parts[0] }) { model.signIn(to: machine.id, password: parts[1]) }
        case "sheet-setup":
            if let machine = model.machines.first(where: { $0.name == arg }) { model.sheet = .machineSetup(machine.id) }
        case "share-this-mac": model.shareThisMac()
        case "stop-sharing-this-mac": model.stopSharingThisMac()
        case "snapshot-setup":
            // `snapshot-setup NAME|FILE` draws a machine's setup sheet by itself. An empty
            // name draws the Add Machine form.
            let parts = arg.components(separatedBy: "|")
            guard parts.count == 2 else { break }
            let machine = model.machines.first { $0.name == parts[0] }
            let sheet = Group { if let machine { MachineSetupSheet(machineID: machine.id) } else { AddMachineSheet() } }
            let host = NSHostingView(rootView: sheet.environmentObject(model).environment(\.theme, model.theme).background(Color(nsColor: .windowBackgroundColor)))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
            }
        case "snapshot-links":
            // Draws the machine-to-machine section by itself, because it is below the
            // fold of the Settings window.
            let form = Form { MachineLinksSection() }.formStyle(.grouped).frame(width: 520, height: 640)
            let host = NSHostingView(rootView: form.environmentObject(model).environment(\.theme, model.theme))
            host.frame = NSRect(x: 0, y: 0, width: 520, height: 640)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
            }
        case "links-sync": Task { await model.links.sync(machines: model.machines, sessions: model.sessions) }
        case "links-dump":
            // Writes how each machine stands toward each other machine.
            let lines = model.links.links.map { "\($0.from.name) -> \($0.to.name) [\($0.address)] \($0.state)" }
            try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "git-refresh": Task { await model.refreshGit() }
        case "panel": model.showPanel(AppModel.PanelMode(rawValue: arg) ?? .files)
        case "git-open":
            // A number opens that commit of the history. Anything else is a changed file's path.
            if let index = Int(arg) { if model.gitPanel.commits.indices.contains(index) { model.gitPanel.open(.commit(model.gitPanel.commits[index].hash)) } }
            else { model.gitPanel.open(.change(arg)) }
        case "git-open-file":
            if case .commit(let hash)? = model.gitPanel.route.last { model.gitPanel.open(.commitFile(hash: hash, path: arg)) }
        case "git-back": model.gitPanel.back()
        case "git-large": model.gitPanel.large.toggle()
        case "git-toggle": model.gitPanel.toggle(arg)
        case "git-message": model.gitPanel.message = arg.replacingOccurrences(of: "\\n", with: "\n")
        case "git-commit": model.gitPanel.commit()
        case "git-push": model.gitPanel.push()
        case "git-pull": model.gitPanel.pull()
        case "git-sync": model.syncSelectedSpace()
        case "git-update-main": model.updateAllMainBranches()
        case "git-update-main-dump":
            // Writes how each checkout ended in the last update of every main branch, and the note.
            let lines = model.mainUpdates.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" } + ["note: \(model.mainUpdateNote?.text ?? "none")"]
            try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "git-fetch": model.gitPanel.fetch()
        case "git-rebase": model.gitPanel.rebase(onto: arg)
        case "git-continue": model.gitPanel.continueRebase()
        case "git-abort": model.gitPanel.abortOperation()
        case "git-dump":
            // Writes what the app knows about each space's git state.
            let lines = model.git.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.branch) behind=\($0.value.behind) ahead=\($0.value.ahead)" }
            try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "snapshot-markdown":
            // Draws an agent's answer by itself, at the chat's width: "SOURCE|PATH".
            let parts = arg.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let text = try? String(contentsOfFile: parts[0], encoding: .utf8) else { break }
            let answer = MarkdownText(text: text).padding(20).frame(width: 760, alignment: .leading)
            let page = answer.background(SwiftUI.Color(model.theme.interface.content)).environment(\.theme, model.theme)
            let host = NSHostingView(rootView: page)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
            }
        case "snapshot-chat-parts":
            // Draws the parts of the chat that only show while an agent works, which a test
            // cannot make an agent do: the working line, a run of tools with one still
            // running, the states of the send button, and a full status line.
            var status = AgentStatus()
            status.model = "claude-fable-5-2"
            status.effort = "high"
            status.branch = "feature/chat-view-redesign"
            status.contextTokens = 830_000
            var running = ToolCall(id: "r3", name: "Bash", summary: "Run the Git tests")
            running.detail = "swift test --filter GitTests"
            let calls = [ToolCall(id: "r1", name: "Read", summary: "Git/GitDiffView.swift", result: "ok"), ToolCall(id: "r2", name: "Edit", summary: "Git/GitDiffView.swift", result: "ok"), running]
            let chat = ChatMetrics(theme: model.theme, mac: true, width: 700)
            let parts = VStack(alignment: .leading, spacing: 14) {
                ToolGroup(calls: calls)
                WorkingLine(since: Date().addingTimeInterval(-134))
                HStack(spacing: 12) {
                    SendButton(ready: true, working: false, send: {}, stop: {})
                    SendButton(ready: false, working: true, send: {}, stop: {})
                    SendButton(ready: false, working: false, send: {}, stop: {})
                }
                ChatFooter(status: status, run: { _ in }) { EmptyView() }
            }
            .padding(20)
            .frame(width: 660, alignment: .leading)
            .background(SwiftUI.Color(model.theme.interface.content))
            .environment(\.theme, model.theme)
            .environment(\.chat, chat)
            let host = NSHostingView(rootView: parts)
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
            }
        case "snapshot-sidebar":
            // Draws the sidebar by itself, because its see-through background does not show
            // in a window snapshot.
            let host = NSHostingView(rootView: SidebarView().environmentObject(model).environment(\.theme, model.theme)
                .frame(width: 250, height: 520).background(SwiftUI.Color(model.theme.interface.sidebar)))
            host.frame = NSRect(x: 0, y: 0, width: 250, height: 520)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
            }
        case "snapshot-strip":
            // Draws the sidebar's bottom strip by itself, because the sidebar's see-through
            // background does not show in a window snapshot.
            let host = NSHostingView(rootView: MachineStrip().environmentObject(model).environment(\.theme, model.theme)
                .frame(width: 240).background(SwiftUI.Color(model.theme.interface.sidebar)))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
            }
        case "snapshot-browser":
            // Shows the folder browser in its own window, starting at the folder given after
            // the picture's path, and draws it once it has had time to read the folder.
            let parts = arg.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let machine = model.machines.first else { break }
            let host = NSHostingView(rootView: FolderBrowser(session: model.session(machine.id), machineName: machine.name, start: parts[1]) { _ in })
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[0]))
                }
                window.close()
            }
        case "snapshot-sheet":
            // Draws the sheet that is on the main window.
            if let sheet = NSApp.windows.compactMap(\.attachedSheet).first, let view = sheet.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg))
            }
        case "settings":
            // Opens the settings page on a tab, the way the sidebar's gear does; "close" shuts it.
            if arg == "close" { model.closeSettings() } else { model.showSettings(arg.isEmpty ? "general" : arg) }
        case "usage":
            // Opens the Agent Usage page, the way the Machines menu does; "close" shuts it.
            if arg == "close" { model.closeUsage() } else { model.showUsage() }
        case "usage-dump":
            // Writes what the Agent Usage page knows, one account or gap a line.
            let lines = model.usage.accounts.map { account in
                let limits = account.report?.limits.map { "\($0.title)=\($0.percent)" }.joined(separator: " ") ?? "none"
                return "account \(account.info.email ?? account.id) plan=\(account.info.plan ?? "") [\(account.machines.joined(separator: ","))] \(limits) note=\(account.note ?? "")"
            } + model.usage.gaps.map { "gap \($0.machine) \($0.reason)" }
            try? lines.joined(separator: "\n").write(toFile: arg, atomically: true, encoding: .utf8)
        case "open-unsorted":
            // Opens a terminal that is in no space, the way a click on its row does.
            for machine in model.machines {
                if let terminal = model.store(machine.id)?.unsortedTerminals.first(where: { $0.address == arg }) { model.open(terminal: terminal, machineID: machine.id) }
            }
        case "key":
            // Sends one key press by its key code, the way the keyboard does, so that the
            // app's own key monitors see it.
            if let code = UInt16(arg), let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
               let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) {
                NSApp.sendEvent(event)
            }
        case "press":
            // press <mods> <key code> <unmodified character> <typed character>: one key press
            // with modifiers, such as "cmd+opt 44 / ÷", so menu keys go the way the keyboard sends them.
            let f = arg.split(separator: " ").map(String.init)
            var flags: NSEvent.ModifierFlags = []
            for name in (f.first ?? "").split(separator: "+") {
                switch name {
                case "cmd": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "opt": flags.insert(.option)
                case "ctrl": flags.insert(.control)
                default: break
                }
            }
            if f.count == 4, let code = UInt16(f[1]), let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
               let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: f[3], charactersIgnoringModifiers: f[2], isARepeat: false, keyCode: code) {
                NSApp.sendEvent(event)
            }
        case "chat": model.toggleChat()
        case "chat-open-tools": ChatTesting.openTools = arg == "on"
        case "chat-paste-image":
            // Pastes a picture file into the chat box with a real Command-V key event. The
            // picture goes on a clipboard of the test's own, so the person's clipboard is not touched.
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: arg)),
                  let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }) else { break }
            let board = NSPasteboard(name: NSPasteboard.Name("com.cloudmanic.shellac.test"))
            board.clearContents()
            board.setData(data, forType: .png)
            ChatAttachment.pasteboard = board
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9
            ) { NSApp.sendEvent(event) }
        case "files": model.toggleFilePanel()
        case "files-find": model.findFile()
        case "files-query": model.files.query = arg
        case "files-toggle": if let root = model.files.root { model.files.toggle(root + "/" + arg) }
        case "files-open": if let root = model.files.root { model.files.openFile(root + "/" + arg) }
        case "files-open-result": model.files.openMarkedResult()
        case "files-large": model.files.fullScreen.toggle()
        case "files-close": model.files.closeFile()
        case "focus-pane":
            // Moves the focus to the pane at this place in the front tab, the way a click does.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let index = Int(arg), tab.root.paneIDs.indices.contains(index) {
                model.paneFocused(machineID: ref.machineID, paneID: tab.root.paneIDs[index])
            }
        case "chat-draft":
            // Puts text in the chat box of the focused pane, as if the person typed it.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                model.chatComposer(machineID: ref.machineID, paneID: pane).draft = arg
            }
        case "chat-send":
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                Task { try? await model.sendChat(arg, machineID: ref.machineID, paneID: pane) }
            }
        case "press-button":
            // Presses the focused pane's answer button at this place.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab), let index = Int(arg),
               let buttons = model.terminal(machineID: ref.machineID, paneID: pane)?.offeredButtons, buttons.indices.contains(index) {
                model.pressButton(buttons[index], machineID: ref.machineID, paneID: pane)
            }
        case "skill-answer": model.skills.answer(yes: arg == "yes")
        case "pane-view":
            // Writes where the focused pane's terminal view is, to check it is on screen.
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
                let view = model.controller(machineID: ref.machineID, paneID: pane).view
                let text = "pane=\(pane) zoomed=\(model.zoomedPane(in: tab) ?? "-") frame=\(view.frame) superview=\(view.superview?.frame ?? .zero) window=\(view.window != nil) hidden=\(view.isHiddenOrHasHiddenAncestor)"
                try? text.write(toFile: arg, atomically: true, encoding: .utf8)
            }
        case "responder":
            // Writes what holds the keyboard in the main window.
            let holder = NSApp.windows.first { $0.isVisible && $0.frame.width > 300 }?.firstResponder
            try? String(describing: holder.map { type(of: $0) }).write(toFile: arg, atomically: true, encoding: .utf8)
        case "dump": dump(to: arg)
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }

    /// Presses and lets go of the mouse on the first picture placeholder on the screen of a
    /// terminal view.
    private func clickPicture(_ view: PaneTerminalView) {
        guard let window = view.window, let size = view.cellSizeInPoints,
              let rows = view.terminalContentSnapshot(region: .viewport)?.rows else { return }
        for (row, line) in rows.enumerated() {
            guard let column = line.cells.firstIndex(where: { $0.text.unicodeScalars.first?.value == TerminalPictures.placeholderScalar }) else { continue }
            let fromTop = (CGFloat(row) + 0.5) * size.height
            let point = CGPoint(x: (CGFloat(column) + 0.5) * size.width, y: view.isFlipped ? fromTop : view.bounds.height - fromTop)
            let location = view.convert(point, to: nil)
            // The events go straight to the view: a window in the background would take a
            // first click only to come forward.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { continue }
                if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
            return
        }
    }

    /// Saves a picture of the main window by rendering its layer tree, which needs no
    /// screen-recording permission and works while the display is asleep.
    private func snapshot(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 300 }),
              let view = window.contentView?.superview ?? window.contentView, let layer = view.layer else { return }
        let scale: CGFloat = 2
        let size = view.bounds.size
        guard let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.scaleBy(x: scale, y: scale)
        layer.render(in: context)
        guard let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// Writes a text description of the app's state, for checks that do not need a picture.
    private func dump(to path: String) {
        let model = AppModel.shared
        var out = "theme=\(model.theme.id)\n"
        out += "crashPending=\(CrashReporter.shared.pending?.lastPathComponent ?? "-")\n"
        out += "crashNewest=\(CrashReporter.newestReport(after: .distantPast)?.lastPathComponent ?? "-") lastCheck=\(model.state.lastCrashCheck ?? -1) offer=\(model.settings.offerCrashReports)\n"
        // The window number lets a script capture this window with `screencapture -l`.
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 300 }) {
            out += "window=\(window.windowNumber)\n"
            // Every visible window, so a script can capture a sheet or the settings window.
            for other in NSApp.windows where other.isVisible { out += "win \(other.windowNumber) \(other.title)\n" }
            // Which view gets the keys, so a test can tell if typing would reach a terminal.
            out += "responder=\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "-") key=\(window.isKeyWindow)\n"
        }
        for machine in model.machines {
            let session = model.session(machine.id)
            out += "machine \(machine.name) id=\(machine.id) phase=\(String(describing: session?.phase ?? .idle)) terminals=\(session?.terminals.count ?? 0)\n"
            if !machine.isLocal { out += "  reach \(machine.endpoint.map { "\($0.user)@\($0.host):\($0.port)" } ?? "-") systemSSH=\(machine.usesSystemSSH == true)\n" }
            if let setup = model.setups[machine.id] { out += "  setup done=\(setup.done) now=\(setup.now ?? "-") needsPassword=\(setup.needsPassword) error=\(setup.error ?? "-")\n" }
        }
        out += "skill own=\(model.skills.skill?.version ?? "-") states=\(model.skills.states) asking=\(model.skills.asking) failures=\(model.skills.failures) declined=\(model.state.declinedSkills)\n"
        out += "sharedSelf=\(model.sharedSelf?.sshHost ?? "-") note=\(model.sharedSelfNote ?? "-") \(model.sharingSummary)\n"
        for project in model.projects {
            out += "project \(project.name)\n"
            for entry in project.spaces.flatMap({ [$0] + $0.worktrees }) {
                out += "  space \(entry.space.name) cwd=\(entry.space.cwd) worktree=\(entry.space.worktree?.branch ?? "-")\n"
                for tab in entry.space.tabs {
                    let panes = tab.root.paneIDs.map { id in model.terminal(machineID: entry.ref.machineID, paneID: id)?.address ?? "none" }
                    out += "    tab \(tab.name) panes=\(panes.joined(separator: ","))\n"
                    if case .split(let split) = tab.root { out += "      fractions=\(split.fractions.map { String(format: "%.2f", $0) }.joined(separator: ","))\n" }
                }
            }
        }
        out += "core latest=\(model.cores.latest ?? "-") outdated=\(model.outdatedMachines.map(\.name).joined(separator: ",")) facts=\(model.cores.facts.map { "\($0.key):mac=\($0.value.isMac):\($0.value.corePath)" }.joined(separator: ",")) working=\(model.cores.working) failures=\(model.cores.failures)\n"
        let files = model.files
        out += "files visible=\(model.state.filePanelVisible) root=\(files.root ?? "-") rows=\(files.rows.map { String(repeating: ">", count: $0.depth) + $0.name }.joined(separator: ",")) results=\(files.results.prefix(5).joined(separator: ",")) open=\(files.open?.path ?? "-") large=\(files.fullScreen) loaded=\(files.loaded)\n"
        let git = model.gitPanel
        out += "git mode=\(model.panelMode.rawValue) repo=\(git.isRepo) branch=\(git.snapshot?.branch ?? "-") upstream=\(git.snapshot?.upstream ?? "-") ahead=\(git.snapshot?.ahead ?? 0) behind=\(git.snapshot?.behind ?? 0) op=\(git.snapshot?.operation?.rawValue ?? "-") changes=\((git.snapshot?.changes ?? []).map { "\($0.kind.letter):\($0.path):+\($0.additions)-\($0.deletions)" }.joined(separator: ",")) excluded=\(git.excluded.sorted().joined(separator: ",")) commits=\(git.commits.prefix(4).map(\.subject).joined(separator: "|")) unpushed=\(git.unpushed.count) route=\(git.route) large=\(git.large) working=\(git.working ?? "-") failure=[\(git.failure ?? "")] note=[\(git.note ?? "")] branches=\(git.branches.joined(separator: ","))\n"
        out += "selection=\(model.selection.flatMap { model.space($0)?.name } ?? "-")\n"
        if case .picture(let shown) = model.sheet { out += "picture-sheet \(Int(shown.image.size.width))x\(Int(shown.image.size.height))\n" }
        if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) {
            let on = model.isChat(machineID: ref.machineID, paneID: pane)
            let composer = model.chatComposer(machineID: ref.machineID, paneID: pane)
            out += "buttons=\(model.terminal(machineID: ref.machineID, paneID: pane)?.offeredButtons ?? [])\n"
            out += "composer draft=[\(composer.draft)] rows=\(composer.suggestions.prefix(6).map(\.title).joined(separator: ",")) fill=[\(composer.current?.fill ?? "")]\n"
            out += "chat=\(on)"
            if on, let feed = model.chatFeed(machineID: ref.machineID, paneID: pane) {
                out += " phase=\(feed.phase) items=\(feed.items.count)\n"
                // The last entries, so a test can check what the chat shows without a picture.
                for item in feed.items { if case .tool(let call) = item.kind, !call.images.isEmpty { out += "  chat-tool-pictures \(call.name) \(call.images.map { "\($0.mediaType):\($0.data.count)" }.joined(separator: ",")) result=[\(call.result ?? "nil")]\n" } }
                for item in feed.items.suffix(6) { out += "  chat-item \(String(describing: item.kind).prefix(140).replacingOccurrences(of: "\n", with: " "))\n" }
            } else {
                out += "\n"
            }
        }
        out += "link=\(model.lastOpenedLink?.absoluteString ?? "-")\n"
        for machine in model.machines {
            for terminal in model.store(machine.id)?.unsortedTerminals ?? [] { out += "unsorted \(machine.name) \(terminal.address) \(terminal.currentDirectory ?? "-")\n" }
        }
        out += "inbox=\(model.inbox.count) needsYou=\(model.needsYouCount)\n"
        out += "error=\(model.errorMessage ?? "-")\n"
        try? out.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
#endif
