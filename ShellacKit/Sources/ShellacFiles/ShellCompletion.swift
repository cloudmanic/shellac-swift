//
// ShellCompletion.swift
// Shellac
//
// Created on 2026-12-29.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacProtocol
import ShellacSession

/// The word of a command line that Tab completes, and the line around it.
public struct ShellWord: Equatable, Sendable {
    /// What the word can be.
    public enum Kind: Equatable, Sendable {
        case command, folder, file
    }

    /// The word as the shell reads it, without its quotes and backslashes. A leading `~/` is
    /// in `head`.
    public var text: String
    public var kind: Kind
    /// True when the word starts at the home folder.
    public var fromHome: Bool
    /// The quote that is still open at the caret.
    public var quote: Character?
    /// The line before the word.
    public var head: String
    /// The line after the caret.
    public var tail: String

    /// The folders of the word, up to and with the last slash.
    var folders: String { text.lastIndex(of: "/").map { String(text[...$0]) } ?? "" }

    /// The part of the word after the last slash. This is the part that is completed.
    var name: String { text.lastIndex(of: "/").map { String(text[text.index(after: $0)...]) } ?? text }

    /// The line with this name in place of the word, and where the caret goes, in UTF-16 units.
    /// A folder ends with a slash, so that the next Tab goes into it. Another name ends with a
    /// space, so that the next word can follow.
    public func filled(with entry: FileEntry) -> (text: String, caret: Int) {
        let gap = tail.first?.isWhitespace == true ? "" : " "
        let ending: String
        if entry.isDirectory {
            ending = "/"
        } else if let quote {
            // The closing quote can be there already, after the caret.
            ending = tail.first == quote ? "" : String(quote) + gap
        } else {
            ending = gap
        }
        return line(name: entry.name, ending: ending)
    }

    /// The line with as much of the word as all the names share. What is typed stays when the
    /// names share less, which happens when they differ in their capitals.
    public func filled(withStartOf entries: [FileEntry]) -> (text: String, caret: Int) {
        let shared = ShellCompletion.commonStart(entries.map(\.name))
        return line(name: shared.count < name.count ? name : shared, ending: "")
    }

    /// Puts a name in place of the word, written so that the shell reads it as one word.
    private func line(name: String, ending: String) -> (text: String, caret: Int) {
        let before = head + (quote.map(String.init) ?? "") + Self.escaped(folders + name, in: quote) + ending
        return (before + tail, before.utf16.count)
    }

    /// Text with a backslash before each character that the shell would not read as itself.
    static func escaped(_ text: String, in quote: Character?) -> String {
        switch quote {
        case "'": return text.replacingOccurrences(of: "'", with: "'\\''")
        case "\"": return text.map { "\"\\$`".contains($0) ? "\\\($0)" : String($0) }.joined()
        default:
            return text.map { character in
                let plain = !character.isASCII || character.isLetter || character.isNumber || "_./:@%+,=-".contains(character)
                return plain ? String(character) : "\\\(character)"
            }.joined()
        }
    }
}

/// What the person's own shell knows on a machine: where its programs are, and its aliases
/// and functions.
public struct ShellSetup: Equatable, Sendable {
    public var path: [String]
    public var names: [String]
}

/// Completes commands, files and folders in a command line that is typed outside the shell,
/// such as in a message box. Core runs each lookup on the machine, so it works the same on
/// this Mac and over SSH. Nothing in the typed line is ever run.
public enum ShellCompletion {
    /// The most names one lookup gives, so that one huge folder cannot stall the box.
    static let limit = 20000
    /// How long a shell's setup is kept before it is read again.
    private static let setupLife: TimeInterval = 600

    /// Commands that are part of the shell and have no file.
    private static let builtIn = [
        "alias", "bg", "cd", "command", "echo", "eval", "exec", "exit", "export", "fg", "history", "jobs", "kill", "popd", "printf",
        "pushd", "pwd", "read", "set", "source", "test", "time", "trap", "type", "ulimit", "umask", "unalias", "unset", "wait",
    ]
    /// Words that have a command after them.
    private static let beforeCommand: Set<String> = [
        "sudo", "env", "exec", "command", "builtin", "nohup", "nice", "time", "xargs", "watch",
        "if", "then", "elif", "else", "while", "until", "do", "!", "{",
    ]
    /// Commands whose values are names of commands.
    private static let aboutCommands: Set<String> = ["which", "where", "type", "man", "whatis"]
    /// Commands that take only folders.
    private static let aboutFolders: Set<String> = ["cd", "pushd", "rmdir"]

    // MARK: - The line

    /// The word at the caret, which is in UTF-16 units. Nil when the word holds a variable or a
    /// command to expand, because only the shell in the terminal knows its value.
    public static func word(in line: String, caret: Int) -> ShellWord? {
        let units = line.utf16
        guard caret >= 0, caret <= units.count,
              let at = String.Index(units.index(units.startIndex, offsetBy: caret), within: line) else { return nil }
        let before = line[..<at]
        var earlier: [String] = []
        var start: String.Index?
        var text = "", quote: Character?
        var expands = false, redirected = false

        /// Ends the word that is open, if there is one.
        func finish() {
            guard start != nil else { return }
            if redirected { redirected = false } else { earlier.append(text) }
            start = nil
            text = ""
            expands = false
        }

        var index = before.startIndex
        var last: Character?
        while index < before.endIndex {
            let character = before[index]
            let next = before.index(after: index)
            let following = next < before.endIndex ? before[next] : nil
            var step = next
            if let open = quote {
                if character == open {
                    quote = nil
                } else if open == "\"", character == "\\", let following, "\"\\$`".contains(following) {
                    text.append(following)
                    step = before.index(after: next)
                } else {
                    if open == "\"", character == "$" || character == "`" { expands = true }
                    text.append(character)
                }
            } else if character == "\\" {
                start = start ?? index
                if let following {
                    text.append(following)
                    step = before.index(after: next)
                }
            } else if character == "\"" || character == "'" {
                start = start ?? index
                quote = character
            } else if character.isNewline || ";|(`".contains(character) || (character == "&" && last != ">" && last != "<") {
                finish()
                earlier = []
                redirected = false
            } else if character == "<" || character == ">" {
                finish()
                redirected = true
            } else if character.isWhitespace {
                finish()
            } else {
                start = start ?? index
                if character == "$" { expands = true }
                text.append(character)
            }
            last = character
            index = step
        }
        guard !expands else { return nil }

        var wordStart = start ?? at
        var kind = redirected ? .file : kind(after: earlier)
        // The value of `--file=…` or `NAME=…` is completed as a file.
        if let label = before[wordStart...].range(of: #"^-{0,2}[A-Za-z_][A-Za-z0-9_-]*="#, options: .regularExpression) {
            text = String(text.dropFirst(before[label].count))
            wordStart = label.upperBound
            kind = .file
        }
        // The `~` stays outside the word, because the shell reads a quoted one as a plain name.
        let typed = before[wordStart...]
        let fromHome = typed == "~" || typed.hasPrefix("~/")
        var head = String(before[..<wordStart])
        if fromHome {
            text = String(text.dropFirst(2))
            head += "~/"
            // The word is a path now, so it is not looked up among the commands.
            if kind == .command { kind = .file }
        }
        return ShellWord(text: text, kind: kind, fromHome: fromHome, quote: quote, head: head, tail: String(line[at...]))
    }

    /// What a word can be, from the words of the same command before it.
    private static func kind(after earlier: [String]) -> ShellWord.Kind {
        var afterPrefix = false
        for word in earlier {
            if beforeCommand.contains(word) {
                afterPrefix = true
            } else if afterPrefix, word.hasPrefix("-") {
                continue
            } else if word.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil {
                continue
            } else if aboutCommands.contains(word) {
                return .command
            } else {
                return aboutFolders.contains(word) ? .folder : .file
            }
        }
        return .command
    }

    // MARK: - The names

    /// The names that fit what is typed. Names with the same capitals win. Without one, capitals
    /// do not count, because they are slow to type on a phone.
    static func fitting(_ typed: String, in names: [FileEntry]) -> [FileEntry] {
        let same = names.filter { $0.name.hasPrefix(typed) }
        let fits = same.isEmpty ? names.filter { $0.name.lowercased().hasPrefix(typed.lowercased()) } : same
        var seen = Set<String>()
        return fits.filter { seen.insert($0.name).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The longest start that all the names share.
    static func commonStart(_ names: [String]) -> String {
        guard var start = names.first else { return "" }
        for name in names.dropFirst() { start = String(zip(start, name).prefix { $0 == $1 }.map(\.0)) }
        return start
    }

    /// A shell pattern for names that start with some text, in capitals or not.
    static func pattern(_ text: String) -> String {
        text.map { character in
            guard character.isASCII, character.isLetter else { return FileBrowser.quoted(String(character)) }
            return "[\(character.lowercased())\(character.uppercased())]"
        }.joined() + "*"
    }

    /// The shell lines that print the names that fit a word. Each line is `d` for a folder or
    /// `f` for anything else, a tab, and the name. `path` holds the folders with the programs.
    static func script(for word: ShellWord, folder: String?, path: [String]) -> String {
        let say = "n=0; say() { printf '%s\\t%s\\n' \"$1\" \"${2##*/}\"; n=$((n+1)); [ $n -lt \(limit) ] || exit 0; }"
        if word.kind == .command, !word.text.contains("/") {
            let folders = path.filter { $0.hasPrefix("/") }.map(FileBrowser.quoted).joined(separator: " ")
            guard !folders.isEmpty else { return "exit 0" }
            return """
            \(say)
            for d in \(folders); do for f in "$d"/\(pattern(word.name)); do
            [ -f "$f" ] && [ -x "$f" ] && say f "$f"
            done; done; exit 0
            """
        }
        let wanted = switch word.kind {
        case .command: "[ -d \"$f\" ] || [ -x \"$f\" ]"
        case .folder: "[ -d \"$f\" ]"
        case .file: "[ -e \"$f\" ] || [ -L \"$f\" ]"
        }
        return """
        \(say)
        cd \(FileBrowser.shellWord(word.fromHome ? "~" : folder ?? "~")) 2>/dev/null || exit 0
        for f in \(FileBrowser.quoted(word.folders))\(pattern(word.name)); do
        case "${f##*/}" in .|..) continue;; esac
        \(wanted) || continue
        if [ -d "$f" ]; then say d "$f"; else say f "$f"; fi
        done; exit 0
        """
    }

    /// Reads what `script` printed.
    static func parse(_ output: String) -> [FileEntry] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            return parts.count == 2 ? FileEntry(name: String(parts[1]), isDirectory: parts[0] == "d") : nil
        }
    }

    /// The names that fit a word, in name order.
    @MainActor public static func names(for word: ShellWord, folder: String?, shell: String, session: MachineSession) async throws -> [FileEntry] {
        // This has only one ending, and the listing leaves it out.
        if word.name == ".." { return [FileEntry(name: "..", isDirectory: true)] }
        let isCommand = word.kind == .command && !word.text.contains("/")
        // Every command there is would be a list too long to use.
        if isCommand, word.text.isEmpty { return [] }
        let setup = isCommand ? try await setup(shell: shell, session: session) : nil
        let result = try await session.exec(line: script(for: word, folder: folder, path: setup?.path ?? []), timeout: 15)
        let own = setup.map { (builtIn + $0.names).map { FileEntry(name: $0, isDirectory: false) } } ?? []
        return fitting(word.name, in: own + parse(result.stdoutText))
    }

    // MARK: - The shell's setup

    /// The setups read so far, by machine and shell.
    @MainActor private static var setups: [String: (setup: ShellSetup, at: Date)] = [:]

    /// The shell lines that print what the person's shell knows. The shell starts as it does in
    /// a terminal, because its start files set the search path and the aliases. The lines before
    /// the marks are what those files print. Only names are printed, because an alias can hold
    /// a password.
    static func setupScript(shell: String) -> String {
        """
        printf 'HPCORE\\t%s\\n' "$PATH"
        s=\(FileBrowser.quoted(shell)); command -v "$s" >/dev/null 2>&1 || s=${SHELL:-/bin/sh}
        case "${s##*/}" in zsh) m='print -rl -- ${(k)functions}';; bash) m='compgen -A function';; *) m=:;; esac
        "$s" -ilc "echo HPNAMES; alias | sed -e 's/^alias //' -e 's/[= ].*//'; $m; echo HPPATH; env | sed -n 's/^PATH=//p'" </dev/null 2>/dev/null
        exit 0
        """
    }

    /// Reads what `setupScript` printed. When the shell did not start, the search path is the
    /// one Core has.
    static func parseSetup(_ output: String) -> ShellSetup {
        let lines = output.components(separatedBy: "\n")
        var path = lines.first { $0.hasPrefix("HPCORE\t") }.map { String($0.dropFirst(7)) } ?? ""
        var names: [String] = []
        if let from = lines.firstIndex(of: "HPNAMES") {
            let to = lines[from...].firstIndex(of: "HPPATH") ?? lines.endIndex
            // A name with a leading underscore is a helper of the shell's own completion.
            names = lines[(from + 1)..<to].filter { $0.range(of: #"^[A-Za-z0-9.][A-Za-z0-9._:+-]*$"#, options: .regularExpression) != nil }
            if to + 1 < lines.endIndex, !lines[to + 1].isEmpty { path = lines[to + 1] }
        }
        var seen = Set<String>()
        return ShellSetup(path: path.split(separator: ":").map(String.init).filter { seen.insert($0).inserted }, names: names)
    }

    /// What the person's shell knows on a machine. Reading it takes as long as opening a
    /// terminal does, so it is kept for a while.
    @discardableResult
    @MainActor public static func setup(shell: String, session: MachineSession) async throws -> ShellSetup {
        let key = "\(session.id)/\(shell)"
        if let known = setups[key], Date().timeIntervalSince(known.at) < setupLife { return known.setup }
        let setup = parseSetup(try await session.exec(line: setupScript(shell: shell), timeout: 8).stdoutText)
        setups[key] = (setup, Date())
        return setup
    }
}
