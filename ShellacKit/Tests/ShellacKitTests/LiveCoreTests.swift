//
// LiveCoreTests.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
import ShellacProtocol
import ShellacTransport
@testable import ShellacSession

/// Tests that talk to a real Core on this Mac, in its own session so the person's real
/// terminals are never touched. They are skipped when Core is not installed.
final class LiveCoreTests: XCTestCase {
    static let session = "shellac-test"

    /// Builds a session bound to the test Core session.
    @MainActor
    func makeSession() throws -> MachineSession {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        return MachineSession(id: "test") {
            try TransportFactory.make(target: .local, session: Self.session)
        }
    }

    /// Waits until the session reports connected, or fails the test.
    @MainActor
    func waitConnected(_ session: MachineSession) async throws {
        for _ in 0..<100 {
            if session.phase == .connected { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("never connected: \(session.phase)")
    }

    /// Connects, starts a terminal, attaches, types a command and sees its output come back.
    @MainActor
    func testRunAttachAndType() async throws {
        let session = try makeSession()
        session.start()
        try await waitConnected(session)
        XCTAssertNotNil(session.hello)

        let term = try await session.runTerminal(cwd: "/tmp", labels: ["shellac.test": "1"], cols: 80, rows: 24, keep: false)
        let stream = try await session.attach(term.address, cols: 80, rows: 24)
        let collected = Collected()
        stream.onEvent { event in
            if case .data(let d) = event {
                collected.append(d)
                stream.acknowledge(bytes: d.count)
            }
        }
        stream.send(Data("echo shellac-$((6*7))-ok\n".utf8))
        var seen = false
        for _ in 0..<50 {
            if collected.text.contains("shellac-42-ok") { seen = true; break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(seen, "output was: \(collected.text.suffix(300))")
        stream.close()
        try await session.killTerminal(term.address)
        try? await session.removeTerminal(term.address)
        session.stop()
    }

    /// Writes a document, reads it back, and checks that a stale write is refused.
    @MainActor
    func testDocumentsAndExec() async throws {
        let session = try makeSession()
        session.start()
        try await waitConnected(session)

        let name = "shellac-test-doc"
        let before = try await session.getDocument(name)
        let v2 = try await session.setDocument(name, value: ["hello": "world"], version: before.version)
        let read = try await session.getDocument(name)
        XCTAssertEqual(read.value?["hello"]?.stringValue, "world")
        XCTAssertEqual(read.version, v2)
        do {
            _ = try await session.setDocument(name, value: ["x": 1], version: before.version)
            XCTFail("stale write should fail")
        } catch let error as RPCError {
            XCTAssertEqual(error.kind, "conflict")
        }

        let result = try await session.exec(line: "echo exec-works")
        XCTAssertEqual(result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines), "exec-works")
        session.stop()
    }

    /// A machine that cannot be reached must report a failure and keep retrying, not hang.
    @MainActor
    func testUnreachableHostReportsFailure() async throws {
        let session = MachineSession(id: "bad") {
            try TransportFactory.make(target: .ssh(host: "shellac-no-such-host.invalid"), session: nil)
        }
        session.start()
        var failure: ConnectFailure?
        for _ in 0..<150 {
            if case .waiting(let f, _) = session.phase { failure = f; break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        session.stop()
        guard case .unreachable = failure else { return XCTFail("got \(String(describing: failure))") }
    }
}

/// Collects stream output across threads for assertions.
final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    /// Adds bytes.
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }

    /// Everything collected so far, as text.
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

import ShellacLayout
import ShellacWorktrees

/// Live tests for the layout document and worktrees, in the same private Core session.
final class LiveLayoutTests: XCTestCase {
    /// Two stores on the same Core: a change saved by one reaches the other, and edits made
    /// by both at once are both kept.
    @MainActor
    func testTwoClientsShareTheLayout() async throws {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        func make(_ id: String) -> MachineSession {
            MachineSession(id: id) { try TransportFactory.make(target: .local, session: LiveCoreTests.session) }
        }
        let s1 = make("a"), s2 = make("b")
        let store1 = LayoutStore(session: s1), store2 = LayoutStore(session: s2)
        s1.start(); s2.start()
        for _ in 0..<100 where !(store1.loaded && store2.loaded) { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(store1.loaded && store2.loaded)

        // Start from a clean document so earlier runs do not affect the counts.
        store1.mutate { $0 = LayoutDocument() }
        await store1.flush()
        for _ in 0..<60 where !store2.document.spaces.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }

        let one = Space(name: "One", project: "P", cwd: "/tmp")
        let two = Space(name: "Two", project: "P", cwd: "/tmp")
        store1.mutate { $0.spaces.append(one) }
        store2.mutate { $0.spaces.append(two) }
        await store1.flush()
        await store2.flush()
        for _ in 0..<80 where !(store1.document.spaces.count == 2 && store2.document.spaces.count == 2) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(Set(store1.document.spaces.map(\.name)), ["One", "Two"])
        XCTAssertEqual(Set(store2.document.spaces.map(\.name)), ["One", "Two"])

        store1.mutate { $0 = LayoutDocument() }
        await store1.flush()
        s1.stop(); s2.stop()
    }

    /// A copy kept on the device shows until the first read from Core replaces it, and a
    /// copy offered after that is ignored.
    @MainActor
    func testRestoredCopyShowsUntilCoreAnswers() async throws {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        let session = MachineSession(id: "restore") { try TransportFactory.make(target: .local, session: LiveCoreTests.session) }
        let store = LayoutStore(session: session)
        var saved = LayoutDocument()
        saved.spaces.append(Space(name: "Saved On Device", project: "P", cwd: "/tmp"))
        store.restore(saved)
        XCTAssertEqual(store.document.spaces.map(\.name), ["Saved On Device"])
        XCTAssertFalse(store.loaded)

        session.start()
        for _ in 0..<100 where !store.loaded { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(store.loaded)
        XCTAssertFalse(store.document.spaces.contains { $0.name == "Saved On Device" })

        store.restore(saved)
        XCTAssertFalse(store.document.spaces.contains { $0.name == "Saved On Device" })
        session.stop()
    }

    /// A rename made while another client keeps saving its own changes is still there at the
    /// end, on both clients.
    @MainActor
    func testRenameSurvivesAnotherClientsWrites() async throws {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        func make(_ id: String) -> MachineSession {
            MachineSession(id: id) { try TransportFactory.make(target: .local, session: LiveCoreTests.session) }
        }
        let s1 = make("a"), s2 = make("b")
        let store1 = LayoutStore(session: s1), store2 = LayoutStore(session: s2)
        s1.start(); s2.start()
        for _ in 0..<100 where !(store1.loaded && store2.loaded) { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(store1.loaded && store2.loaded)

        let space = Space(name: "S", project: "P", cwd: "/tmp")
        let tabID = space.tabs[0].id
        store1.mutate { $0 = LayoutDocument(); $0.spaces.append(space) }
        await store1.flush()
        for _ in 0..<80 where store2.document.spaces.count != 1 { try await Task.sleep(nanoseconds: 50_000_000) }

        for round in 0..<25 {
            let name = "Name \(round)"
            // The other client is busy, and this client makes two changes close together.
            store2.mutate { $0.updateSpace(space.id) { $0.cwd = "/tmp/\(round)" } }
            store2.mutate { $0.updateSpace(space.id) { $0.project = "P\(round)" } }
            try await Task.sleep(nanoseconds: UInt64(round % 5) * 2_000_000)
            store1.mutate { $0.updateSpace(space.id) { $0.name = "Space \(round)" } }
            store1.mutate { $0.updateTab(space: space.id, tab: tabID) { $0.name = name } }
            await store1.flush()
            await store2.flush()
            for _ in 0..<80 where store2.document.spaces.first?.tabs.first?.name != name { try await Task.sleep(nanoseconds: 25_000_000) }
            XCTAssertEqual(store1.document.spaces.first?.tabs.first?.name, name)
            XCTAssertEqual(store2.document.spaces.first?.tabs.first?.name, name)
            XCTAssertEqual(store1.document.spaces.first?.name, "Space \(round)")
        }

        store1.mutate { $0 = LayoutDocument() }
        await store1.flush()
        s1.stop(); s2.stop()
    }

    /// Creates a real repository, makes a worktree in the Shellac folder, then removes it.
    @MainActor
    func testWorktreeCreateAndRemove() async throws {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        let session = MachineSession(id: "wt") { try TransportFactory.make(target: .local, session: LiveCoreTests.session) }
        session.start()
        for _ in 0..<100 where session.phase != .connected { try await Task.sleep(nanoseconds: 50_000_000) }

        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-repo-\(UUID().uuidString.prefix(8))").path
        let setup = try await session.exec(line: "mkdir -p '\(repo)' && cd '\(repo)' && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init")
        XCTAssertTrue(setup.succeeded, setup.stderrText)

        let service = WorktreeService(session: session)
        let root = await service.repoRoot(for: repo)
        XCTAssertEqual(root.map { ($0 as NSString).resolvingSymlinksInPath }, (repo as NSString).resolvingSymlinksInPath)
        let nonRepo = await service.repoRoot(for: "/")
        XCTAssertNil(nonRepo)

        let made = try await service.create(repoRoot: root!, branch: "feature/shellac test".replacingOccurrences(of: " ", with: "-"), base: nil)
        XCTAssertTrue(made.path.contains("/.shellac/worktrees/"))
        XCTAssertTrue(made.path.hasSuffix("/feature-shellac-test"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.path))
        let fromWorktree = await service.repoRoot(for: made.path)
        XCTAssertEqual(fromWorktree, root, "a worktree resolves to the main checkout")

        let dirtyBefore = await service.hasUncommittedChanges(path: made.path)
        XCTAssertFalse(dirtyBefore)
        try await service.remove(repoRoot: root!, path: made.path, force: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.path))
        let branches = try await service.branches(repoRoot: root!)
        XCTAssertTrue(branches.contains("feature/shellac-test"), "the branch is kept")

        _ = try? await session.exec(argv: ["rm", "-rf", repo, (made.path as NSString).deletingLastPathComponent])
        session.stop()
    }
}

/// Live tests of the real SSH path, against this Mac's own SSH server. Skipped when this Mac
/// does not accept SSH logins by key.
final class LiveSSHTests: XCTestCase {
    static let options = "-o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no -o LogLevel=ERROR"

    /// True when `ssh localhost` works without asking anything.
    func sshAvailable() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = Self.options.split(separator: " ").map(String.init) + ["-o", "BatchMode=yes", "-o", "ConnectTimeout=4", "localhost", "true"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Connects over SSH, runs a terminal, then cuts the SSH process and checks that the
    /// session reconnects by itself and the terminal is still there.
    @MainActor
    func testSSHConnectAndReconnect() async throws {
        guard sshAvailable() else { throw XCTSkip("ssh localhost is not available") }
        let session = MachineSession(id: "ssh") {
            try TransportFactory.make(target: .ssh(host: "localhost"), session: "shellac-test-ssh", extraEnvironment: ["SHELLAC_SSH_OPTIONS": Self.options])
        }
        session.start()
        for _ in 0..<150 where session.phase != .connected { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(session.phase, .connected)
        let firstEpoch = session.epoch

        let term = try await session.runTerminal(cwd: "/tmp", labels: ["shellac.test": "ssh"], cols: 80, rows: 24)
        let stream = try await session.attach(term.address, cols: 80, rows: 24)
        let collected = Collected()
        stream.onEvent { if case .data(let d) = $0 { collected.append(d); stream.acknowledge(bytes: d.count) } }
        stream.send(Data("echo ssh-$((40+2))\n".utf8))
        for _ in 0..<50 where !collected.text.contains("ssh-42") { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(collected.text.contains("ssh-42"))

        // Cut the line the way a network drop would: the SSH process dies under us.
        let kill = Process()
        kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        kill.arguments = ["-f", "HC_SESSION='shellac-test-ssh' exec hc connect"]
        try kill.run()
        kill.waitUntilExit()

        for _ in 0..<50 where session.phase == .connected { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertNotEqual(session.phase, .connected, "the drop was noticed")
        for _ in 0..<150 where session.phase != .connected { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(session.phase, .connected, "it reconnected by itself")
        XCTAssertGreaterThan(session.epoch, firstEpoch)
        XCTAssertNotNil(session.terminals[term.address], "the terminal survived the drop")

        // The same terminal can be attached again and still holds its screen.
        let again = try await session.attach(term.address, cols: 80, rows: 24)
        let repaint = Collected()
        again.onEvent { if case .data(let d) = $0 { repaint.append(d); again.acknowledge(bytes: d.count) } }
        for _ in 0..<50 where !repaint.text.contains("ssh-42") { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(repaint.text.contains("ssh-42"), "the screen was repainted after reconnect")

        again.close()
        try await session.killTerminal(term.address)
        session.stop()
    }

    /// A status report from a program reaches the session as a status change.
    @MainActor
    func testAgentStatusEvents() async throws {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        let session = MachineSession(id: "status") { try TransportFactory.make(target: .local, session: LiveCoreTests.session) }
        session.start()
        for _ in 0..<100 where session.phase != .connected { try await Task.sleep(nanoseconds: 50_000_000) }
        let term = try await session.runTerminal(cwd: "/tmp", labels: [:], cols: 80, rows: 24, keep: false)
        let stream = try await session.attach(term.address, cols: 80, rows: 24)
        stream.onEvent { if case .data(let d) = $0 { stream.acknowledge(bytes: d.count) } }

        // Core drops a status when its program ends, so the reports come from one program
        // that stays running, as a real agent does.
        let script = "printf '\\033]7501;state=working:app=claude-code\\033\\\\'; sleep 2; printf '\\033]7501;state=blocked:kind=permission:app=claude-code\\033\\\\'; sleep 30"
        stream.send(Data("sh -c \"\(script)\"\n".utf8))
        for _ in 0..<50 where session.terminals[term.address]?.agentState != .working { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(session.terminals[term.address]?.agentState, .working)
        XCTAssertEqual(session.terminals[term.address]?.status?.app, "claude-code")

        for _ in 0..<50 where session.terminals[term.address]?.agentState != .blocked { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(session.terminals[term.address]?.agentState, .blocked)
        XCTAssertEqual(session.terminals[term.address]?.turn, 1, "leaving `working` ends a turn")

        stream.close()
        try await session.killTerminal(term.address)
        session.stop()
    }
}
