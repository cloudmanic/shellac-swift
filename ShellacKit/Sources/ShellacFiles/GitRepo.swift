//
// GitRepo.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacSession

/// How a file differs from the last commit.
public enum GitChangeKind: String, Equatable, Hashable, Sendable {
    case modified, added, deleted, untracked, conflicted

    /// The one letter shown for the kind, as `git status` writes it.
    public var letter: String {
        switch self {
        case .modified: return "M"
        case .added: return "A"
        case .deleted: return "D"
        case .untracked: return "?"
        case .conflicted: return "!"
        }
    }

    /// The word shown for the kind.
    public var title: String {
        switch self {
        case .modified: return "Changed"
        case .added: return "Added"
        case .deleted: return "Deleted"
        case .untracked: return "New"
        case .conflicted: return "Conflict"
        }
    }
}

/// One file that differs: in the checkout from the last commit, or in a commit from its parent.
public struct GitChange: Equatable, Hashable, Identifiable, Sendable {
    /// The path from the top of the checkout.
    public var path: String
    public var kind: GitChangeKind
    public var additions: Int
    public var deletions: Int
    /// True when the file is not text, so there are no lines to count or show.
    public var binary: Bool

    public var id: String { path }
    /// The file's own name.
    public var name: String { (path as NSString).lastPathComponent }
    /// The folders the file is in, or empty for a file at the top.
    public var folder: String { (path as NSString).deletingLastPathComponent }

    /// Builds a change from its parts.
    public init(path: String, kind: GitChangeKind, additions: Int = 0, deletions: Int = 0, binary: Bool = false) {
        self.path = path
        self.kind = kind
        self.additions = additions
        self.deletions = deletions
        self.binary = binary
    }
}

/// A step git stopped in the middle of, which the person must finish or abort.
public enum GitOperation: String, Equatable, Sendable {
    case rebase, merge
}

/// Everything about a checkout that the changes list shows.
public struct GitSnapshot: Equatable, Sendable {
    /// The top folder of the checkout.
    public var root: String
    /// The branch name, or a short commit id when no branch is checked out.
    public var branch: String
    public var detached = false
    /// The short id of the last commit, or nil before the first commit.
    public var head: String?
    /// The branch on the server that this one follows, such as `origin/main`.
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    /// The server to push to, or nil when the checkout has none.
    public var remote: String?
    public var operation: GitOperation?
    /// The branch a stopped rebase is moving. Git checks out no branch while it rebases.
    public var rebasing: String?
    public var changes: [GitChange] = []
    /// True when there were more changed files than the list holds.
    public var truncated = false

    /// Builds a snapshot of a checkout with no changes.
    public init(root: String, branch: String) {
        self.root = root
        self.branch = branch
    }
}

/// One line of a diff.
public struct DiffLine: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable { case hunk, context, added, removed, note }

    public var id: Int
    public var kind: Kind
    /// The line's number in the file: in the old file for a removed line, else in the new one.
    public var number: Int?
    public var text: String
    /// The characters that differ from the line this one replaced or was replaced by.
    public var changed: Range<Int>?
}

/// What changed in one file, line by line.
public struct GitDiff: Equatable, Sendable {
    public var lines: [DiffLine] = []
    public var additions = 0
    public var deletions = 0
    public var binary = false
    /// True when the diff was cut because it was too long to show.
    public var truncated = false

    /// The most lines kept of one diff, so a huge file cannot stall the list.
    public static let lineLimit = 4000
    /// The most characters kept of one line.
    public static let columnLimit = 2000

    /// An empty diff.
    public init() {}

    /// Reads what `git diff` printed for one file.
    public static func parse(_ output: String) -> GitDiff {
        var diff = GitDiff()
        var old = 0, new = 0, inHunk = false
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if diff.lines.count >= lineLimit { diff.truncated = true; break }
            if raw.hasPrefix("@@") {
                let parts = raw.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
                guard parts.count >= 3 else { continue }
                old = Int(parts[1].dropFirst().split(separator: ",").first ?? "") ?? 0
                new = Int(parts[2].dropFirst().split(separator: ",").first ?? "") ?? 0
                inHunk = true
                // What git names after the second `@@` is the function the lines are in.
                let section = parts.count > 4 ? String(parts[4]) : ""
                diff.lines.append(DiffLine(id: diff.lines.count, kind: .hunk, number: new, text: section))
                continue
            }
            guard inHunk else {
                if raw.hasPrefix("Binary files ") || raw.hasPrefix("GIT binary patch") { diff.binary = true }
                continue
            }
            guard let mark = raw.first else { continue }
            let text = clean(raw.dropFirst())
            switch mark {
            case "+":
                diff.lines.append(DiffLine(id: diff.lines.count, kind: .added, number: new, text: text))
                new += 1
                diff.additions += 1
            case "-":
                diff.lines.append(DiffLine(id: diff.lines.count, kind: .removed, number: old, text: text))
                old += 1
                diff.deletions += 1
            case " ":
                diff.lines.append(DiffLine(id: diff.lines.count, kind: .context, number: new, text: text))
                old += 1
                new += 1
            case "\\":
                diff.lines.append(DiffLine(id: diff.lines.count, kind: .note, number: nil, text: "No line break at the end of the file"))
            default:
                // A line that is none of these belongs to the next file's header.
                inHunk = false
            }
        }
        markChangedParts(&diff.lines)
        return diff
    }

    /// One line's text as it is drawn: cut when very long, and with each tab made into
    /// spaces up to the next stop, because a drawn tab has no fixed width.
    static func clean(_ text: Substring) -> String {
        var line = text.count > columnLimit ? String(text.prefix(columnLimit)) + "…" : String(text)
        if line.hasSuffix("\r") { line.removeLast() }
        guard line.contains("\t") else { return line }
        var out = ""
        var column = 0
        for letter in line {
            if letter == "\t" {
                let pad = 4 - column % 4
                out += String(repeating: " ", count: pad)
                column += pad
            } else {
                out.append(letter)
                column += 1
            }
        }
        return out
    }

    /// Where removed lines are followed by the same number of added lines, each pair is one
    /// line that was edited. This marks the part of each that is not the same in both.
    static func markChangedParts(_ lines: inout [DiffLine]) {
        var index = 0
        while index < lines.count {
            guard lines[index].kind == .removed else { index += 1; continue }
            var removedEnd = index
            while removedEnd < lines.count, lines[removedEnd].kind == .removed { removedEnd += 1 }
            var addedEnd = removedEnd
            while addedEnd < lines.count, lines[addedEnd].kind == .added { addedEnd += 1 }
            let count = removedEnd - index
            if count == addedEnd - removedEnd, count <= 40 {
                for offset in 0..<count {
                    let a = Array(lines[index + offset].text), b = Array(lines[removedEnd + offset].text)
                    var head = 0
                    while head < a.count, head < b.count, a[head] == b[head] { head += 1 }
                    var tail = 0
                    while tail < a.count - head, tail < b.count - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
                    // Lines with little in common are two different lines, not one edited line.
                    guard (head + tail) * 3 >= max(a.count, b.count), head + tail > 0 else { continue }
                    if a.count - tail > head { lines[index + offset].changed = head..<(a.count - tail) }
                    if b.count - tail > head { lines[removedEnd + offset].changed = head..<(b.count - tail) }
                }
            }
            index = max(addedEnd, index + 1)
        }
    }
}

/// One commit in the history.
public struct GitCommit: Equatable, Hashable, Identifiable, Sendable {
    public var hash: String
    public var short: String
    public var author: String
    public var email: String
    public var date: Date
    /// The branches and tags that point at the commit, as git names them.
    public var refs: [String]
    public var parents: [String]
    /// The first line of the message.
    public var subject: String
    /// The rest of the message.
    public var body: String

    public var id: String { hash }

    /// Builds a commit from its parts.
    public init(hash: String, short: String, author: String, email: String, date: Date, refs: [String], parents: [String], subject: String, body: String) {
        self.hash = hash
        self.short = short
        self.author = author
        self.email = email
        self.date = date
        self.refs = refs
        self.parents = parents
        self.subject = subject
        self.body = body
    }
}

/// One page of the history.
public struct GitLogPage: Equatable, Sendable {
    public var commits: [GitCommit] = []
    /// The commits that are here and not on the server.
    public var unpushed: Set<String> = []
    /// True when older commits follow this page.
    public var more = false
}

/// How a git command ended, with what git said.
public struct GitOutcome: Equatable, Sendable {
    public var succeeded: Bool
    public var message: String

    /// Builds an outcome from its parts.
    public init(succeeded: Bool, message: String) {
        self.succeeded = succeeded
        self.message = message
    }
}

/// The shell lines that ask git about a checkout and change it, and the readers of what
/// they print. Each is one round trip to the machine.
public enum GitScripts {
    /// Git for reading. These flags keep a read from writing under `.git`, so a read
    /// never waits on, or blocks, a git command the person runs in a terminal.
    static let read = "git --no-optional-locks -c core.fsmonitor=false"
    /// The id of the tree with no files, which stands in for the last commit before there is one.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
    /// The most changed files kept of one checkout.
    public static let changeLimit = 1000
    /// The commits in one page of the history.
    public static let pageSize = 50
    /// The most bytes read of one diff.
    static let diffBytes = 700_000

    /// Goes to the top of the checkout that holds the folder. A folder that is in no
    /// checkout ends a reading script with nothing printed.
    static func enter(_ folder: String) -> String {
        "cd \(FileBrowser.shellWord(folder)) 2>/dev/null || exit 0\nt=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0\ncd \"$t\" || exit 0"
    }

    /// The start of a script that changes the checkout. Git must never stop to ask a
    /// question here, because there is no terminal to answer it in.
    static func act(_ folder: String) -> String {
        """
        cd \(FileBrowser.shellWord(folder)) 2>/dev/null || { echo 'This folder could not be opened.'; exit 1; }
        t=$(git rev-parse --show-toplevel 2>/dev/null) || { echo 'This folder is not in a git checkout.'; exit 1; }
        cd "$t" || exit 1
        export GIT_TERMINAL_PROMPT=0 GIT_EDITOR=true GIT_MERGE_AUTOEDIT=no
        """
    }

    /// The server a push goes to when the branch follows none: `origin`, or the only one.
    static let pickRemote = "r=$(git remote 2>/dev/null | grep -x origin || git remote 2>/dev/null | head -n 1)"

    // MARK: - Reading

    /// Prints the state of the checkout: where it is, its branch, and every changed file
    /// with its line counts. The parts are divided by NUL bytes, which no path can hold.
    public static func status(folder: String) -> String {
        #"""
        \#(enter(folder))
        d=$(git rev-parse --absolute-git-dir 2>/dev/null)
        printf 'SGTOP\t%s\0' "$t"
        if [ -d "$d/rebase-merge" ] || [ -d "$d/rebase-apply" ]; then
        printf 'SGOP\trebase\0'
        n=$(cat "$d/rebase-merge/head-name" "$d/rebase-apply/head-name" 2>/dev/null | head -n 1)
        case "$n" in refs/heads/*) printf 'SGMOVING\t%s\0' "${n#refs/heads/}";; esac
        elif [ -f "$d/MERGE_HEAD" ]; then printf 'SGOP\tmerge\0'; fi
        \#(pickRemote)
        [ -n "$r" ] && printf 'SGREMOTE\t%s\0' "$r"
        if git rev-parse -q --verify HEAD >/dev/null 2>&1; then b=HEAD; printf 'SGHEAD\t%s\0' "$(git rev-parse --short HEAD)"; else b=\#(emptyTree); fi
        \#(read) status --porcelain=v2 --branch -z --no-renames --untracked-files=all 2>/dev/null
        printf 'SGNUM\0'
        \#(read) diff "$b" --numstat -z --no-renames 2>/dev/null
        printf 'SGNEW\0'
        git ls-files -z --others --exclude-standard 2>/dev/null | head -c 200000 | xargs -0 grep -c -H -I -- '' 2>/dev/null | tr '\n' '\0'
        exit 0
        """#
    }

    /// Reads what `status` printed. Nil when the folder is in no checkout.
    public static func parseStatus(_ output: String) -> GitSnapshot? {
        let records = output.split(separator: "\0", omittingEmptySubsequences: true)
        guard let first = records.first, first.hasPrefix("SGTOP\t") else { return nil }
        var snapshot = GitSnapshot(root: String(first.dropFirst(6)), branch: "")
        var oid = ""
        var changes: [GitChange] = []
        var slots: [String: Int] = [:]
        var part = 0
        var skipNext = false

        /// Adds a changed file once.
        func add(_ path: String, _ kind: GitChangeKind) {
            guard slots[path] == nil else { return }
            slots[path] = changes.count
            changes.append(GitChange(path: path, kind: kind))
        }

        for record in records.dropFirst() {
            if skipNext { skipNext = false; continue }
            if record == "SGNUM" { part = 1; continue }
            if record == "SGNEW" { part = 2; continue }
            switch part {
            case 0:
                if record.hasPrefix("SGOP\t") { snapshot.operation = GitOperation(rawValue: String(record.dropFirst(5))) }
                else if record.hasPrefix("SGMOVING\t") { snapshot.rebasing = String(record.dropFirst(9)) }
                else if record.hasPrefix("SGREMOTE\t") { snapshot.remote = String(record.dropFirst(9)) }
                else if record.hasPrefix("SGHEAD\t") { snapshot.head = String(record.dropFirst(7)) }
                else if record.hasPrefix("# branch.oid ") { oid = String(record.dropFirst(13)) }
                else if record.hasPrefix("# branch.head ") { snapshot.branch = String(record.dropFirst(14)) }
                else if record.hasPrefix("# branch.upstream ") { snapshot.upstream = String(record.dropFirst(18)) }
                else if record.hasPrefix("# branch.ab ") {
                    let counts = record.dropFirst(12).split(separator: " ")
                    if counts.count == 2 {
                        snapshot.ahead = Int(counts[0].dropFirst()) ?? 0
                        snapshot.behind = Int(counts[1].dropFirst()) ?? 0
                    }
                } else if record.hasPrefix("? ") {
                    add(String(record.dropFirst(2)), .untracked)
                } else if record.hasPrefix("1 ") || record.hasPrefix("2 ") || record.hasPrefix("u ") {
                    // The path follows a fixed count of words, and can hold spaces itself.
                    let words = record.first == "u" ? 10 : record.first == "2" ? 9 : 8
                    let fields = record.split(separator: " ", maxSplits: words, omittingEmptySubsequences: false)
                    guard fields.count == words + 1 else { continue }
                    // A renamed file is followed by the name it had, as a record of its own.
                    if record.first == "2" { skipNext = true }
                    let xy = fields[1]
                    let kind: GitChangeKind
                    if record.first == "u" { kind = .conflicted }
                    else if xy.contains("D") { kind = .deleted }
                    else if xy.first == "A" { kind = .added }
                    else { kind = .modified }
                    add(String(fields[words]), kind)
                }
            case 1:
                let fields = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard fields.count == 3, let slot = slots[String(fields[2])] else { continue }
                changes[slot].additions = Int(fields[0]) ?? 0
                changes[slot].deletions = Int(fields[1]) ?? 0
                changes[slot].binary = fields[0] == "-"
            default:
                // `grep -c` prints the path, a colon and the count of lines.
                guard let colon = record.lastIndex(of: ":"), let slot = slots[String(record[..<colon])] else { continue }
                changes[slot].additions = Int(record[record.index(after: colon)...]) ?? 0
            }
        }

        if snapshot.branch == "(detached)" || snapshot.branch.isEmpty {
            snapshot.detached = snapshot.branch == "(detached)"
            snapshot.branch = snapshot.head ?? String(oid.prefix(7))
        }
        // Files that need the person come first; the rest are in the order of their paths.
        changes.sort {
            if ($0.kind == .conflicted) != ($1.kind == .conflicted) { return $0.kind == .conflicted }
            return $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
        snapshot.truncated = changes.count > changeLimit
        snapshot.changes = Array(changes.prefix(changeLimit))
        return snapshot
    }

    /// Prints what changed in one file since the last commit. A file git does not track
    /// yet is compared with nothing, so all of it shows as new.
    public static func diff(folder: String, path: String, untracked: Bool) -> String {
        let file = FileBrowser.quoted(path)
        let command = untracked
            ? "git diff --no-index --no-color --no-ext-diff -- /dev/null \(file)"
            : "if git rev-parse -q --verify HEAD >/dev/null 2>&1; then b=HEAD; else b=\(emptyTree); fi\n\(read) diff \"$b\" --no-color --no-ext-diff --no-textconv -- \(file)"
        return "\(enter(folder))\n\(command) 2>/dev/null | head -c \(diffBytes)\nexit 0"
    }

    /// Prints one page of the history, newest first, and then the ids of the commits the
    /// server does not have. Fields end with the unit mark and commits with the record
    /// mark, which a message cannot hold.
    public static func log(folder: String, skip: Int) -> String {
        #"""
        \#(enter(folder))
        \#(read) log -n \#(pageSize + 1) --skip=\#(max(skip, 0)) --format='%H%x1f%h%x1f%an%x1f%ae%x1f%at%x1f%D%x1f%P%x1f%s%x1f%b%x1e' 2>/dev/null
        printf '\035'
        git rev-list -n 2000 '@{upstream}..HEAD' 2>/dev/null || git rev-list -n 2000 HEAD --not --remotes 2>/dev/null
        exit 0
        """#
    }

    /// Reads what `log` printed.
    public static func parseLog(_ output: String) -> GitLogPage {
        var page = GitLogPage()
        let halves = output.split(separator: "\u{1d}", maxSplits: 1, omittingEmptySubsequences: false)
        for record in (halves.first ?? "").split(separator: "\u{1e}", omittingEmptySubsequences: true) {
            let fields = record.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 9 else { continue }
            let hash = fields[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard isHash(hash) else { continue }
            page.commits.append(GitCommit(
                hash: hash, short: fields[1], author: fields[2], email: fields[3],
                date: Date(timeIntervalSince1970: Double(fields[4]) ?? 0),
                refs: fields[5].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                parents: fields[6].split(separator: " ").map(String.init),
                subject: fields[7], body: fields[8...].joined(separator: "\u{1f}").trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }
        if page.commits.count > pageSize {
            page.more = true
            page.commits = Array(page.commits.prefix(pageSize))
        }
        if halves.count > 1 {
            page.unpushed = Set(halves[1].split(separator: "\n").map(String.init).filter(isHash))
        }
        return page
    }

    /// Sets `p` to what a commit is compared with: its first parent, or nothing for the first commit.
    static func parent(of hash: String) -> String {
        "p=$(git rev-parse -q --verify '\(hash)^1' 2>/dev/null) || p=\(emptyTree)"
    }

    /// Prints the files a commit changed: first each with its kind, then each with its line counts.
    public static func commitFiles(folder: String, hash: String) -> String {
        guard isHash(hash) else { return "exit 0" }
        return #"""
        \#(enter(folder))
        \#(parent(of: hash))
        \#(read) diff --no-renames --name-status -z "$p" \#(hash) 2>/dev/null
        printf 'SGNUM\0'
        \#(read) diff --no-renames --numstat -z "$p" \#(hash) 2>/dev/null
        exit 0
        """#
    }

    /// Reads what `commitFiles` printed.
    public static func parseCommitFiles(_ output: String) -> [GitChange] {
        let records = output.split(separator: "\0", omittingEmptySubsequences: true)
        var changes: [GitChange] = []
        var slots: [String: Int] = [:]
        var index = 0
        while index < records.count, records[index] != "SGNUM" {
            guard index + 1 < records.count else { break }
            let path = String(records[index + 1])
            let kind: GitChangeKind = records[index].hasPrefix("A") ? .added : records[index].hasPrefix("D") ? .deleted : .modified
            slots[path] = changes.count
            changes.append(GitChange(path: path, kind: kind))
            index += 2
        }
        for record in records.dropFirst(index + 1) {
            let fields = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, let slot = slots[String(fields[2])] else { continue }
            changes[slot].additions = Int(fields[0]) ?? 0
            changes[slot].deletions = Int(fields[1]) ?? 0
            changes[slot].binary = fields[0] == "-"
        }
        return changes
    }

    /// Prints what a commit changed in one file.
    public static func commitDiff(folder: String, hash: String, path: String) -> String {
        guard isHash(hash) else { return "exit 0" }
        return "\(enter(folder))\n\(parent(of: hash))\n\(read) diff --no-color --no-ext-diff --no-textconv --no-renames \"$p\" \(hash) -- \(FileBrowser.quoted(path)) 2>/dev/null | head -c \(diffBytes)\nexit 0"
    }

    /// Prints the branches a rebase can go onto, the most recently changed first. The first
    /// line names the server's main branch, or is empty when that is not known.
    public static func branches(folder: String) -> String {
        """
        \(enter(folder))
        git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || echo
        git for-each-ref --sort=-committerdate --format='%(refname:short)' refs/heads refs/remotes 2>/dev/null | head -n 60
        exit 0
        """
    }

    /// Reads what `branches` printed: the server's main branch first, without the branch
    /// that is checked out and without names that are not branches.
    public static func parseBranches(_ output: String, current: String) -> [String] {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let main = lines.first ?? ""
        var seen: Set<String> = [current, ""]
        var found: [String] = []
        for name in [main] + lines.dropFirst() where !name.hasSuffix("/HEAD") && isReference(name) && seen.insert(name).inserted {
            found.append(name)
        }
        return found
    }

    // MARK: - Changing

    /// Commits changed files with a message. With no paths every change goes in. With
    /// paths only those files go in, whatever else is staged.
    public static func commit(folder: String, message: String, paths: [String]?) -> String {
        let only = paths.map { " -- " + $0.map(FileBrowser.quoted).joined(separator: " ") } ?? ""
        return """
        \(act(folder))
        git add -A\(only) 2>&1 || exit 1
        git commit -q -m \(FileBrowser.quoted(message))\(only) 2>&1 </dev/null
        """
    }

    /// Sends the branch's commits to the server. A branch the server does not have yet is
    /// made there and followed from then on.
    public static func push(folder: String) -> String {
        """
        \(act(folder))
        if git rev-parse -q --verify '@{upstream}' >/dev/null 2>&1; then git push 2>&1 </dev/null; exit $?; fi
        \(pickRemote)
        [ -n "$r" ] || { echo 'This checkout has no server to push to.'; exit 1; }
        git push -u "$r" HEAD 2>&1 </dev/null
        """
    }

    /// Brings the server's commits into the branch. Without `rebase` git joins them the
    /// way the person set it up, and with a merge when they set nothing. Uncommitted work
    /// is put aside and brought back.
    public static func pull(folder: String, rebase: Bool) -> String {
        let command = rebase
            ? "git -c rebase.autoStash=true pull --rebase 2>&1 </dev/null"
            : "m=$(git config --get pull.rebase 2>/dev/null)\ngit -c merge.autoStash=true -c rebase.autoStash=true -c pull.rebase=\"${m:-false}\" pull --no-edit 2>&1 </dev/null"
        return """
        \(act(folder))
        git rev-parse -q --verify '@{upstream}' >/dev/null 2>&1 || { echo 'This branch is not on the server yet, so there is nothing to pull.'; exit 1; }
        \(command)
        """
    }

    /// Asks the server what is new, and changes no file.
    public static func fetch(folder: String) -> String {
        "\(act(folder))\ngit fetch 2>&1 </dev/null"
    }

    /// Moves the branch's commits onto another branch. A branch of a server is fetched
    /// first, so the commits land on what the server has now.
    public static func rebase(folder: String, onto: String) -> String {
        guard isReference(onto) else { return "echo 'That is not a branch name.'; exit 1" }
        let target = FileBrowser.quoted(onto)
        return """
        \(act(folder))
        case \(target) in */*) s=\(target); s=${s%%/*}; if git remote | grep -qx "$s"; then git fetch "$s" 2>&1 </dev/null || exit 1; fi;; esac
        git -c rebase.autoStash=true rebase \(target) 2>&1 </dev/null
        """
    }

    /// Goes on with a stopped rebase. Files the person has fixed are marked as fixed
    /// first. A file that still holds conflict marks stops this, so no mark is committed.
    public static func continueRebase(folder: String) -> String {
        #"""
        \#(act(folder))
        if [ -n "$(git diff --name-only --diff-filter=U 2>/dev/null)" ]; then
        m=$(git diff --name-only --diff-filter=U -z | xargs -0 grep -l -E '^(<<<<<<<|>>>>>>>)( |$)' 2>/dev/null)
        [ -n "$m" ] && { printf 'These files still have conflict marks:\n%s\n' "$m"; exit 1; }
        git diff --name-only --diff-filter=U -z | xargs -0 git add -A -- 2>&1 || exit 1
        fi
        git rebase --continue 2>&1 </dev/null
        """#
    }

    /// Gives up a stopped rebase or merge and puts the branch back as it was.
    public static func abort(folder: String, operation: GitOperation) -> String {
        "\(act(folder))\ngit \(operation.rawValue) --abort 2>&1 </dev/null"
    }

    /// True for a full commit id, which is safe to put in a shell line as it is.
    public static func isHash(_ text: String) -> Bool {
        (7...64).contains(text.count) && text.allSatisfy { $0.isHexDigit }
    }

    /// True for a branch name git accepts and that cannot be read as an option.
    public static func isReference(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("-"), !name.hasSuffix("/"), !name.hasSuffix(".lock") else { return false }
        let banned = [" ", "~", "^", ":", "?", "*", "[", "\\", "..", "@{", "//", "'"]
        return !banned.contains(where: name.contains) && name.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 }
    }
}

/// Reads and changes one checkout on a machine, through its Core. Git runs where the code
/// is, so this works the same on this Mac and on a remote machine.
@MainActor
public struct GitRepo {
    public let session: MachineSession
    /// A folder in the checkout. Every command goes to the top of the checkout itself.
    public let folder: String

    /// Binds the reader to a folder on a machine.
    public init(session: MachineSession, folder: String) {
        self.session = session
        self.folder = folder
    }

    /// Runs a reading script and gives what it printed, or nil when the machine could not be asked.
    private func read(_ script: String, timeout: Double = 30) async -> String? {
        guard let result = try? await session.exec(line: script, timeout: timeout), result.timedOut != true else { return nil }
        return result.stdoutText
    }

    /// Runs a script that changes the checkout and reports how it ended, in git's own words.
    private func act(_ script: String, timeout: Double = 180) async -> GitOutcome {
        guard let result = try? await session.exec(line: script, timeout: timeout) else {
            return GitOutcome(succeeded: false, message: "This machine is not connected.")
        }
        if result.timedOut == true { return GitOutcome(succeeded: false, message: "Git took too long to answer.") }
        let said = [result.stdoutText, result.stderrText].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return GitOutcome(succeeded: result.succeeded, message: said.isEmpty && !result.succeeded ? "Git could not do this." : said)
    }

    /// The state of the checkout. The outer nil means the machine could not be asked, and
    /// the inner nil means the folder is in no checkout.
    public func snapshot() async -> GitSnapshot?? {
        guard let output = await read(GitScripts.status(folder: folder)) else { return nil }
        return .some(GitScripts.parseStatus(output))
    }

    /// What changed in a file since the last commit.
    public func diff(of change: GitChange) async -> GitDiff? {
        await read(GitScripts.diff(folder: folder, path: change.path, untracked: change.kind == .untracked)).map(GitDiff.parse)
    }

    /// One page of the history, after the first `skip` commits.
    public func log(skip: Int) async -> GitLogPage? {
        await read(GitScripts.log(folder: folder, skip: skip)).map(GitScripts.parseLog)
    }

    /// The files a commit changed.
    public func files(of hash: String) async -> [GitChange]? {
        await read(GitScripts.commitFiles(folder: folder, hash: hash)).map(GitScripts.parseCommitFiles)
    }

    /// What a commit changed in one file.
    public func diff(of path: String, in hash: String) async -> GitDiff? {
        await read(GitScripts.commitDiff(folder: folder, hash: hash, path: path)).map(GitDiff.parse)
    }

    /// The branches a rebase can go onto.
    public func branches(current: String) async -> [String] {
        await read(GitScripts.branches(folder: folder)).map { GitScripts.parseBranches($0, current: current) } ?? []
    }

    /// Commits the given files, or every change when `paths` is nil.
    public func commit(message: String, paths: [String]?) async -> GitOutcome {
        await act(GitScripts.commit(folder: folder, message: message, paths: paths))
    }

    /// Sends the branch's commits to the server.
    public func push() async -> GitOutcome { await act(GitScripts.push(folder: folder)) }

    /// Brings the server's commits into the branch.
    public func pull(rebase: Bool) async -> GitOutcome { await act(GitScripts.pull(folder: folder, rebase: rebase)) }

    /// Asks the server what is new. A short wait, because this also runs unasked.
    public func fetch(timeout: Double = 120) async -> GitOutcome { await act(GitScripts.fetch(folder: folder), timeout: timeout) }

    /// Moves the branch's commits onto another branch.
    public func rebase(onto: String) async -> GitOutcome { await act(GitScripts.rebase(folder: folder, onto: onto)) }

    /// Goes on with a stopped rebase.
    public func continueRebase() async -> GitOutcome { await act(GitScripts.continueRebase(folder: folder)) }

    /// Gives up a stopped rebase or merge.
    public func abort(_ operation: GitOperation) async -> GitOutcome { await act(GitScripts.abort(folder: folder, operation: operation)) }
}
