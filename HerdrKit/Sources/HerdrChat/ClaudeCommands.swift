//
//  ClaudeCommands.swift
//  Herdr Plus
//
//  Created on 2026-12-11.
//  Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// One slash command the agent accepts, such as `/clear`.
public struct SlashCommand: Identifiable, Equatable, Sendable {
    /// Where a command comes from.
    public enum Source: String, Sendable {
        /// Part of the agent program.
        case builtIn
        /// A command or skill file in the person's home folder.
        case user
        /// A command or skill file in the project the agent works in.
        case project
        /// From an installed plugin.
        case plugin
    }

    /// The name without the slash.
    public var name: String
    public var description: String
    /// What to type after the name, such as `[model]`. Empty when the command takes nothing.
    public var argumentHint: String
    public var source: Source
    /// The values the command accepts, when there is a short fixed list of them.
    public var choices: [String]
    /// True when the command, run with nothing after it, opens a screen in the terminal that
    /// the person must use there.
    public var opensScreen: Bool

    public var id: String { name }

    /// Describes a command.
    public init(_ name: String, _ description: String, hint: String = "", source: Source = .builtIn, choices: [String] = [], opensScreen: Bool = false) {
        self.name = name
        self.description = description
        self.argumentHint = hint
        self.source = source
        self.choices = choices
        self.opensScreen = opensScreen
    }
}

/// A skill name that is being typed in the middle of a message, such as the `/tl` in
/// "give me the /tl".
public struct SkillToken: Equatable, Sendable {
    /// What is typed after the slash so far.
    public var typed: String
    /// The message before the slash.
    public var head: String
    /// The message after the caret.
    public var tail: String

    /// The message with the typed part replaced by a skill's whole name, and where the caret
    /// goes after it, in UTF-16 units. One space follows the name.
    public func filled(with name: String) -> (text: String, caret: Int) {
        let start = head + "/" + name
        let gap = tail.first?.isWhitespace == true ? "" : " "
        return (start + gap + tail, (start + " ").utf16.count)
    }
}

/// The slash commands of Claude Code: the ones in the program, and the command and skill
/// files found on the machine.
public enum ClaudeCommands {
    /// The commands that are part of the program. The program gives no way to ask for this
    /// list, so it is kept here. A command that is missing here still runs when typed.
    public static let builtIn: [SlashCommand] = [
        SlashCommand("add-dir", "Add another working folder", hint: "<path>"),
        SlashCommand("agents", "Manage subagents", opensScreen: true),
        SlashCommand("clear", "Start a new conversation"),
        SlashCommand("compact", "Make the conversation shorter and keep a summary", hint: "[instructions]"),
        SlashCommand("config", "Open settings", opensScreen: true),
        SlashCommand("context", "Show what fills the context window"),
        SlashCommand("copy", "Copy the last answer", opensScreen: true),
        SlashCommand("cost", "Show what this session has used"),
        SlashCommand("doctor", "Check the installation", opensScreen: true),
        SlashCommand("exit", "Quit Claude Code"),
        SlashCommand("export", "Save the conversation to a file or the clipboard", hint: "[file]", opensScreen: true),
        SlashCommand("fast", "Turn fast mode on or off", hint: "[on|off]", choices: ["on", "off"]),
        SlashCommand("feedback", "Send feedback about Claude Code", hint: "[report]", opensScreen: true),
        SlashCommand("help", "Show help", opensScreen: true),
        SlashCommand("hooks", "Manage hooks", opensScreen: true),
        SlashCommand("ide", "Connect to an editor", opensScreen: true),
        SlashCommand("init", "Write a CLAUDE.md for this project"),
        SlashCommand("install-github-app", "Set up Claude for a GitHub repository", opensScreen: true),
        SlashCommand("login", "Sign in", opensScreen: true),
        SlashCommand("logout", "Sign out"),
        SlashCommand("mcp", "Manage MCP servers", opensScreen: true),
        SlashCommand("memory", "Edit memory files", opensScreen: true),
        SlashCommand("model", "Change the model", hint: "[model]", choices: ["default", "fable", "opus", "sonnet", "haiku"], opensScreen: true),
        SlashCommand("output-style", "Change the output style", hint: "[style]", opensScreen: true),
        SlashCommand("permissions", "Manage what tools may do", opensScreen: true),
        SlashCommand("plugin", "Manage plugins", opensScreen: true),
        SlashCommand("pr-comments", "Get the comments of a pull request"),
        SlashCommand("release-notes", "Show what is new"),
        SlashCommand("rename", "Name this conversation", hint: "<name>"),
        SlashCommand("resume", "Go back to an earlier conversation", hint: "[conversation]", opensScreen: true),
        SlashCommand("review", "Review a pull request", hint: "[number]"),
        SlashCommand("rewind", "Go back to an earlier point", opensScreen: true),
        SlashCommand("security-review", "Review the changes for security problems"),
        SlashCommand("skills", "List the skills", opensScreen: true),
        SlashCommand("status", "Show version, model and account", opensScreen: true),
        SlashCommand("statusline", "Set up the status line"),
        SlashCommand("tasks", "Show background tasks", opensScreen: true),
        SlashCommand("terminal-setup", "Set up the keys of the terminal"),
        SlashCommand("theme", "Change the colors", opensScreen: true),
        SlashCommand("todos", "Show the to-do list"),
        SlashCommand("usage", "Show plan limits", opensScreen: true),
        SlashCommand("vim", "Turn Vim keys on or off"),
    ]

    /// The shell line that lists the command and skill files on a machine. For each file it
    /// prints a line that starts with `HPCMD`, then the top of the file, where its name and
    /// description are. An empty line follows each file, because a file whose last line
    /// has no line end would join the next `HPCMD` line. `cwd` is the folder the agent works in; project files are looked for
    /// there and in the folders above it.
    public static func script(cwd: String?) -> String {
        let folder = (cwd ?? "").replacingOccurrences(of: "'", with: "'\\''")
        return """
        p() { find -L "$1/" -maxdepth "$2" -type f \\( -path '*/commands/*.md' -o -path '*/skills/*/SKILL.md' \\) 2>/dev/null | head -300 | \
        while IFS= read -r f; do printf 'HPCMD\\t%s\\t%s\\n' "$3" "$f"; sed -n '1,20p' "$f" | cut -c1-400; echo; done; }; \
        p "$HOME/.claude/commands" 3 user; p "$HOME/.claude/skills" 2 user; \
        sed -n 's/.*"installPath" *: *"\\([^"]*\\)".*/\\1/p' "$HOME/.claude/plugins/installed_plugins.json" 2>/dev/null | head -60 | \
        while IFS= read -r d; do p "$d" 3 plugin; done; \
        d='\(folder)'; i=0; \
        while [ -n "$d" ] && [ "$d" != "/" ] && [ "$d" != "." ] && [ "$d" != "$HOME" ] && [ $i -lt 12 ]; do \
        p "$d/.claude/commands" 3 project; p "$d/.claude/skills" 2 project; d=$(dirname "$d"); i=$((i+1)); done; exit 0
        """
    }

    /// Reads what the shell line printed.
    public static func parse(_ output: String) -> [SlashCommand] {
        var found: [SlashCommand] = []
        var kind = "", path = ""
        var head: [Substring] = []

        /// Turns the file collected so far into a command.
        func flush() {
            defer { head = [] }
            guard !path.isEmpty, let command = command(kind: kind, path: path, head: head) else { return }
            found.append(command)
        }

        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("HPCMD\t") {
                flush()
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                kind = parts.count > 1 ? String(parts[1]) : ""
                path = parts.count > 2 ? String(parts[2]) : ""
            } else {
                head.append(line)
            }
        }
        flush()
        return found
    }

    /// Makes a command from one file: its place gives the name, and the block at the top of
    /// the file gives the description.
    static func command(kind: String, path: String, head: [Substring]) -> SlashCommand? {
        let parts = path.split(separator: "/").map(String.init)
        guard let file = parts.last else { return nil }
        let isSkill = file == "SKILL.md"
        var fields: [String: String] = [:]
        var firstText = ""
        if head.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var key: String?
            for line in head.dropFirst() {
                let text = line.trimmingCharacters(in: .whitespaces)
                if text == "---" { break }
                if !line.hasPrefix(" "), let colon = text.firstIndex(of: ":") {
                    let name = String(text[..<colon])
                    var value = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    // A value can be put on the lines below its name.
                    if [">", "|", ">-", "|-"].contains(value) { value = "" }
                    fields[name] = unquoted(value)
                    key = name
                } else if let key, !text.isEmpty {
                    fields[key] = [fields[key] ?? "", text].filter { !$0.isEmpty }.joined(separator: " ")
                }
            }
        } else {
            firstText = head.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("<!--") } ?? ""
            while firstText.hasPrefix("#") { firstText.removeFirst() }
            firstText = firstText.trimmingCharacters(in: .whitespaces)
        }
        guard fields["user-invocable"] != "false" else { return nil }

        var name = isSkill ? (parts.count > 1 ? parts[parts.count - 2] : "") : String(file.dropLast(3))
        if isSkill, let given = fields["name"], !given.isEmpty { name = given }
        // A plugin's commands are reached through the plugin's name.
        if kind == "plugin", let cache = parts.lastIndex(of: "cache"), parts.count > cache + 2 {
            name = parts[cache + 2] + ":" + name
        }
        guard !name.isEmpty, !name.contains(" ") else { return nil }
        var description = fields["description"] ?? firstText
        if description.count > 160 { description = String(description.prefix(159)) + "…" }
        let source = SlashCommand.Source(rawValue: kind) ?? .user
        return SlashCommand(name, description, hint: fields["argument-hint"] ?? "", source: source)
    }

    /// Takes the quotes off a value.
    private static func unquoted(_ value: String) -> String {
        guard let first = value.first, first == "\"" || first == "'" else { return value }
        // A long value is cut before its closing quote, so the quote at the end can be missing.
        return String(value.count >= 2 && value.last == first ? value.dropFirst().dropLast() : value.dropFirst())
    }

    /// The whole list for a machine: the program's own commands and the files found, in
    /// name order. The first of two commands with one name wins, as in the program.
    public static func merged(found: [SlashCommand]) -> [SlashCommand] {
        var seen = Set<String>()
        return (builtIn + found).filter { seen.insert($0.name).inserted }.sorted { $0.name < $1.name }
    }

    /// The skill name at the caret, when the caret is at the end of a word that starts with a
    /// slash and is not the first word. `caret` is in UTF-16 units, as a text view gives it.
    /// A message that starts with a slash is a command and is not looked at here. A word with
    /// a second slash is a path.
    public static func skillToken(in draft: String, caret: Int) -> SkillToken? {
        let units = draft.utf16
        guard !draft.hasPrefix("/"), caret >= 0, caret <= units.count,
              let at = String.Index(units.index(units.startIndex, offsetBy: caret), within: draft) else { return nil }
        let before = draft[..<at]
        guard let gap = before.lastIndex(where: \.isWhitespace) else { return nil }
        let start = before.index(after: gap)
        guard start < at, before[start] == "/", at == draft.endIndex || draft[at].isWhitespace else { return nil }
        let typed = String(before[before.index(after: start)...])
        guard !typed.contains("/") else { return nil }
        return SkillToken(typed: typed, head: String(draft[..<start]), tail: String(draft[at...]))
    }

    /// The commands that fit what the person typed after the slash. Names that start with it
    /// come first, then names that hold it, then names that hold its letters in order.
    public static func matches(_ typed: String, in commands: [SlashCommand]) -> [SlashCommand] {
        let query = typed.lowercased()
        guard !query.isEmpty else { return commands }
        var starts: [SlashCommand] = [], holds: [SlashCommand] = [], loose: [SlashCommand] = []
        for command in commands {
            let name = command.name.lowercased()
            // A plugin command is also found by the part after the plugin's name.
            let short = name.split(separator: ":").last.map(String.init) ?? name
            if name.hasPrefix(query) || short.hasPrefix(query) {
                starts.append(command)
            } else if name.contains(query) {
                holds.append(command)
            } else if hasInOrder(query, in: name) {
                loose.append(command)
            }
        }
        return starts + holds + loose
    }

    /// True when every letter of `query` is in `name`, in the same order.
    private static func hasInOrder(_ query: String, in name: String) -> Bool {
        var rest = name[...]
        for letter in query {
            guard let at = rest.firstIndex(of: letter) else { return false }
            rest = rest[rest.index(after: at)...]
        }
        return true
    }
}
