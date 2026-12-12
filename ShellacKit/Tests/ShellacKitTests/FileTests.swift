//
// FileTests.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacFiles
import ShellacLayout
@testable import ShellacTransport

/// Tests for listing folders, finding files and naming a file's language.
final class FileTests: XCTestCase {
    /// Runs shell lines the way Core does and returns what they printed.
    private func run(_ script: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Makes a folder of test files and returns it.
    private func makeTree() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-files-\(UUID().uuidString)")
        for path in ["src/app/Main.swift", "src/it's here/notes.md", "README.md", ".gitignore", ".git/config", "zeta.txt", "Alpha.txt"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
        return root
    }

    /// The listing script against real folders: order, hidden names, odd names, missing folders.
    func testListScriptAgainstFiles() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        let odd = root.path + "/src/it's here"
        let found = FileBrowser.parseListing(try run(FileBrowser.listScript(folders: [root.path, odd, root.path + "/empty", root.path + "/nope"])))

        XCTAssertEqual(found[root.path]??.map(\.name), ["empty", "src", ".gitignore", "Alpha.txt", "README.md", "zeta.txt"])
        XCTAssertEqual(found[root.path]??.first?.isDirectory, true)
        XCTAssertEqual(found[odd]??.map(\.name), ["notes.md"])
        XCTAssertEqual(found[root.path + "/empty"]??.count, 0)
        XCTAssertEqual(found[root.path + "/nope"], .some(nil))
    }

    /// The search list script outside git: every file, from the folder, without git's own files.
    func testIndexScriptAgainstFiles() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = Set(try run(FileBrowser.indexScript(folder: root.path)).split(separator: "\n").map(String.init))
        XCTAssertTrue(paths.contains("src/app/Main.swift"))
        XCTAssertTrue(paths.contains("src/it's here/notes.md"))
        XCTAssertFalse(paths.contains(".git/config"))
    }

    /// A path that starts at the home folder is still one safe shell word.
    func testShellWord() {
        XCTAssertEqual(FileBrowser.shellWord("~"), "\"$HOME\"")
        XCTAssertEqual(FileBrowser.shellWord("~/a b"), "\"$HOME\"'/a b'")
        XCTAssertEqual(FileBrowser.shellWord("/a'b"), "'/a'\\''b'")
    }

    /// Search puts a match in the file name before a match in the folders.
    func testSearchOrder() {
        let paths = ["docs/model/readme.md", "App/Model/AppModel.swift", "App/Views/Model.swift", "model.txt", "App/Main.swift"]
        XCTAssertEqual(FileBrowser.search("model", in: paths), ["model.txt", "App/Views/Model.swift", "App/Model/AppModel.swift", "docs/model/readme.md"])
        XCTAssertEqual(FileBrowser.search("apmo", in: paths).first, "App/Model/AppModel.swift")
        XCTAssertEqual(FileBrowser.search("zzz", in: paths), [])
        XCTAssertEqual(FileBrowser.search("  ", in: paths), [])
    }

    /// The language comes from the file's name.
    func testLanguage() {
        XCTAssertEqual(FileBrowser.language(forFile: "AppModel.swift"), "swift")
        XCTAssertEqual(FileBrowser.language(forFile: "Dockerfile.prod"), "dockerfile")
        XCTAssertEqual(FileBrowser.language(forFile: "Makefile"), "makefile")
        XCTAssertEqual(FileBrowser.language(forFile: "index.TSX"), "typescript")
        XCTAssertEqual(FileBrowser.language(forFile: ".env.local"), "bash")
        XCTAssertNil(FileBrowser.language(forFile: "LICENSE"))
        XCTAssertTrue(FileBrowser.isPicture("logo.PNG"))
        XCTAssertFalse(FileBrowser.isPicture("logo.svg"))
    }

    /// Versions are compared as numbers, part by part.
    func testCoreVersions() {
        XCTAssertTrue(CoreInstaller.isOlder("0.1.9", than: "0.1.10"))
        XCTAssertTrue(CoreInstaller.isOlder("hc 0.1.23", than: "0.2.0"))
        XCTAssertFalse(CoreInstaller.isOlder("0.1.23", than: "0.1.23"))
        XCTAssertFalse(CoreInstaller.isOlder("0.2.0", than: "0.1.99"))
        XCTAssertEqual(CoreInstaller.parseLatest(Data(#"{"version":"0.1.23","generation":1}"#.utf8)), "0.1.23")
        XCTAssertNil(CoreInstaller.parseLatest(Data("oops".utf8)))
    }

    /// A remote machine gets the install line through ssh, with no question asked.
    func testCoreInstallCommand() {
        let remote = CoreInstaller.command(for: .ssh(host: "box"))
        XCTAssertEqual(remote.executable.path, "/usr/bin/ssh")
        XCTAssertEqual(Array(remote.arguments.suffix(2)), ["box", CoreInstaller.installLine])
        XCTAssertTrue(remote.arguments.contains("BatchMode=yes"))
        XCTAssertEqual(CoreInstaller.command(for: .local).arguments, ["-c", CoreInstaller.installLine])
        XCTAssertEqual(CoreInstaller.restartLine(session: nil), "PATH=\"$HOME/.local/bin:$PATH\"; hc server restart")
        XCTAssertEqual(CoreInstaller.restartLine(session: "work"), "PATH=\"$HOME/.local/bin:$PATH\"; HC_SESSION='work' hc server restart")
    }

    /// Dragging a tab: the slot under the pointer, the new order, and the drop line.
    func testTabOrder() {
        let spans: [ClosedRange<Double>] = [0...100, 104...204, 208...308]
        XCTAssertEqual(TabOrder.slot(at: 10, spans: spans), 0)
        XCTAssertEqual(TabOrder.slot(at: 60, spans: spans), 1)
        XCTAssertEqual(TabOrder.slot(at: 400, spans: spans), 3)
        XCTAssertFalse(TabOrder.changes(from: 1, toSlot: 1))
        XCTAssertFalse(TabOrder.changes(from: 1, toSlot: 2))
        XCTAssertEqual(TabOrder.moved(["a", "b", "c"], from: 0, toSlot: 3), ["b", "c", "a"])
        XCTAssertEqual(TabOrder.moved(["a", "b", "c"], from: 2, toSlot: 0), ["c", "a", "b"])
        XCTAssertEqual(TabOrder.moved(["a", "b", "c"], from: 0, toSlot: 2), ["b", "a", "c"])
        XCTAssertEqual(TabOrder.moved(["a", "b", "c"], from: 1, toSlot: 2), ["a", "b", "c"])
        XCTAssertEqual(TabOrder.lineX(slot: 1, spans: spans, edge: 2), 102)
        XCTAssertEqual(TabOrder.lineX(slot: 0, spans: spans, edge: 2), -2)
        XCTAssertEqual(TabOrder.lineX(slot: 3, spans: spans, edge: 2), 310)
    }

    /// A new pane can go before its target, for Split Left and Split Up.
    func testSplitBefore() {
        let first = Pane(), second = Pane(), third = Pane()
        let two = PaneNode.pane(first).splitting(pane: first.id, axis: .horizontal, newPane: second, before: true)
        XCTAssertEqual(two.paneIDs, [second.id, first.id])
        let three = two.splitting(pane: first.id, axis: .horizontal, newPane: third, before: true)
        XCTAssertEqual(three.paneIDs, [second.id, third.id, first.id])
    }

    /// The git reader against real checkouts: a branch, commits ahead and behind, a
    /// checkout with no server, and a folder that is not a checkout.
    func testGitProbe() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("plain"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let setup = """
        cd '\(root.path)' && export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
        git init -q --bare server.git && git clone -q server.git one 2>/dev/null && cd one && git checkout -q -b main
        git commit -q --allow-empty -m a && git push -q -u origin main 2>/dev/null && cd ..
        git clone -q server.git two 2>/dev/null && cd two && git checkout -q main 2>/dev/null
        git commit -q --allow-empty -m b && git commit -q --allow-empty -m c && git push -q 2>/dev/null && cd ..
        cd one && git fetch -q && git commit -q --allow-empty -m d && cd ..
        git init -q alone && cd alone && git checkout -q -b feature/x && git commit -q --allow-empty -m e
        """
        func sh(_ line: String) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", line]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        _ = try sh(setup)
        let folders = ["one", "two", "alone", "plain", "missing"].map { root.appendingPathComponent($0).path }
        let found = GitProbe.parse(try sh(GitProbe.script(folders: folders)))
        XCTAssertEqual(found[folders[0]], GitStatus(branch: "main", ahead: 1, behind: 2))
        XCTAssertEqual(found[folders[1]], GitStatus(branch: "main", ahead: 0, behind: 0))
        XCTAssertEqual(found[folders[2]], GitStatus(branch: "feature/x", ahead: 0, behind: 0))
        XCTAssertNil(found[folders[3]])
        XCTAssertNil(found[folders[4]])
    }

    /// The machine links: names, reading a probe, and the plan that adds reachable peers
    /// and removes only what Shellac added.
    func testMachineLinks() {
        XCTAssertEqual(MachineLinks.name(for: "This Mac"), "this-mac")
        XCTAssertEqual(MachineLinks.name(for: " Stowe (old) "), "stowe-old")
        XCTAssertEqual(MachineLinks.name(for: "!!"), "machine")
        let output = [
            "HPSELF\trager.localdomain",
            "HPOWN\tstowe gone moved ",
            "HPLIST\t{\"machines\":[{\"name\":\"gladly\",\"target\":\"gladly\"},{\"name\":\"stowe\",\"target\":\"stowe\"},{\"name\":\"gone\",\"target\":\"gone\"},{\"name\":\"moved\",\"target\":\"old\"},{\"name\":\"hand\",\"target\":\"byhand\"}]}",
            "HPTRY\tstowe\t0\tstowe.localdomain",
            "HPTRY\tautumn\t255\tPermission denied (publickey).",
        ].joined(separator: "\n")
        let probe = MachineLinks.parseProbe(output)
        XCTAssertEqual(probe.host, "rager.localdomain")
        XCTAssertEqual(probe.owned, ["stowe", "gone", "moved"])
        XCTAssertEqual(probe.known["moved"], "old")
        XCTAssertEqual(probe.live, [])
        var busy = probe
        busy.live = ["stowe", "moved"]
        XCTAssertEqual(MachineLinks.untested(probe: busy, peers: [LinkPeer(name: "stowe", address: "stowe"), LinkPeer(name: "moved", address: "new"), LinkPeer(name: "autumn", address: "autumn")]).map(\.name), ["moved", "autumn"])
        XCTAssertEqual(probe.tries["autumn"], .init(code: 255, text: "Permission denied (publickey)."))
        let peers = [LinkPeer(name: "stowe", address: "stowe"), LinkPeer(name: "autumn", address: "autumn"), LinkPeer(name: "moved", address: "new"),
                     LinkPeer(name: "other", address: "byhand"), LinkPeer(name: "fresh", address: "fresh", session: "s 1")]
        let plan = MachineLinks.plan(probe: probe, peers: peers, reachable: ["stowe", "moved", "other", "fresh"])
        XCTAssertEqual(plan.remove, ["gone", "moved"])
        XCTAssertEqual(plan.add.map(\.name), ["moved", "fresh"])
        let script = MachineLinks.applyScript(remove: plan.remove, add: plan.add, session: "test")
        XCTAssertTrue(script.contains("r 'gone'"))
        XCTAssertTrue(script.contains("a 'fresh' 'fresh' --session 's 1'"))
        XCTAssertTrue(script.contains("HC_SESSION='test'"))
        XCTAssertTrue(script.contains("$d/test\""))
        XCTAssertTrue(MachineLinks.probeScript(peers: peers, session: nil).contains("$d/default\""))
        XCTAssertEqual(MachineLinks.parseApply("HPADD\tmoved\t0\tok\nHPADD\tfresh\t1\ttoo old"), ["fresh": "too old"])
        XCTAssertTrue(MachineLinks.advice(error: "Host key verification failed.", from: "Stowe", to: "Autumn", address: "autumn").contains("ssh autumn"))
    }
}
