//
// KeyToolbarSetup.swift
// Shellac
//
// Created on 2026-12-17.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import SwiftUI

/// A key or pop-up that the key toolbar can hold. The raw value is what is saved.
enum ToolbarKey: String, CaseIterable, Identifiable {
    case esc, ctrl, tab, shiftTab, enter, backspace
    case arrows, commands
    case up, down, left, right
    case home, end, pageUp, pageDown
    case pipe, slash, backslash, tilde, dash, underscore
    case paste, mouse

    /// The groups of the settings list, in order.
    enum Group: String, CaseIterable, Identifiable {
        case keys = "Keys", popUps = "Pop-Ups", arrows = "Arrows", navigation = "Navigation", symbols = "Symbols", other = "Other"
        var id: String { rawValue }
    }

    var id: String { rawValue }

    /// The word or sign on the key. Nil for a key that shows a symbol.
    var title: String? {
        switch self {
        case .esc: "esc"
        case .ctrl: "ctrl"
        case .home: "home"
        case .end: "end"
        case .pageUp: "pgup"
        case .pageDown: "pgdn"
        case .pipe: "|"
        case .slash: "/"
        case .backslash: "\\"
        case .tilde: "~"
        case .dash: "-"
        case .underscore: "_"
        default: nil
        }
    }

    /// The SF Symbol on the key. Nil for a key that shows a word.
    var symbol: String? {
        switch self {
        case .tab: "arrow.right.to.line"
        case .shiftTab: "arrow.left.to.line"
        case .enter: "return"
        case .backspace: "delete.left"
        case .arrows: "dpad"
        case .commands: "square.grid.2x2"
        case .up: "arrow.up"
        case .down: "arrow.down"
        case .left: "arrow.left"
        case .right: "arrow.right"
        case .paste: "doc.on.clipboard"
        case .mouse: "hand.tap"
        default: nil
        }
    }

    /// What VoiceOver and the settings call the key.
    var name: String {
        switch self {
        case .esc: "Escape"
        case .ctrl: "Control"
        case .tab: "Tab"
        case .shiftTab: "Shift-Tab"
        case .enter: "Return"
        case .backspace: "Delete"
        case .arrows: "Arrow Pad"
        case .commands: "Commands"
        case .up: "Up"
        case .down: "Down"
        case .left: "Left"
        case .right: "Right"
        case .home: "Home"
        case .end: "End"
        case .pageUp: "Page Up"
        case .pageDown: "Page Down"
        case .pipe: "Pipe"
        case .slash: "Slash"
        case .backslash: "Backslash"
        case .tilde: "Tilde"
        case .dash: "Dash"
        case .underscore: "Underscore"
        case .paste: "Paste"
        case .mouse: "Touches Go to the Program"
        }
    }

    /// What the key does, for the settings list. Nil when the name says it all.
    var detail: String? {
        switch self {
        case .esc: "Stops the agent, or closes its menu"
        case .ctrl: "Control keys, such as Control-C"
        case .tab: "Completes a command or a file name"
        case .shiftTab: "Changes the mode of Claude Code"
        case .arrows: "Arrow keys and Return, in a pad over the terminal"
        case .commands: "The commands of the agent in the pane"
        case .paste: "Pastes the clipboard into the terminal"
        case .mouse: "Taps and drags go to programs such as vim and tmux"
        default: nil
        }
    }

    /// True for a key that presses again and again while it is held.
    var repeats: Bool {
        switch self {
        case .up, .down, .left, .right, .backspace, .pageUp, .pageDown: true
        default: false
        }
    }

    /// The group the settings list the key under.
    var group: Group {
        switch self {
        case .esc, .ctrl, .tab, .shiftTab, .enter, .backspace: .keys
        case .arrows, .commands: .popUps
        case .up, .down, .left, .right: .arrows
        case .home, .end, .pageUp, .pageDown: .navigation
        case .pipe, .slash, .backslash, .tilde, .dash, .underscore: .symbols
        case .paste, .mouse: .other
        }
    }
}

/// One button of the toolbar: a key, or a shortcut that types text.
struct ToolbarButton: Codable, Hashable, Identifiable {
    /// The key's raw value, or a new id for a shortcut.
    var id: String
    var key: ToolbarKey?
    /// What a shortcut's button shows.
    var label = ""
    /// What a shortcut types.
    var text = ""
    /// True when a shortcut also presses Return, so it is sent like a message.
    var sends = true

    /// A button for a key.
    static func key(_ key: ToolbarKey) -> ToolbarButton {
        ToolbarButton(id: key.rawValue, key: key)
    }

    /// A button for a shortcut. With no label, the text is the label.
    static func shortcut(label: String = "", text: String, sends: Bool) -> ToolbarButton {
        ToolbarButton(id: UUID().uuidString, key: nil, label: label, text: text, sends: sends)
    }

    /// What the button shows when it is a shortcut.
    var shortcutTitle: String { label.isEmpty ? text : label }

    private enum CodingKeys: String, CodingKey { case id, key, label, text, sends }

    /// Saves the key by its raw value.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(key?.rawValue, forKey: .key)
        try c.encode(label, forKey: .label)
        try c.encode(text, forKey: .text)
        try c.encode(sends, forKey: .sends)
    }

    /// Reads a saved button. A key this version does not know is read as a shortcut with no
    /// text, which the setup then drops.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        key = try c.decodeIfPresent(String.self, forKey: .key).flatMap(ToolbarKey.init(rawValue:))
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        sends = try c.decodeIfPresent(Bool.self, forKey: .sends) ?? true
    }

    /// Makes a button from its parts.
    init(id: String, key: ToolbarKey?, label: String = "", text: String = "", sends: Bool = true) {
        self.id = id
        self.key = key
        self.label = label
        self.text = text
        self.sends = sends
    }
}

/// The program that runs in a pane, which decides the commands the toolbar offers.
enum PaneProgram {
    case claude, codex, shell

    /// The program's name for people.
    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .shell: "Shell"
        }
    }

    /// The commands most people use, most used first.
    var commands: [AgentCommand] {
        switch self {
        case .claude: AgentCommand.claude
        case .codex: AgentCommand.codex
        case .shell: AgentCommand.shell
        }
    }
}

/// A command the toolbar can run in a program, such as `/clear` in Claude Code.
struct AgentCommand: Identifiable, Hashable {
    /// What is typed, such as `/clear` or `claude --continue`.
    let text: String
    /// A few words on what it does.
    let detail: String
    /// True when the person must type more after it, so it is not sent at once.
    var needsMore = false

    var id: String { text }

    /// The Claude Code commands most people use.
    static let claude: [AgentCommand] = [
        AgentCommand(text: "/clear", detail: "new chat"),
        AgentCommand(text: "/compact", detail: "shrink"),
        AgentCommand(text: "/resume", detail: "old chat"),
        AgentCommand(text: "/model", detail: "model"),
        AgentCommand(text: "/context", detail: "context"),
        AgentCommand(text: "/usage", detail: "limits"),
        AgentCommand(text: "/rewind", detail: "go back"),
        AgentCommand(text: "/permissions", detail: "access"),
    ]

    /// The Codex commands most people use.
    static let codex: [AgentCommand] = [
        AgentCommand(text: "/new", detail: "new chat"),
        AgentCommand(text: "/compact", detail: "shrink"),
        AgentCommand(text: "/model", detail: "model"),
        AgentCommand(text: "/approvals", detail: "access"),
        AgentCommand(text: "/diff", detail: "changes"),
        AgentCommand(text: "/review", detail: "review"),
        AgentCommand(text: "/status", detail: "status"),
        AgentCommand(text: "/quit", detail: "quit"),
    ]

    /// What a shell most often needs from a phone: to start an agent.
    static let shell: [AgentCommand] = [
        AgentCommand(text: "claude", detail: "start Claude"),
        AgentCommand(text: "claude --continue", detail: "last chat"),
        AgentCommand(text: "codex", detail: "start Codex"),
        AgentCommand(text: "clear", detail: "clear screen"),
        AgentCommand(text: "exit", detail: "close shell"),
    ]
}

/// The buttons of the key toolbar, their order, and whether the toolbar shows. The setup is
/// this device's own, because what fits on a phone does not fit on an iPad.
@MainActor
final class KeyToolbarSetup: ObservableObject {
    static let shared = KeyToolbarSetup()

    /// Where the setup is kept on this device.
    private static let buttonsKey = "keyToolbarButtons"
    private static let shownKey = "keyToolbarShown"
    private static let boxShownKey = "messageBoxShown"

    /// True while the toolbar shows. False leaves a small button that brings it back.
    @Published var shown: Bool { didSet { UserDefaults.standard.set(shown, forKey: Self.shownKey) } }
    /// True while the message box under a terminal shows. False gives its room to the terminal,
    /// and leaves a small button that brings it back.
    @Published var boxShown: Bool { didSet { UserDefaults.standard.set(boxShown, forKey: Self.boxShownKey) } }
    /// The buttons, in the order they show.
    @Published var buttons: [ToolbarButton] { didSet { save() } }

    /// The buttons a new toolbar has: the keys an agent needs most, then the command people
    /// send most, then the rest of the agent's commands.
    static var defaults: [ToolbarButton] {
        [.key(.esc), .key(.ctrl), .key(.tab), .key(.shiftTab), .key(.arrows),
         .shortcut(text: "/clear", sends: true), .key(.commands)]
    }

    /// Reads the saved setup, or starts with the defaults.
    private init() {
        let defaults = UserDefaults.standard
        shown = defaults.object(forKey: Self.shownKey) as? Bool ?? true
        boxShown = defaults.object(forKey: Self.boxShownKey) as? Bool ?? true
        if let data = defaults.data(forKey: Self.buttonsKey), let saved = try? JSONDecoder().decode([ToolbarButton].self, from: data) {
            buttons = saved.filter { $0.key != nil || !$0.text.isEmpty }
        } else {
            buttons = Self.defaults
        }
    }

    /// Writes the buttons.
    private func save() {
        guard let data = try? JSONEncoder().encode(buttons) else { return }
        UserDefaults.standard.set(data, forKey: Self.buttonsKey)
    }

    /// True when the toolbar has this key.
    func has(_ key: ToolbarKey) -> Bool {
        buttons.contains { $0.key == key }
    }

    /// True when the toolbar has a shortcut that types this text.
    func has(text: String) -> Bool {
        buttons.contains { $0.key == nil && $0.text == text }
    }

    /// Adds a button at the end of the toolbar.
    func add(_ button: ToolbarButton) {
        buttons.append(button)
    }

    /// Adds a command as a shortcut, or takes it off when the toolbar already has it.
    func toggle(command: AgentCommand) {
        if has(text: command.text) {
            buttons.removeAll { $0.key == nil && $0.text == command.text }
        } else {
            add(.shortcut(text: command.text, sends: !command.needsMore))
        }
    }

    /// Saves a changed shortcut, or adds it when it is new.
    func update(_ button: ToolbarButton) {
        if let index = buttons.firstIndex(where: { $0.id == button.id }) {
            buttons[index] = button
        } else {
            add(button)
        }
    }

    /// Takes a button off the toolbar.
    func remove(_ id: String) {
        buttons.removeAll { $0.id == id }
    }

    /// Puts back the buttons a new toolbar has, and shows it.
    func reset() {
        buttons = Self.defaults
        shown = true
        boxShown = true
    }

    /// Takes one step toward less room for the terminal (up) or more (down). Under a terminal
    /// with a message box the steps are: toolbar and box, the box alone, and neither. Without a
    /// box there are two: the toolbar, and none. Returns false when no step was left.
    func step(up: Bool, hasBox: Bool) -> Bool {
        if up {
            if hasBox, !boxShown { boxShown = true }
            else if !shown { shown = true }
            else { return false }
        } else {
            if shown { shown = false }
            else if hasBox, boxShown { boxShown = false }
            else { return false }
        }
        return true
    }
}
