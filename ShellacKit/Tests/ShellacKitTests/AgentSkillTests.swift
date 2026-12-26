//
// AgentSkillTests.swift
// Shellac
//
// Created on 2026-12-26.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
import ShellacSession
import ShellacTransport
@testable import ShellacFiles

/// Tests for the skill the app puts on machines, and for the script in it.
final class AgentSkillTests: XCTestCase {
    /// The skill in this repository, which the apps carry.
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("skills/shellac")

    private var home: URL!

    /// Makes an empty home folder for a test.
    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("shellac skill's test \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    /// Removes the test's home folder.
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    /// The skill in the repository can be read, and its version file comes last.
    func testReadsTheRealSkill() throws {
        let skill = try XCTUnwrap(AgentSkill(folder: Self.folder))
        XCTAssertEqual(skill.version.split(separator: ".").count, 3)
        XCTAssertEqual(skill.files.map(\.name), ["buttons.sh", "rule.md", "SKILL.md"])
        XCTAssertTrue(try XCTUnwrap(skill.files.first { $0.name == AgentSkill.ruleFile }).text.contains(AgentSkill.ruleMark))
        XCTAssertNil(AgentSkill(folder: home))
    }

    /// The version comes only from the block at the top.
    func testVersion() {
        XCTAssertEqual(AgentSkill.version(in: "---\nname: x\nmetadata:\n  version: \"1.2.3\"\n---\n"), "1.2.3")
        XCTAssertNil(AgentSkill.version(in: "---\nname: x\n---\nversion: 9\n"))
        XCTAssertNil(AgentSkill.version(in: "version: 9\n"))
    }

    /// What a machine prints tells if the skill is missing, old, or as new as the app's own.
    func testState() throws {
        var skill = try XCTUnwrap(AgentSkill(folder: Self.folder))
        skill.version = "1.2.0"
        /// A printed skill file with a version.
        func printed(_ version: String) -> String { "agent\n---\nversion: \(version)\n---\n" }
        XCTAssertEqual(skill.state(from: ""), .noAgent)
        XCTAssertEqual(skill.state(from: "agent\n"), .missing)
        XCTAssertEqual(skill.state(from: "agent\nno version here"), .outdated("0"))
        XCTAssertEqual(skill.state(from: printed("1.1.9")), .outdated("1.1.9"))
        XCTAssertEqual(skill.state(from: printed("1.2.0")), .current("1.2.0"))
        XCTAssertEqual(skill.state(from: printed("1.10.0")), .current("1.10.0"))
    }

    /// Installs over a real Core into the test's own home folder, first new and then as an update.
    @MainActor
    func testInstallsOnAMachine() async throws {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        let skill = try XCTUnwrap(AgentSkill(folder: Self.folder))
        let session = MachineSession(id: "skill") { try TransportFactory.make(target: .local, session: "shellac-test") }
        session.start()
        for _ in 0..<100 where session.phase != .connected { try await Task.sleep(nanoseconds: 100_000_000) }
        defer { session.stop() }

        var state = try await skill.check(on: session, home: home.path)
        XCTAssertEqual(state, .noAgent)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        state = try await skill.check(on: session, home: home.path)
        XCTAssertEqual(state, .missing)
        state = try await skill.install(on: session, home: home.path)
        XCTAssertEqual(state, .current(skill.version))
        let installed = home.appendingPathComponent(".claude/skills/shellac")
        let rule = home.appendingPathComponent(AgentSkill.rulePath)
        for file in skill.files {
            let place = file.name == AgentSkill.ruleFile ? rule : installed.appendingPathComponent(file.name)
            XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), file.text, file.name)
        }

        try "---\nversion: 0.0.1\n---\n".write(to: installed.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        state = try await skill.check(on: session, home: home.path)
        XCTAssertEqual(state, .outdated("0.0.1"))
        state = try await skill.install(on: session, home: home.path)
        XCTAssertEqual(state, .current(skill.version))

        // Without its rule the skill does not work, so it is offered again.
        try FileManager.default.removeItem(at: rule)
        state = try await skill.check(on: session, home: home.path)
        XCTAssertEqual(state, .missing)

        // A rule that the person wrote stays as it is.
        try "My own rule.".write(to: rule, atomically: true, encoding: .utf8)
        do {
            _ = try await skill.install(on: session, home: home.path)
            XCTFail("The install replaced the person's own file")
        } catch let error as AgentSkillError {
            XCTAssertTrue(error.message.contains("not from Shellac"), error.message)
        }
        XCTAssertEqual(try String(contentsOf: rule, encoding: .utf8), "My own rule.")
    }

    #if os(macOS)
    /// Runs the buttons script with a stand-in for `hc` that writes down the labels it is given.
    /// Returns what the script printed, its exit code, and the label it set.
    private func runScript(_ texts: [String], terminal: String? = "t1", inShellac: Bool = true) throws -> (said: String, code: Int32, label: String?) {
        let bin = home.appendingPathComponent(".local/bin"), log = home.appendingPathComponent("label")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: log)
        let labels = inShellac ? #"{"shellac.pane":"p1"}"# : #"{"other":"p1"}"#
        let hc = bin.appendingPathComponent("hc")
        try "#!/bin/sh\ncase \"$1\" in get) echo '{\"labels\":\(labels)}';; label) printf '%s' \"$3\" > \"$HOME/label\";; esac\n"
            .write(to: hc, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hc.path)

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [Self.folder.appendingPathComponent("buttons.sh").path] + texts
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"].merging(terminal.map { ["HC_TERMINAL_ID": $0] } ?? [:]) { $1 }
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (said, process.terminationStatus, try? String(contentsOf: log, encoding: .utf8))
    }

    /// The label the script writes reads back as the same buttons in the app.
    func testScriptWritesWhatTheAppReads() throws {
        let texts = ["Merge", #"Don't "merge" \ yet"#, "a=b & $HOME", "Größe ✅"]
        let run = try runScript(texts)
        XCTAssertEqual(run.code, 0, run.said)
        let value = try XCTUnwrap(run.label)
        XCTAssertTrue(value.hasPrefix(AgentButtons.label + "="))
        XCTAssertEqual(AgentButtons.parse(String(value.dropFirst(AgentButtons.label.count + 1))), texts)
    }

    /// With no texts the script removes the label.
    func testScriptRemovesTheButtons() throws {
        let run = try runScript([])
        XCTAssertEqual(run.code, 0, run.said)
        XCTAssertEqual(run.label, AgentButtons.label + "=")
    }

    /// The script refuses what the app would not show, with the same limits.
    func testScriptKeepsTheLimits() throws {
        let longest = String(repeating: "a", count: AgentButtons.letters)
        XCTAssertEqual(try runScript(Array(repeating: "x", count: AgentButtons.limit)).code, 0)
        XCTAssertEqual(try runScript([longest]).code, 0)
        for texts in [Array(repeating: "x", count: AgentButtons.limit + 1), [longest + "a"], ["one\ntwo"], [""], ["  "]] {
            let run = try runScript(texts)
            XCTAssertEqual(run.code, 1, "\(texts)")
            XCTAssertNil(run.label, "\(texts)")
            XCTAssertTrue(run.said.hasPrefix("No buttons were set."), run.said)
        }
    }

    /// Outside Shellac the script says so and sets nothing.
    func testScriptDoesNothingOutsideShellac() throws {
        for run in [try runScript(["Merge"], terminal: nil), try runScript(["Merge"], inShellac: false)] {
            XCTAssertEqual(run.code, 0)
            XCTAssertNil(run.label)
            XCTAssertTrue(run.said.contains("not in Shellac"), run.said)
        }
    }
    #endif
}
