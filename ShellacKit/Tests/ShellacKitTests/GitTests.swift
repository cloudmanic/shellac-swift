//
// GitTests.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacFiles

/// Tests for reading a checkout's changes and history, and for the git actions. The
/// scripts run against real checkouts, the way Core runs them on a machine.
final class GitTests: XCTestCase {
    private var root: URL!

    /// Makes an empty folder for the test's checkouts.
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-gitrepo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Removes the test's checkouts.
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Runs shell lines the way Core does. Gives what they printed and how they ended.
    @discardableResult
    private func sh(_ script: String) throws -> (out: String, code: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in ["GIT_AUTHOR_NAME": "Ada Test", "GIT_AUTHOR_EMAIL": "ada@test", "GIT_COMMITTER_NAME": "Ada Test", "GIT_COMMITTER_EMAIL": "ada@test", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"] {
            environment[key] = value
        }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    /// The path of a folder under the test's root.
    private func path(_ name: String) -> String { root.appendingPathComponent(name).path }

    /// Makes a server and a clone of it named `one`, with one commit that is pushed.
    private func makeClone() throws {
        try sh("""
        cd '\(root.path)' && git init -q --bare server.git && git clone -q server.git one 2>/dev/null && cd one && git checkout -q -b main
        mkdir -p src 'my docs' && printf 'one\\ntwo\\nthree\\n' > src/app.txt && printf 'keep\\n' > keep.txt && printf 'old\\n' > gone.txt
        printf 'a\\n' > 'my docs/read me.md' && git add -A && git commit -q -m 'First commit' && git push -q -u origin main 2>/dev/null
        """)
    }

    /// The changes list: each kind of change, its line counts, and paths with spaces.
    func testStatus() throws {
        try makeClone()
        try sh("""
        cd '\(path("one"))' && git commit -q --allow-empty -m 'Second'
        printf 'one\\n2\\nthree\\nfour\\n' > src/app.txt && rm gone.txt && printf 'x\\ny\\n' > 'my docs/new file.md'
        printf 'staged\\n' > staged.txt && git add staged.txt
        """)
        let snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one") + "/src")).out))
        XCTAssertEqual((snapshot.root as NSString).lastPathComponent, "one")
        XCTAssertEqual(snapshot.branch, "main")
        XCTAssertEqual(snapshot.upstream, "origin/main")
        XCTAssertEqual(snapshot.remote, "origin")
        XCTAssertEqual(snapshot.ahead, 1)
        XCTAssertEqual(snapshot.behind, 0)
        XCTAssertNotNil(snapshot.head)
        XCTAssertNil(snapshot.operation)
        XCTAssertEqual(snapshot.changes, [
            GitChange(path: "gone.txt", kind: .deleted, additions: 0, deletions: 1),
            GitChange(path: "my docs/new file.md", kind: .untracked, additions: 2, deletions: 0),
            GitChange(path: "src/app.txt", kind: .modified, additions: 2, deletions: 1),
            GitChange(path: "staged.txt", kind: .added, additions: 1, deletions: 0),
        ])
        XCTAssertNil(GitScripts.parseStatus(try sh(GitScripts.status(folder: root.path)).out))
        XCTAssertNil(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("missing"))).out))
    }

    /// A checkout before its first commit still lists its files.
    func testStatusBeforeFirstCommit() throws {
        try sh("cd '\(root.path)' && git init -q fresh && cd fresh && git checkout -q -b main 2>/dev/null; printf 'a\\nb\\n' > a.txt && git add a.txt && printf 'c\\n' > b.txt")
        let snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("fresh"))).out))
        XCTAssertNil(snapshot.head)
        XCTAssertNil(snapshot.remote)
        XCTAssertEqual(snapshot.changes, [
            GitChange(path: "a.txt", kind: .added, additions: 2, deletions: 0),
            GitChange(path: "b.txt", kind: .untracked, additions: 1, deletions: 0),
        ])
        let diff = GitDiff.parse(try sh(GitScripts.diff(folder: path("fresh"), path: "a.txt", untracked: false)).out)
        XCTAssertEqual(diff.additions, 2)
    }

    /// The diff of a changed file and of a file git does not track yet.
    func testDiff() throws {
        try makeClone()
        try sh("cd '\(path("one"))' && printf 'one\\n2\\nthree\\nfour\\n' > src/app.txt && printf 'x\\ny\\n' > 'my docs/it'\\''s new.md'")
        let changed = GitDiff.parse(try sh(GitScripts.diff(folder: path("one"), path: "src/app.txt", untracked: false)).out)
        XCTAssertEqual(changed.additions, 2)
        XCTAssertEqual(changed.deletions, 1)
        XCTAssertEqual(changed.lines.map(\.kind), [.hunk, .context, .removed, .added, .context, .added])
        XCTAssertEqual(changed.lines.map(\.number), [1, 1, 2, 2, 3, 4])
        XCTAssertEqual(changed.lines[2].text, "two")
        let fresh = GitDiff.parse(try sh(GitScripts.diff(folder: path("one"), path: "my docs/it's new.md", untracked: true)).out)
        XCTAssertEqual(fresh.lines.filter { $0.kind == .added }.map(\.text), ["x", "y"])
        XCTAssertFalse(fresh.binary)
    }

    /// Reading a diff: the edited part of a line, tabs, a file with no last line break, and a binary file.
    func testDiffParse() {
        let diff = GitDiff.parse("""
        diff --git a/a.swift b/a.swift
        index 1..2 100644
        --- a/a.swift
        +++ b/a.swift
        @@ -10,4 +10,4 @@ func greet() {
         \tlet a = 1
        -    let name = "world"
        +    let name = "planet"
        -totally different
        +x
         }
        \\ No newline at end of file
        """)
        XCTAssertEqual(diff.lines[0].kind, .hunk)
        XCTAssertEqual(diff.lines[0].text, "func greet() {")
        XCTAssertEqual(diff.lines[1].text, "    let a = 1")
        XCTAssertEqual(diff.lines[2].number, 11)
        XCTAssertEqual(diff.lines[2].changed, 16..<21)
        XCTAssertEqual(diff.lines[3].changed, 16..<22)
        XCTAssertNil(diff.lines[4].changed)
        XCTAssertEqual(diff.lines.last?.kind, .note)
        XCTAssertTrue(GitDiff.parse("diff --git a/p.png b/p.png\nBinary files a/p.png and b/p.png differ\n").binary)
    }

    /// The history, the commits the server does not have, and what one commit changed.
    func testLogAndCommitFiles() throws {
        try makeClone()
        try sh("""
        cd '\(path("one"))' && printf 'one\\ntwo\\n' > src/app.txt && git rm -q gone.txt && printf 'n\\n' > new.txt && git add -A
        git commit -q -m 'Second commit' -m 'With a body.\n\nAnd more.' && git tag v1
        """)
        let page = GitScripts.parseLog(try sh(GitScripts.log(folder: path("one"), skip: 0)).out)
        XCTAssertEqual(page.commits.map(\.subject), ["Second commit", "First commit"])
        XCTAssertFalse(page.more)
        let second = page.commits[0]
        XCTAssertEqual(second.author, "Ada Test")
        XCTAssertEqual(second.email, "ada@test")
        XCTAssertTrue(second.body.hasPrefix("With a body."))
        XCTAssertTrue(second.refs.contains("HEAD -> main"))
        XCTAssertTrue(second.refs.contains("tag: v1"))
        XCTAssertEqual(second.parents, [page.commits[1].hash])
        XCTAssertEqual(page.unpushed, [second.hash])
        XCTAssertEqual(GitScripts.parseLog(try sh(GitScripts.log(folder: path("one"), skip: 1)).out).commits.map(\.subject), ["First commit"])

        let files = GitScripts.parseCommitFiles(try sh(GitScripts.commitFiles(folder: path("one"), hash: second.hash)).out)
        XCTAssertEqual(files, [
            GitChange(path: "gone.txt", kind: .deleted, additions: 0, deletions: 1),
            GitChange(path: "new.txt", kind: .added, additions: 1, deletions: 0),
            GitChange(path: "src/app.txt", kind: .modified, additions: 0, deletions: 1),
        ])
        // The first commit has no parent, so all of it is new.
        let first = GitScripts.parseCommitFiles(try sh(GitScripts.commitFiles(folder: path("one"), hash: page.commits[1].hash)).out)
        XCTAssertEqual(first.count, 4)
        XCTAssertTrue(first.allSatisfy { $0.kind == .added })
        let diff = GitDiff.parse(try sh(GitScripts.commitDiff(folder: path("one"), hash: second.hash, path: "src/app.txt")).out)
        XCTAssertEqual(diff.deletions, 1)
        XCTAssertEqual(diff.lines.first { $0.kind == .removed }?.text, "three")
    }

    /// A commit of some files, a push, and a pull in a second clone.
    func testCommitPushPull() throws {
        try makeClone()
        try sh("cd '\(root.path)' && git clone -q server.git two 2>/dev/null && cd two && git checkout -q main 2>/dev/null")
        try sh("cd '\(path("one"))' && printf 'changed\\n' > keep.txt && printf 'n\\n' > 'my docs/new one.md' && printf 'later\\n' > later.txt")
        let some = try sh(GitScripts.commit(folder: path("one"), message: "It's a \"quoted\" message\n\nBody line", paths: ["keep.txt", "my docs/new one.md"]))
        XCTAssertEqual(some.code, 0, some.out)
        var snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one"))).out))
        XCTAssertEqual(snapshot.changes.map(\.path), ["later.txt"])
        XCTAssertEqual(snapshot.ahead, 1)
        XCTAssertEqual(GitScripts.parseLog(try sh(GitScripts.log(folder: path("one"), skip: 0)).out).commits.first?.subject, "It's a \"quoted\" message")

        XCTAssertEqual(try sh(GitScripts.commit(folder: path("one"), message: "The rest", paths: nil)).code, 0)
        XCTAssertNotEqual(try sh(GitScripts.commit(folder: path("one"), message: "Nothing", paths: nil)).code, 0)
        XCTAssertEqual(try sh(GitScripts.push(folder: path("one"))).code, 0)
        snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one"))).out))
        XCTAssertEqual(snapshot.ahead, 0)
        XCTAssertTrue(snapshot.changes.isEmpty)

        XCTAssertEqual(try sh(GitScripts.fetch(folder: path("two"))).code, 0)
        snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("two"))).out))
        XCTAssertEqual(snapshot.behind, 2)
        // Work that is not committed stays through a pull.
        try sh("cd '\(path("two"))' && printf 'mine\\n' > src/app.txt")
        let pulled = try sh(GitScripts.pull(folder: path("two"), rebase: false))
        XCTAssertEqual(pulled.code, 0, pulled.out)
        snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("two"))).out))
        XCTAssertEqual(snapshot.behind, 0)
        XCTAssertEqual(snapshot.changes.map(\.path), ["src/app.txt"])
    }

    /// The pull with a rebase and the push that follows it, as the sync key runs them: a
    /// branch and the server that each have a new commit end with one straight line of
    /// commits on both, and work that is not committed stays.
    func testPullRebaseThenPush() throws {
        try makeClone()
        try sh("cd '\(root.path)' && git clone -q server.git two 2>/dev/null && cd two && git checkout -q main 2>/dev/null && printf 'theirs\\n' > later.txt && git add -A && git commit -q -m 'Their change' && git push -q 2>/dev/null")
        try sh("cd '\(path("one"))' && printf 'ours\\n' > mine.txt && git add -A && git commit -q -m 'Our change' && git fetch -q && printf 'draft\\n' > keep.txt")

        let pulled = try sh(GitScripts.pull(folder: path("one"), rebase: true))
        XCTAssertEqual(pulled.code, 0, pulled.out)
        let pushed = try sh(GitScripts.push(folder: path("one")))
        XCTAssertEqual(pushed.code, 0, pushed.out)

        let snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one"))).out))
        XCTAssertEqual(snapshot.ahead, 0)
        XCTAssertEqual(snapshot.behind, 0)
        XCTAssertEqual(snapshot.changes.map(\.path), ["keep.txt"])
        let commits = GitScripts.parseLog(try sh(GitScripts.log(folder: path("one"), skip: 0)).out).commits
        XCTAssertEqual(commits.map(\.subject), ["Our change", "Their change", "First commit"])
        XCTAssertTrue(commits.allSatisfy { $0.parents.count <= 1 })
        // Nothing is left to move, and git says so in the words the panel looks for.
        XCTAssertTrue(try sh(GitScripts.pull(folder: path("one"), rebase: true)).out.contains("up to date"))
        XCTAssertTrue(try sh(GitScripts.push(folder: path("one"))).out.contains("up-to-date"))
    }

    /// A new branch is made on the server by its first push, and has nothing to pull before that.
    func testPushNewBranch() throws {
        try makeClone()
        try sh("cd '\(path("one"))' && git checkout -q -b feature/new && git commit -q --allow-empty -m 'On a branch'")
        XCTAssertNotEqual(try sh(GitScripts.pull(folder: path("one"), rebase: false)).code, 0)
        XCTAssertEqual(try sh(GitScripts.push(folder: path("one"))).code, 0)
        let snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one"))).out))
        XCTAssertEqual(snapshot.upstream, "origin/feature/new")
        XCTAssertEqual(GitScripts.parseBranches(try sh(GitScripts.branches(folder: path("one"))).out, current: snapshot.branch).sorted(), ["main", "origin/feature/new", "origin/main"])
    }

    /// A rebase that stops on a conflict: the stop is seen, it cannot go on while the
    /// marks are in the file, it goes on when they are gone, and it can be given up.
    func testRebase() throws {
        try makeClone()
        try sh("cd '\(root.path)' && git clone -q server.git two 2>/dev/null && cd two && git checkout -q main 2>/dev/null && printf 'theirs\\n' > keep.txt && git commit -q -am 'Their change' && git push -q 2>/dev/null")
        try sh("cd '\(path("one"))' && git checkout -q -b work && printf 'ours\\n' > keep.txt && git commit -q -am 'Our change'")

        let stopped = try sh(GitScripts.rebase(folder: path("one"), onto: "origin/main"))
        XCTAssertNotEqual(stopped.code, 0)
        var snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one"))).out))
        XCTAssertEqual(snapshot.operation, .rebase)
        XCTAssertEqual(snapshot.changes.first?.kind, .conflicted)
        XCTAssertEqual(snapshot.rebasing, "work")
        let refused = try sh(GitScripts.continueRebase(folder: path("one")))
        XCTAssertNotEqual(refused.code, 0)
        XCTAssertTrue(refused.out.contains("keep.txt"))

        XCTAssertEqual(try sh(GitScripts.abort(folder: path("one"), operation: .rebase)).code, 0)
        snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one"))).out))
        XCTAssertNil(snapshot.operation)
        XCTAssertEqual(snapshot.branch, "work")

        XCTAssertNotEqual(try sh(GitScripts.rebase(folder: path("one"), onto: "origin/main")).code, 0)
        try sh("cd '\(path("one"))' && printf 'both\\n' > keep.txt")
        let went = try sh(GitScripts.continueRebase(folder: path("one")))
        XCTAssertEqual(went.code, 0, went.out)
        snapshot = try XCTUnwrap(GitScripts.parseStatus(try sh(GitScripts.status(folder: path("one"))).out))
        XCTAssertNil(snapshot.operation)
        XCTAssertEqual(GitScripts.parseLog(try sh(GitScripts.log(folder: path("one"), skip: 0)).out).commits.map(\.subject), ["Our change", "Their change", "First commit"])
    }

    /// Names that go into a shell line are checked first.
    func testNames() {
        XCTAssertTrue(GitScripts.isHash("0a1b2c3d4e5f60718293a4b5c6d7e8f901234567"))
        XCTAssertFalse(GitScripts.isHash("HEAD; rm -rf x"))
        XCTAssertTrue(GitScripts.isReference("origin/feature/x-1"))
        XCTAssertFalse(GitScripts.isReference("--exec=boom"))
        XCTAssertFalse(GitScripts.isReference("a b"))
        XCTAssertFalse(GitScripts.isReference("it's"))
        XCTAssertEqual(GitScripts.parseBranches("origin/main\nwork\norigin/HEAD\norigin/main\nmain\n", current: "work"), ["origin/main", "main"])
    }
}
