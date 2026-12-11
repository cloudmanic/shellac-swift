//
// GitProbe.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrSession

/// Where a folder's git checkout stands: its branch, and how far it is from the branch it
/// follows on the server.
public struct GitStatus: Equatable, Sendable {
    /// The branch name, or a short commit id when no branch is checked out.
    public var branch: String
    /// Commits here that the server does not have yet.
    public var ahead: Int
    /// Commits on the server that are not here yet, as of the last fetch.
    public var behind: Int

    /// Describes a checkout.
    public init(branch: String, ahead: Int = 0, behind: Int = 0) {
        self.branch = branch
        self.ahead = ahead
        self.behind = behind
    }
}

/// Reads the git state of folders on a machine. It only reads: it never fetches, so it
/// asks for no password and changes nothing in the checkout.
public enum GitProbe {
    /// The shell lines that print one `HPGIT` line for each folder that is in a git
    /// checkout: the folder as asked, the branch, then the ahead and behind counts. A
    /// folder that is not in a checkout prints nothing.
    public static func script(folders: [String]) -> String {
        var lines = [
            "g() { b=$(git -C \"$1\" symbolic-ref --quiet --short HEAD 2>/dev/null) || b=$(git -C \"$1\" rev-parse --short HEAD 2>/dev/null) || return 0",
            "c=$(git -C \"$1\" rev-list --left-right --count 'HEAD...@{upstream}' 2>/dev/null) || c='0 0'",
            "set -- \"$2\" $c; printf 'HPGIT\\t%s\\t%s\\t%s\\t%s\\n' \"$1\" \"$b\" \"${2:-0}\" \"${3:-0}\"; }",
        ]
        for folder in folders { lines.append("g \(FileBrowser.shellWord(folder)) \(FileBrowser.quoted(folder))") }
        lines.append("exit 0")
        return lines.joined(separator: "\n")
    }

    /// Reads what the script printed, by folder.
    public static func parse(_ output: String) -> [String: GitStatus] {
        var found: [String: GitStatus] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 5, parts[0] == "HPGIT", !parts[2].isEmpty else { continue }
            found[parts[1]] = GitStatus(branch: parts[2], ahead: Int(parts[3]) ?? 0, behind: Int(parts[4]) ?? 0)
        }
        return found
    }

    /// Reads the git state of folders on a machine. A machine that cannot be asked gives nil,
    /// so the caller keeps what it knew.
    @MainActor
    public static func read(folders: [String], session: MachineSession) async -> [String: GitStatus]? {
        guard !folders.isEmpty, let result = try? await session.exec(line: script(folders: folders), timeout: 20) else { return nil }
        return parse(result.stdoutText)
    }
}
