//
// DebugBridge.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

#if DEBUG
import Foundation
import ShellacKit
import UIKit

/// Lets a test drive the app in the simulator, which has no way to tap from a script. The
/// test writes one command per line to `cache/debug-commands` in the app's files, and reads
/// the answers from `cache/debug-output`. Debug builds only, and only when the app is
/// started with `SHELLAC_DEBUG_BRIDGE=1`.
@MainActor
final class DebugBridge {
    static let shared = DebugBridge()
    private weak var model: MobileModel?
    private var timer: Timer?
    private var commands: URL?
    private var output: URL?

    /// Starts reading the command file.
    func start(model: MobileModel) {
        guard ProcessInfo.processInfo.environment["SHELLAC_DEBUG_BRIDGE"] == "1", timer == nil else { return }
        self.model = model
        commands = model.config.paths.cache.appendingPathComponent("debug-commands")
        output = model.config.paths.cache.appendingPathComponent("debug-output")
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    /// Runs the commands that wait in the file, and empties it.
    private func poll() {
        guard let commands, let text = try? String(contentsOf: commands, encoding: .utf8), !text.isEmpty else { return }
        try? "".write(to: commands, atomically: true, encoding: .utf8)
        for line in text.split(separator: "\n") { run(String(line)) }
    }

    /// Adds a line to the answers file.
    private func say(_ text: String) {
        guard let output else { return }
        let old = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        try? (old + text + "\n").write(to: output, atomically: true, encoding: .utf8)
    }

    /// The pane the person works in, in the space that shows.
    private var current: (ref: SpaceRef, tab: LayoutTab, pane: String)? {
        guard let model, let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) else { return nil }
        return (ref, tab, pane)
    }

    /// Runs one command.
    private func run(_ line: String) {
        guard let model else { return }
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        let words = rest.split(separator: " ").map(String.init)
        switch parts.first ?? "" {
        case "pubkey":
            say("pubkey \(model.publicKeyLine ?? "none")")
        case "add-machine":
            guard words.count >= 4 else { return say("usage: add-machine NAME HOST USER PORT [SESSION]") }
            model.addMachine(name: words[0], host: words[1], user: words[2], port: Int(words[3]), session: words.count > 4 ? words[4] : nil)
        case "machine-host":
            // Points a machine at another host, such as one that never answers, to drop its line.
            guard words.count == 2, var machine = model.machines.first(where: { $0.name == words[0] }) else { return say("usage: machine-host NAME HOST") }
            machine.sshHost = words[1]
            model.updateMachine(machine)
        case "network":
            model.debugNetwork(usable: rest != "off")
        case "remove-machines":
            model.machines.map(\.id).forEach(model.removeMachine)
        case "sign-in":
            if let machine = model.machines.first { model.signIn(to: machine.id, password: rest) }
        case "open":
            let all = model.projects.flatMap { $0.spaces.flatMap { [$0] + $0.worktrees } }
            if let found = all.first(where: { $0.space.name == rest }) { model.selection = found.ref } else { say("no space \(rest)") }
        case "back":
            model.selection = nil
        case "sheet":
            switch rest {
            case "settings": model.sheet = .settings
            case "agents": model.sheet = .agents
            case "usage": model.sheet = .usage
            case "newspace": model.sheet = .newSpace(project: nil)
            case "addmachine": model.sheet = .addMachine
            case "machine": model.sheet = model.machines.first.map { .machine($0.id) }
            default: model.sheet = nil
            }
        case "new-space":
            guard words.count >= 4, let machine = model.machines.first(where: { $0.name == words[0] }) else { return say("usage: new-space MACHINE NAME PROJECT CWD") }
            model.createSpace(machineID: machine.id, name: words[1], project: words[2] == "-" ? "" : words[2], cwd: words[3])
        case "new-tab":
            if let current { model.addTab(to: current.ref) }
        case "browser-tab":
            if let current { model.addBrowserTab(to: current.ref) }
        case "web-open":
            // Opens an address in the focused browser pane, as if the person typed it.
            if let current, model.web(machineID: current.ref.machineID, paneID: current.pane) != nil {
                model.webController(machineID: current.ref.machineID, paneID: current.pane).open(rest)
            }
        case "web-chromeless":
            if let current { model.setChromeless(rest == "on", machineID: current.ref.machineID, paneID: current.pane) }
        case "web-dump":
            // Says the focused browser pane's page as the layout has it and as it shows.
            guard let current, let page = model.web(machineID: current.ref.machineID, paneID: current.pane) else { return say("web none") }
            let browser = model.webController(machineID: current.ref.machineID, paneID: current.pane)
            say("web layout=\(page.url) chromeless=\(page.isChromeless) shown=\(browser.webView.url?.absoluteString ?? "") tab=\(current.tab.name)")
        case "tab":
            if let current, let space = model.space(current.ref), let index = Int(rest), space.tabs.indices.contains(index) {
                model.selectTab(space.tabs[index].id, in: current.ref)
            }
        case "split":
            if let current { model.splitPane(machineID: current.ref.machineID, paneID: current.pane, axis: rest == "down" ? .vertical : .horizontal) }
        case "pane":
            if let current, let index = Int(rest), current.tab.root.paneIDs.indices.contains(index) {
                model.paneFocused(machineID: current.ref.machineID, paneID: current.tab.root.paneIDs[index])
            }
        case "chat":
            if let current { model.setChat(rest == "on", machineID: current.ref.machineID, paneID: current.pane) }
        case "message-box":
            // message-box on | message-box off: the setting for the box under a terminal.
            model.settings.terminalMessageBox = rest == "on"
        case "spaces-search": NotificationCenter.default.post(name: ChatTesting.spacesSearch, object: rest)
        case "collapse":
            // collapse PROJECT: shows or hides the project's spaces in the list.
            model.toggleCollapsed(rest)
        case "chat-open-tools": ChatTesting.openTools = rest == "on"
        case "chat-draft":
            if let current { model.chatComposer(machineID: current.ref.machineID, paneID: current.pane).draft = rest }
        case "tab-key":
            // Completes the word in the message box, as Tab does, and says what the box holds.
            guard let current, let terminal = model.terminal(machineID: current.ref.machineID, paneID: current.pane), let shell = model.shell(in: terminal) else { return say("tab-key: no shell") }
            let composer = model.chatComposer(machineID: current.ref.machineID, paneID: current.pane)
            Task {
                do {
                    let found = try await composer.completeWord(session: model.session(current.ref.machineID), shell: shell, folder: terminal.currentDirectory)
                    say("tab-key found=\(found) draft=[\(composer.draft)] rows=\(composer.suggestions.map(\.title).joined(separator: ","))")
                } catch {
                    say("tab-key failed \(error)")
                }
            }
        case "chat-send":
            guard let current else { return }
            Task {
                do {
                    try await model.sendChat(rest, machineID: current.ref.machineID, paneID: current.pane)
                    say("chat-send ok")
                } catch {
                    say("chat-send failed \(error)")
                }
            }
        case "press-button":
            // Sends the text of the pane's answer button at this place.
            guard let current, let index = Int(rest),
                  let buttons = model.terminal(machineID: current.ref.machineID, paneID: current.pane)?.offeredButtons, buttons.indices.contains(index) else { return say("no such button") }
            Task { do { try await model.sendChat(buttons[index], machineID: current.ref.machineID, paneID: current.pane); say("press-button ok") } catch { say("press-button failed \(error)") } }
        case "skill-answer": model.skills.answer(yes: rest == "yes")
        case "type":
            guard let current else { return }
            let terminal = model.paneTerminal(machineID: current.ref.machineID, paneID: current.pane)
            Task {
                guard await terminal.readyToType() else { return say("type failed: not attached") }
                terminal.type(rest.replacingOccurrences(of: "<CR>", with: "\r").replacingOccurrences(of: "<DOWN>", with: "\u{1b}[B").replacingOccurrences(of: "<ESC>", with: "\u{1b}"))
            }
        case "pinch":
            // pinch begin | pinch SCALE | pinch end
            guard let current else { return }
            let terminal = model.paneTerminal(machineID: current.ref.machineID, paneID: current.pane)
            switch rest {
            case "begin": terminal.pinch(state: .began, scale: 1)
            case "end": terminal.pinch(state: .ended, scale: 1)
            default: terminal.pinch(state: .changed, scale: Double(rest) ?? 1)
            }
            say("font \(model.settings.terminalFontSize) view \(terminal.view.font.pointSize) grid \(terminal.gridSize.cols)x\(terminal.gridSize.rows)")
        case "focus":
            if let current { model.paneTerminal(machineID: current.ref.machineID, paneID: current.pane).focus() }
        case "clipboard-picture":
            // Puts a small picture on the clipboard, to test Paste.
            let size = CGSize(width: 240, height: 160)
            UIPasteboard.general.image = UIGraphicsImageRenderer(size: size).image { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.systemYellow.setFill()
                context.fill(CGRect(x: 30, y: 30, width: 80, height: 60))
            }
        case "clipboard-text":
            UIPasteboard.general.string = rest
        case "volume-state":
            say(VolumeKeys.shared.state)
        case "volume-key":
            VolumeKeys.shared.press(rest == "up" ? -1 : 1)
        case "unfocus":
            if let current { model.paneTerminal(machineID: current.ref.machineID, paneID: current.pane).unfocus() }
        case "key-toolbar":
            // key-toolbar on | off | box-on | box-off | reset | dump
            let setup = KeyToolbarSetup.shared
            switch rest {
            case "reset": setup.reset()
            case "box-on", "box-off": setup.boxShown = rest == "box-on"
            case "dump": say("toolbar shown=\(setup.shown) box=\(setup.boxShown) " + setup.buttons.map { $0.key?.rawValue ?? $0.shortcutTitle }.joined(separator: ","))
            default: setup.shown = rest == "on"
            }
        case "theme":
            model.settings.themeMode = rest
        case "sidebar":
            model.toggleSidebar()
        case "zoom":
            if let ref = model.selection, let tab = model.selectedTab(in: ref), let pane = model.focusedPane(in: tab) { model.toggleZoom(pane, in: tab) }
        case "git":
            // git | git history | git open PATH-OR-INDEX | git back | git message TEXT | git commit | git push | git pull | git close
            let panel = model.gitPanel
            let argument = words.dropFirst().joined(separator: " ")
            switch words.first ?? "" {
            case "": if let ref = model.selection { model.sheet = .git(ref) }
            case "changes": panel.tab = .changes
            case "history": panel.tab = .history
            case "open":
                if let index = Int(argument) { if panel.commits.indices.contains(index) { panel.open(.commit(panel.commits[index].hash)) } }
                else { panel.open(.change(argument)) }
            case "open-file": if case .commit(let hash)? = panel.route.last { panel.open(.commitFile(hash: hash, path: argument)) }
            case "back": panel.back()
            case "message": panel.message = argument
            case "commit": panel.commit()
            case "push": panel.push()
            case "pull": panel.pull()
            case "close": model.sheet = nil
            default: say("unknown \(line)")
            }
        case "files":
            // files | files toggle PATH | files open PATH | files find TEXT | files back | files close
            let panel = model.files
            let argument = words.dropFirst().joined(separator: " ")
            switch words.first ?? "" {
            case "": if let ref = model.selection { model.sheet = .files(ref) }
            case "toggle": panel.toggle((panel.root ?? "") + "/" + argument)
            case "open": panel.openFile((panel.root ?? "") + "/" + argument)
            case "find": panel.query = argument
            case "back": panel.closeFile()
            case "close": model.sheet = nil
            default: say("unknown \(line)")
            }
        case "dump":
            dump()
        default:
            say("unknown \(line)")
        }
    }

    /// Writes what the app knows and shows.
    private func dump() {
        guard let model else { return }
        var lines = ["--- dump"]
        for machine in model.machines {
            lines.append("machine \(machine.name) host=\(machine.sshHost ?? "") phase=\(model.session(machine.id)?.phase.isConnected == true ? "connected" : model.statusText(machine)) terminals=\(model.session(machine.id)?.terminals.count ?? 0)")
            if let setup = model.setups[machine.id] {
                lines.append("  setup done=\(setup.done) now=\(setup.now ?? "-") needsPassword=\(setup.needsPassword) error=\(setup.error ?? "-")")
            }
        }
        lines.append("skill own=\(model.skills.skill?.version ?? "-") states=\(model.skills.states) asking=\(model.skills.asking) failures=\(model.skills.failures) declined=\(model.state.declinedSkills)")
        for project in model.projects {
            lines.append("project \(project.name): " + project.spaces.map { "\($0.space.name)(\($0.space.tabs.count) tabs)" }.joined(separator: ", "))
        }
        lines.append("agents=\(model.agents.count) needsYou=\(model.needsYouCount) sheet=\(model.sheet?.id ?? "none")")
        lines.append("banner offline=\(model.offline) reconnecting=\(model.reconnecting.count) unreachable=\(model.unreachable.count)")
        if let current, let space = model.space(current.ref) {
            let terminal = model.terminal(machineID: current.ref.machineID, paneID: current.pane)
            let grid = model.paneTerminal(machineID: current.ref.machineID, paneID: current.pane).gridSize
            lines.append("showing space=\(space.name) tab=\(current.tab.name) panes=\(current.tab.root.paneIDs.count) terminal=\(terminal?.address ?? "none") size=\(terminal?.cols ?? 0)x\(terminal?.rows ?? 0) view=\(grid.cols)x\(grid.rows)")
            let chat = model.isChat(machineID: current.ref.machineID, paneID: current.pane)
            let feed = model.chatFeed(machineID: current.ref.machineID, paneID: current.pane)
            let composer = model.chatComposer(machineID: current.ref.machineID, paneID: current.pane)
            lines.append("buttons=\(terminal?.offeredButtons ?? [])")
            lines.append("messageBox=\(model.settings.terminalMessageBox) app=\(terminal?.status?.app ?? "-") program=\(terminal?.foreground?.argv.first ?? "-")")
            lines.append("chat=\(chat) items=\(feed?.items.count ?? 0) state=\(terminal?.agentState.map { "\($0)" } ?? "none") draft=[\(composer.draft)] rows=\(composer.suggestions.map(\.title).prefix(5).joined(separator: ","))")
        } else {
            lines.append("showing nothing")
        }
        say(lines.joined(separator: "\n"))
    }
}
#endif
