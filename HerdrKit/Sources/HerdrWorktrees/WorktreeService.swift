//
// WorktreeService.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrProtocol
import HerdrSession

/// A git command on the machine failed; `message` is git's own explanation.
public struct WorktreeError: Error, LocalizedError, Equatable {
    public var message: String

    /// Wraps git's message.
    public init(_ message: String) { self.message = message }

    public var errorDescription: String? { message }
}

/// A worktree that was just created.
public struct CreatedWorktree: Equatable, Sendable {
    public var repoRoot: String
    public var branch: String
    public var path: String
}

/// Runs the git commands for worktrees on a machine, through its Core. Git runs where the
/// code is, so this works the same for this Mac and for a remote machine.
@MainActor
public struct WorktreeService {
    public let session: MachineSession

    /// Binds the service to a machine.
    public init(session: MachineSession) { self.session = session }

    /// Where worktree checkouts go, relative to the machine's home folder.
    public static let directory = ".herdr-plus/worktrees"

    /// Turns a branch name into a folder name: slashes and anything unusual become dashes.
    public nonisolated static func slug(_ branch: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        let mapped = String(branch.map { allowed.contains($0) ? $0 : "-" })
        let trimmed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return trimmed.isEmpty ? "worktree" : trimmed
    }

    /// True when a branch name is one git will accept and that is safe to pass as an argument.
    public nonisolated static func isValidBranch(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("-"), !name.hasSuffix("/"), !name.hasSuffix(".lock") else { return false }
        let banned = [" ", "~", "^", ":", "?", "*", "[", "\\", "..", "@{", "//"]
        return !banned.contains(where: name.contains) && name.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 }
    }

    /// Runs git with exact arguments (no shell) and returns its output, or throws git's error.
    private func git(_ args: [String], cwd: String) async throws -> String {
        let result = try await session.exec(argv: ["git"] + args, cwd: cwd, timeout: 120)
        guard result.succeeded else {
            let text = result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            throw WorktreeError(text.isEmpty ? "git \(args.first ?? "") failed" : text)
        }
        return result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The main checkout that owns the folder, or nil when the folder is not in a git
    /// repository. For a folder inside a worktree this is still the main checkout, so a
    /// worktree made from a worktree lands beside its siblings.
    public func repoRoot(for folder: String) async -> String? {
        guard let common = try? await git(["rev-parse", "--path-format=absolute", "--git-common-dir"], cwd: folder), !common.isEmpty else {
            return nil
        }
        // The common dir is `<main checkout>/.git`; a bare repository has no checkout to use.
        guard (common as NSString).lastPathComponent == ".git" else { return nil }
        return (common as NSString).deletingLastPathComponent
    }

    /// The local branch names of a repository, for the branch picker.
    public func branches(repoRoot: String) async throws -> [String] {
        try await git(["for-each-ref", "--format=%(refname:short)", "refs/heads"], cwd: repoRoot)
            .split(separator: "\n").map(String.init)
    }

    /// The branch currently checked out in a folder.
    public func currentBranch(in folder: String) async -> String? {
        try? await git(["rev-parse", "--abbrev-ref", "HEAD"], cwd: folder)
    }

    /// The machine's home folder, which worktree paths are built from.
    private func homeDirectory() async throws -> String {
        let result = try await session.exec(line: "printf %s \"$HOME\"")
        let home = result.stdoutText
        guard result.succeeded, home.hasPrefix("/") else { throw WorktreeError("Could not find the home folder on this machine.") }
        return home
    }

    /// Creates a worktree at `~/.herdr-plus/worktrees/<repo>/<branch-slug>`. An existing local
    /// branch is checked out; otherwise the branch is created from `base`, or from HEAD.
    public func create(repoRoot: String, branch: String, base: String?) async throws -> CreatedWorktree {
        guard Self.isValidBranch(branch) else { throw WorktreeError("\"\(branch)\" is not a valid branch name.") }
        if let base, !base.isEmpty, !Self.isValidBranch(base) { throw WorktreeError("\"\(base)\" is not a valid base.") }

        let home = try await homeDirectory()
        let repoName = (repoRoot as NSString).lastPathComponent
        let parent = "\(home)/\(Self.directory)/\(repoName)"
        let path = "\(parent)/\(Self.slug(branch))"

        let made = try await session.exec(argv: ["mkdir", "-p", parent])
        guard made.succeeded else { throw WorktreeError(made.stderrText) }

        let exists = try await session.exec(argv: ["git", "show-ref", "--verify", "--quiet", "refs/heads/\(branch)"], cwd: repoRoot)
        if exists.succeeded {
            _ = try await git(["worktree", "add", path, branch], cwd: repoRoot)
        } else {
            var args = ["worktree", "add", "-b", branch, path]
            if let base, !base.isEmpty { args.append(base) }
            _ = try await git(args, cwd: repoRoot)
        }
        return CreatedWorktree(repoRoot: repoRoot, branch: branch, path: path)
    }

    /// True when the worktree has changes that removing it would throw away.
    public func hasUncommittedChanges(path: String) async -> Bool {
        guard let status = try? await git(["status", "--porcelain"], cwd: path) else { return false }
        return !status.isEmpty
    }

    /// Removes a worktree's checkout. The branch is never deleted. Without `force`, git
    /// refuses when there are uncommitted changes.
    public func remove(repoRoot: String, path: String, force: Bool) async throws {
        var args = ["worktree", "remove"]
        if force { args.append("--force") }
        args.append(path)
        _ = try await git(args, cwd: repoRoot)
    }
}
