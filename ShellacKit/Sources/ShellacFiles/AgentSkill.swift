//
// AgentSkill.swift
// Shellac
//
// Created on 2026-12-26.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacProtocol
import ShellacSession
import ShellacTransport

/// The skill that tells an agent what Shellac can do for it, such as show answer buttons. The
/// app carries a copy and puts it on a machine when the person says yes.
public struct AgentSkill: Equatable, Sendable {
    /// One file of the skill.
    public struct File: Equatable, Sendable {
        public var name: String
        public var text: String
    }

    /// How the skill stands on one machine.
    public enum State: Equatable, Sendable {
        /// Claude Code was never used on the machine, so there is nothing to add the skill to.
        case noAgent
        case missing
        case outdated(String)
        /// Installed, in this version or a newer one.
        case current(String)

        /// True when the app can put its own copy on the machine to better things.
        public var needsInstall: Bool {
            switch self {
            case .missing, .outdated: return true
            case .noAgent, .current: return false
            }
        }
    }

    /// The file that describes the skill and holds its version.
    static let mainFile = "SKILL.md"

    /// The file that Claude Code reads in every session. It goes in the rules folder and not with
    /// the skill, because Claude Code leaves out skill descriptions when there are many skills,
    /// and an agent that does not see the description never uses the skill.
    static let ruleFile = "rule.md"
    /// Where the rule goes, under the home folder.
    static let rulePath = ".claude/rules/shellac.md"
    /// The words that mark a rule as ours, so that a person's own file is never replaced.
    static let ruleMark = "Installed by Shellac"

    public var version: String
    /// The files, with the one that holds the version last. An install that stops half way then
    /// still shows as an old version, and is offered again.
    public var files: [File]

    /// Reads the skill from a folder. Nil when the folder does not hold a skill with a version.
    public init?(folder: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        let files = names.filter { !$0.hasPrefix(".") }.sorted { ($0 == Self.mainFile ? 1 : 0, $0) < ($1 == Self.mainFile ? 1 : 0, $1) }
            .compactMap { name in
                (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)).map { File(name: name, text: $0) }
            }
        guard let main = files.last, main.name == Self.mainFile, let version = Self.version(in: main.text) else { return nil }
        self.version = version
        self.files = files
    }

    /// The version in the block at the top of a skill's main file, or nil when it has none.
    public static func version(in text: String) -> String? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first == "---" else { return nil }
        for line in lines.dropFirst() {
            if line == "---" { return nil }
            guard line.hasPrefix("version:") else { continue }
            let value = line.dropFirst("version:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// Works out how the skill stands from what `checkLine` printed.
    func state(from output: String) -> State {
        guard output.hasPrefix("agent\n") else { return .noAgent }
        let text = String(output.dropFirst("agent\n".count))
        if text.isEmpty { return .missing }
        // A copy with no version is from before the skill had one.
        let installed = Self.version(in: text) ?? "0"
        return CoreInstaller.isOlder(installed, than: version) ? .outdated(installed) : .current(installed)
    }

    /// Asks a machine if it has Claude Code, and which version of the skill. A skill without its
    /// rule counts as missing: that is how it arrives on a machine that shares only its skills
    /// folder with another. `home` is another home folder to look in, for tests.
    @MainActor
    public func check(on session: MachineSession, home: String? = nil) async throws -> State {
        let line = "h=\(Self.homeWord(home)); [ -d \"$h/.claude\" ] || exit 0; echo agent; [ -f \"$h/\(Self.rulePath)\" ] && cat \"$h/.claude/skills/shellac/\(Self.mainFile)\" 2>/dev/null; exit 0"
        let result = try await session.exec(argv: ["/bin/sh", "-c", line], timeout: 15)
        guard result.succeeded else { throw AgentSkillError(result.stderrText) }
        return state(from: result.stdoutText)
    }

    /// Writes the skill's files and its rule on a machine, over an older copy, and returns how it
    /// stands.
    @MainActor
    public func install(on session: MachineSession, home: String? = nil) async throws -> State {
        let line = """
        h=\(Self.homeWord(home)); d="$h/.claude/skills/shellac"; r="$h/\(Self.rulePath)"
        if [ -f "$r" ] && ! grep -q "\(Self.ruleMark)" "$r"; then echo "~/\(Self.rulePath) is not from Shellac, so it was not replaced." >&2; exit 1; fi
        mkdir -p "$d" "${r%/*}" || exit 1
        while [ $# -gt 1 ]; do
          case "$1" in \(Self.ruleFile)) f=$r;; *) f=$d/$1;; esac
          printf '%s' "$2" > "$f" || exit 1; shift 2
        done
        """
        let result = try await session.exec(argv: ["/bin/sh", "-c", line, "sh"] + files.flatMap { [$0.name, $0.text] }, timeout: 30)
        guard result.succeeded else { throw AgentSkillError(result.stderrText) }
        return try await check(on: session, home: home)
    }

    /// The home folder as a word of a shell line.
    private static func homeWord(_ home: String?) -> String { home.map(FileBrowser.quoted) ?? "\"$HOME\"" }
}

/// Why the skill could not be read or written on a machine.
public struct AgentSkillError: Error, LocalizedError, Equatable {
    public let message: String

    /// Keeps the last line the machine wrote, which is the one that says what went wrong.
    init(_ output: String) {
        message = output.split(separator: "\n").last.map(String.init) ?? "The machine did not answer."
    }

    public var errorDescription: String? { message }
}
