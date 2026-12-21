//
// Shortcuts.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import SwiftUI

/// Every menu key of the Mac app. The menu bar, the command palette and the Keyboard
/// Shortcuts sheet all read their keys from here, so the sheet always shows the real keys.
enum Shortcuts {
    static let settings = KeyboardShortcut(",")
    static let shortcuts = KeyboardShortcut("/", modifiers: [.command, .option])
    static let palette = KeyboardShortcut("k")
    static let agents = KeyboardShortcut("a", modifiers: [.command, .shift])
    static let reconnect = KeyboardShortcut("r", modifiers: [.command, .shift])

    static let newSpace = KeyboardShortcut("n")
    static let newWorktree = KeyboardShortcut("n", modifiers: [.command, .shift])
    static let newTab = KeyboardShortcut("t")
    static let newBrowserTab = KeyboardShortcut("t", modifiers: [.command, .shift])
    static let closeTab = KeyboardShortcut("w", modifiers: [.command, .shift])
    static let nextTab = KeyboardShortcut("]", modifiers: [.command, .shift])
    static let previousTab = KeyboardShortcut("[", modifiers: [.command, .shift])

    static let splitRight = KeyboardShortcut("d")
    static let splitDown = KeyboardShortcut("d", modifiers: [.command, .shift])
    static let zoomPane = KeyboardShortcut(.return, modifiers: [.command, .shift])
    static let nextTerminal = KeyboardShortcut("]")
    static let previousTerminal = KeyboardShortcut("[")
    static let closeTerminal = KeyboardShortcut("w")
    static let biggerText = KeyboardShortcut("+")
    static let smallerText = KeyboardShortcut("-")

    static let reloadPage = KeyboardShortcut("r")
    static let browserToolbar = KeyboardShortcut("b", modifiers: [.command, .shift])
    static let openLocation = KeyboardShortcut("l")

    static let toggleChat = KeyboardShortcut("/")
    static let chatWidth = KeyboardShortcut("f", modifiers: [.command, .shift])

    static let files = KeyboardShortcut("e", modifiers: [.command, .shift])
    static let findFile = KeyboardShortcut("p")

    static let changes = KeyboardShortcut("g", modifiers: [.command, .shift])
    static let history = KeyboardShortcut("y", modifiers: [.command, .shift])
    static let sync = KeyboardShortcut("s", modifiers: [.command, .shift])
    static let updateMain = KeyboardShortcut("u", modifiers: [.command, .shift])

    /// The key that brings a tab of the front space forward, from 1 to 9.
    static func tab(_ number: Int) -> KeyboardShortcut {
        KeyboardShortcut(KeyEquivalent(Character("\(number)")))
    }
}

extension KeyboardShortcut {
    /// The keys as the menu bar writes them, such as ⇧⌘S. The marks go in Apple's order.
    var label: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + Self.name(of: key)
    }

    /// The mark for one key. Keys that are not letters or signs have a symbol of their own.
    private static func name(of key: KeyEquivalent) -> String {
        switch key {
        case .return: return "↩"
        case .escape: return "esc"
        case .tab: return "⇥"
        case .delete: return "⌫"
        case .space: return "Space"
        case .upArrow: return "↑"
        case .downArrow: return "↓"
        case .leftArrow: return "←"
        case .rightArrow: return "→"
        default: return String(key.character).uppercased()
        }
    }
}
