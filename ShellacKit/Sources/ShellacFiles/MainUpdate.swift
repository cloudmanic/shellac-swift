//
// MainUpdate.swift
// Shellac
//
// Created on 2026-12-21.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// How one checkout ended when every main branch was brought level with the server.
public enum MainUpdateResult: Equatable, Sendable {
    /// The branch is level with the server now: the commits brought in and the commits sent
    /// up. Both are 0 when it already was.
    case updated(pulled: Int, pushed: Int)
    /// Left alone on purpose, with the reason.
    case skipped(String)
    /// The server's commits clash with the work here, so the checkout was put back as it was.
    case conflict
    /// Git could not finish, in git's own words.
    case failed(String)

    /// True when the person should look at this checkout.
    public var needsLook: Bool {
        switch self {
        case .conflict, .failed: return true
        case .updated, .skipped: return false
        }
    }

    /// One short line that says how it ended.
    public var summary: String {
        switch self {
        case .updated(0, 0): return "Already up to date."
        case .updated(let pulled, 0): return "Pulled \(Self.commits(pulled))."
        case .updated(0, let pushed): return "Pushed \(Self.commits(pushed))."
        case .updated(let pulled, let pushed): return "Pulled \(Self.commits(pulled)) and pushed \(Self.commits(pushed))."
        case .skipped(let why): return why
        case .conflict: return "The server's commits clash with the work here, so nothing was changed. Pull it by hand."
        case .failed(let said): return said
        }
    }

    /// "1 commit" or "3 commits".
    private static func commits(_ count: Int) -> String { count == 1 ? "1 commit" : "\(count) commits" }
}

/// The shell lines that bring a checkout on main or master level with the server, and the
/// reader of what they print.
public enum MainUpdate {
    /// The branch names this works on. Every other branch is left alone.
    public static let branches: Set<String> = ["main", "master"]

    /// Fetches, rebases the branch onto the server's copy, and pushes what is new here.
    ///
    /// A rebase that stops on a conflict is aborted. Uncommitted work is put aside for the
    /// rebase; when it will not go back cleanly afterwards, git keeps it in the stash and
    /// leaves conflict marks, so the branch is put back where it was and the work restored.
    /// Either way the checkout ends as it started. The last line is `SHUP` and the result.
    public static func script(folder: String) -> String {
        #"""
        \#(GitScripts.act(folder))
        b=$(git symbolic-ref --quiet --short HEAD 2>/dev/null)
        case "$b" in main|master) ;; *) printf 'SHUP\tskip\tIt is not on main or master.\n'; exit 0;; esac
        d=$(git rev-parse --absolute-git-dir 2>/dev/null)
        if [ -d "$d/rebase-merge" ] || [ -d "$d/rebase-apply" ] || [ -f "$d/MERGE_HEAD" ] || [ -f "$d/CHERRY_PICK_HEAD" ] || [ -f "$d/REVERT_HEAD" ] || [ -n "$(git ls-files -u 2>/dev/null | head -n 1)" ]; then
        printf 'SHUP\tskip\tGit is in the middle of another step here.\n'; exit 0
        fi
        git rev-parse -q --verify '@{upstream}' >/dev/null 2>&1 || { printf 'SHUP\tskip\tThe branch is not on the server.\n'; exit 0; }
        git fetch -q 2>&1 </dev/null || exit 1
        o=$(git rev-parse HEAD)
        s=$(git rev-parse -q --verify refs/stash)
        n=$(git rev-list --count 'HEAD..@{upstream}')
        if [ "$n" -gt 0 ]; then
        r=$(git -c rebase.autoStash=true rebase '@{upstream}' 2>&1 </dev/null); c=$?
        if [ -d "$d/rebase-merge" ] || [ -d "$d/rebase-apply" ]; then
        git rebase --abort >/dev/null 2>&1 </dev/null; printf 'SHUP\tconflict\n'; exit 0
        fi
        if [ "$(git rev-parse -q --verify refs/stash)" != "$s" ]; then
        git reset -q --hard "$o" && { git stash pop -q --index >/dev/null 2>&1 || git stash pop -q >/dev/null 2>&1; } || { printf 'SHUP\tfail\tYour uncommitted changes are in the git stash. Run git stash pop to get them back.\n'; exit 1; }
        printf 'SHUP\tconflict\n'; exit 0
        fi
        [ $c -eq 0 ] || { printf '%s\n' "$r"; exit 1; }
        fi
        a=$(git rev-list --count '@{upstream}..HEAD')
        if [ "$a" -gt 0 ]; then
        r=$(git push 2>&1 </dev/null) || { printf '%s\nSHUP\tfail\tThe push did not go through.\n' "$r"; exit 1; }
        fi
        printf 'SHUP\tdone\t%s\t%s\n' "$n" "$a"
        """#
    }

    /// Reads how the script ended. Text that is not a `SHUP` line is what git said, and is
    /// added to a failure so the person can see why.
    public static func parse(_ outcome: GitOutcome) -> MainUpdateResult {
        var said: [String] = []
        var result: MainUpdateResult?
        for line in outcome.message.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.first == "SHUP", parts.count >= 2 else {
                said.append(String(line))
                continue
            }
            switch parts[1] {
            case "done" where parts.count == 4:
                result = .updated(pulled: Int(parts[2]) ?? 0, pushed: Int(parts[3]) ?? 0)
            case "skip":
                result = .skipped(parts.count > 2 ? parts[2] : "Left alone.")
            case "conflict":
                result = .conflict
            case "fail":
                result = .failed(parts.count > 2 ? parts[2] : "Git could not do this.")
            default:
                break
            }
        }
        let git = said.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        switch result {
        case .failed(let why)?:
            return .failed(git.isEmpty ? why : "\(why)\n\(git)")
        case let found?:
            return found
        case nil:
            return .failed(git.isEmpty ? "Git could not do this." : git)
        }
    }
}

extension GitRepo {
    /// Brings the checkout level with the server when it is on main or master.
    public func updateMain() async -> MainUpdateResult {
        MainUpdate.parse(await act(MainUpdate.script(folder: folder)))
    }
}
