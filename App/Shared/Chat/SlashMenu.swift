//
//  SlashMenu.swift
//  Shellac
//
//  Created on 2026-12-11.
//  Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// What the person is typing in a chat box, and the slash commands that fit it. When the text
/// goes to a shell, the list holds the names that Tab found. It is an object and not view
/// state, so that a key press always reads the text as it is now.
@MainActor
final class ChatComposer: ObservableObject {
    /// One row of the pop-up list.
    struct Suggestion: Identifiable, Equatable {
        let id: String
        let title: String
        let hint: String
        let detail: String
        /// What the chat box holds after this row is picked.
        let fill: String
        /// True when picking the row sends it. False when the person still has to type
        /// something after it.
        let runs: Bool
        /// Where the caret goes after the row is put in the box, in UTF-16 units. Nil for the end.
        var caret: Int?
    }

    @Published var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            // An edit of a recalled message makes it a new draft.
            if let at = recalling, !history.indices.contains(at) || history[at] != draft { recalling = nil }
            refresh()
        }
    }
    /// The pictures waiting to be sent with the message.
    @Published var attachments: [ChatAttachment] = []
    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var selected = 0

    /// What the person sent before, oldest first. The Up and Down arrows go through it.
    var history: [String] = []
    /// The place in `history` that the box shows, while the person goes through it.
    private var recalling: Int?
    /// What the box held when the person started to go through the history.
    private var held = ""
    /// Messages sent from this box. The conversation loses its old messages on `/clear`, and
    /// these stay.
    private var sent: [String] = []

    /// Reads where the caret is in the box, in UTF-16 units. The view that owns the box sets it.
    var caret: (() -> Int?)?
    /// Shows a text in the box with the caret at a place, in UTF-16 units, or at the end. The
    /// view that owns the box sets it.
    var show: ((String, Int?) -> Void)?
    /// True while the text goes to a shell that waits for a command.
    var atShell: () -> Bool = { false }

    /// The most names the list shows. A longer list is no help on a small screen.
    private static let mostNames = 100
    /// True while the machine looks for names.
    private var completing = false

    private var commands = ClaudeCommands.merged(found: [])
    /// The text for which the person closed the list with Escape.
    private var closedFor: String?
    private var loadedAt: Date?
    private var loadedFolder: String?
    private var loading = false

    var isOpen: Bool { !suggestions.isEmpty }
    var current: Suggestion? { suggestions.indices.contains(selected) ? suggestions[selected] : nil }

    /// Every command the agent takes here: its own, and the command and skill files found on
    /// the machine.
    var allCommands: [SlashCommand] { commands }

    /// The command with this name, if it is a known one.
    func command(named name: String) -> SlashCommand? {
        commands.first { $0.name == name }
    }

    /// Works out the list for the text in the box. While the name is typed the list holds
    /// commands. After the name, it holds the command's values, when it has a fixed set. In
    /// the middle of a message, it holds the skills that fit the word at the caret.
    ///
    /// In a shell, a slash starts a path. The list then holds what Tab found, and closes when
    /// the text changes.
    private func refresh() {
        var rows: [Suggestion] = []
        // A recalled command is shown as it was sent, with no list over it.
        if atShell() {
            rows = []
        } else if draft.hasPrefix("/"), draft != closedFor, recalling == nil {
            let body = draft.dropFirst()
            if !body.contains(where: \.isWhitespace) {
                rows = ClaudeCommands.matches(String(body), in: commands).map { command in
                    let takesMore = !command.argumentHint.isEmpty || !command.choices.isEmpty
                    return Suggestion(id: command.name, title: "/" + command.name, hint: command.argumentHint, detail: command.description, fill: "/" + command.name + (takesMore ? " " : ""), runs: !takesMore)
                }
            } else if let space = body.firstIndex(of: " "), let command = command(named: String(body[..<space])) {
                let typed = body[body.index(after: space)...].lowercased()
                if !typed.contains(where: \.isWhitespace) {
                    rows = command.choices.filter { $0.hasPrefix(typed) }.map {
                        Suggestion(id: $0, title: $0, hint: "", detail: "", fill: "/\(command.name) \($0)", runs: true)
                    }
                }
            }
        } else if draft != closedFor, recalling == nil, let token = ClaudeCommands.skillToken(in: draft, caret: caret?() ?? draft.utf16.count) {
            // The agent's own commands only work at the start of a message. Skills work anywhere.
            rows = ClaudeCommands.matches(token.typed, in: commands.filter { $0.source != .builtIn }).map { command in
                let filled = token.filled(with: command.name)
                return Suggestion(id: command.name, title: "/" + command.name, hint: "", detail: command.description, fill: filled.text, runs: false, caret: filled.caret)
            }
        }
        if draft != closedFor { closedFor = nil }
        if rows != suggestions {
            suggestions = rows
            selected = 0
        }
    }

    /// Moves the marked row up or down, and goes round at the ends.
    func move(_ by: Int) {
        guard !suggestions.isEmpty else { return }
        selected = (selected + by + suggestions.count) % suggestions.count
    }

    /// Puts a text in the box with the caret at a place, or at the end.
    func put(_ text: String, caret: Int? = nil) {
        draft = text
        show?(text, caret)
    }

    /// Completes the word at the caret, as Tab does in a shell. One name that fits goes in the
    /// box. With more, the box gets the start they share, and the list shows them. Tab with the
    /// list open takes the marked name. False when no name fits.
    func completeWord(session: MachineSession?, shell: String, folder: String?) async throws -> Bool {
        if let row = current {
            put(row.fill, caret: row.caret)
            return true
        }
        guard !completing else { return true }
        let line = draft
        let at = caret?() ?? line.utf16.count
        guard let word = ShellCompletion.word(in: line, caret: at) else { return false }
        guard let session else { throw SessionError.notConnected }
        completing = true
        defer { completing = false }
        let names = try await ShellCompletion.names(for: word, folder: folder, shell: shell, session: session)
        // The person typed on while the machine looked, so the names are for an old word.
        guard draft == line, (caret?() ?? at) == at else { return true }
        guard let first = names.first else { return false }
        guard names.count > 1 else {
            let filled = word.filled(with: first)
            put(filled.text, caret: filled.caret)
            return true
        }
        let filled = word.filled(withStartOf: names)
        put(filled.text, caret: filled.caret)
        suggestions = names.prefix(Self.mostNames).map { name in
            let row = word.filled(with: name)
            return Suggestion(id: name.name, title: name.name + (name.isDirectory ? "/" : ""), hint: "", detail: "", fill: row.text, runs: false, caret: row.caret)
        }
        selected = 0
        return true
    }

    /// Notes a message that was sent, so that the arrows can bring it back.
    func remember(_ text: String) {
        if sent.last != text { sent.append(text) }
    }

    /// Sets the history from the conversation's messages, with the messages sent from this
    /// box that the conversation no longer holds put first.
    func setHistory(fromConversation shown: [String]) {
        var all = sent.filter { !shown.contains($0) } + shown
        // The same message sent twice in a row is one step, as in a shell.
        all = all.enumerated().filter { $0.offset == 0 || all[$0.offset - 1] != $0.element }.map(\.element)
        if all != history, recalling == nil { history = all }
    }

    /// Shows an older (`-1`) or newer (`1`) message in the box. With the arrow keys, going
    /// through the history starts only from an empty box, so the arrows still move the caret
    /// in a draft. `overDraft` is for a control with no other use: it starts from a draft too,
    /// and holds the draft. Going past the newest message gives the box back as it was.
    /// False when the key is not used.
    func recall(_ by: Int, overDraft: Bool = false) -> Bool {
        guard let at = recalling else {
            guard by < 0, overDraft || draft.isEmpty, let last = history.indices.last else { return false }
            held = draft
            recalling = last
            draft = history[last]
            return true
        }
        let next = at + by
        if next < 0 { return true }
        if next >= history.count {
            recalling = nil
            draft = held
            held = ""
        } else {
            recalling = next
            draft = history[next]
        }
        return true
    }

    /// Closes the list until the text changes.
    func dismiss() {
        closedFor = draft
        refresh()
    }

    /// Reads the command and skill files of the machine the agent runs on. They change
    /// seldom, so a list that is less than a minute old is kept.
    func load(session: MachineSession?, folder: String?) async {
        guard let session, !loading else { return }
        if let loadedAt, loadedFolder == folder, Date().timeIntervalSince(loadedAt) < 60 { return }
        loading = true
        defer { loading = false }
        guard let result = try? await session.exec(line: ClaudeCommands.script(cwd: folder), timeout: 20) else { return }
        commands = ClaudeCommands.merged(found: ClaudeCommands.parse(result.stdoutText))
        loadedAt = Date()
        loadedFolder = folder
        refresh()
    }
}

/// The list of slash commands, or of the names that Tab found, that shows above the chat box.
struct SlashMenu: View {
    @Environment(\.theme) private var theme
    @ObservedObject var composer: ChatComposer
    /// Called when the person clicks a row.
    let pick: (ChatComposer.Suggestion) -> Void

    private static let rowHeight: CGFloat = 30
    private static let maxRows = 8

    /// How tall the list is for a number of rows. The chat box uses this to put the list
    /// above itself.
    static func height(rows: Int) -> CGFloat {
        CGFloat(min(rows, maxRows)) * rowHeight + 8
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(composer.suggestions.enumerated()), id: \.element.id) { index, row in
                        rowView(row, marked: index == composer.selected)
                            .id(row.id)
                            .onTapGesture { pick(row) }
                    }
                }
                .padding(4)
            }
            .frame(height: Self.height(rows: composer.suggestions.count))
            .onChange(of: composer.selected) { _, _ in
                if let id = composer.current?.id { proxy.scrollTo(id) }
            }
        }
        .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }

    /// One row: the command, what to type after it, and what it does.
    private func rowView(_ row: ChatComposer.Suggestion, marked: Bool) -> some View {
        HStack(spacing: 8) {
            Text(row.title)
                .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .lineLimit(1)
                .layoutPriority(2)
            if !row.hint.isEmpty {
                Text(row.hint)
                    .font(.system(size: theme.metrics.uiFontSize - 1))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            Text(row.detail)
                .font(.system(size: theme.metrics.uiFontSize - 1))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .background(SwiftUI.Color(theme.interface.selection).opacity(marked ? 1 : 0), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
        .contentShape(Rectangle())
    }
}
