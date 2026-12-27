//
// AgentButtons.swift
// Shellac
//
// Created on 2026-12-26.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacProtocol

/// The answer buttons an agent offers, such as "Merge" or "Yes" and "No". The agent writes
/// them as a label on its terminal, and Core tells every device about a label, so the buttons
/// show and go away everywhere at once.
public enum AgentButtons {
    /// The label that holds the buttons, as a JSON list of texts.
    public static let label = "shellac.buttons"
    /// The most buttons that show. A phone has no room for more.
    public static let limit = 4
    /// The most letters in one button.
    public static let letters = 30

    /// Reads the texts out of the label. A value that is not a list is one button.
    ///
    /// A text that is too long or has more than one line is left out and not cut, because a
    /// press sends the whole text and the person must see all of what they send.
    public static func parse(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        let texts = (try? JSONDecoder().decode([String].self, from: Data(value.utf8))) ?? (value.hasPrefix("[") ? [] : [value])
        var buttons: [String] = []
        for text in texts.map({ $0.trimmingCharacters(in: .whitespaces) }) {
            guard !text.isEmpty, text.count <= letters, !buttons.contains(text),
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) else { continue }
            buttons.append(text)
        }
        return Array(buttons.prefix(limit))
    }

    /// True when a change of state means that the agent began a new turn. An agent that goes
    /// on after a permission question is still in the turn it was in.
    static func startsTurn(from before: AgentState?, to now: AgentState?) -> Bool {
        now == .working && before != .working && before != .blocked
    }

    /// True when sending `text` answers the agent. A slash command, such as a change of model,
    /// does not, unless it is one of the buttons.
    static func isAnswer(_ text: String, to buttons: [String]) -> Bool {
        !text.hasPrefix("/") || buttons.contains(text)
    }
}

extension Terminal {
    /// The buttons to show under this terminal now. There are none while the agent works or
    /// has a question open, because it could not take the answer, and none after the agent has
    /// quit, because the text would go to the shell.
    public var offeredButtons: [String] {
        guard isLive, let agentState, agentState != .working, agentState != .blocked else { return [] }
        return AgentButtons.parse(labels?[AgentButtons.label])
    }
}
