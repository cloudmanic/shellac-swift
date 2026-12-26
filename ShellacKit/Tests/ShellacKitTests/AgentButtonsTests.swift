//
// AgentButtonsTests.swift
// Shellac
//
// Created on 2026-12-26.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
import ShellacProtocol
import ShellacTransport
@testable import ShellacSession

/// Tests for the answer buttons an agent offers.
final class AgentButtonsTests: XCTestCase {
    /// Builds a terminal with an agent in a state and a label value.
    private func terminal(_ state: String?, _ value: String?) -> Terminal {
        Terminal(address: "t1", labels: value.map { [AgentButtons.label: $0] }, status: state.map { TerminalStatus(state: $0) })
    }

    /// A list gives one button for each text, in its order.
    func testReadsAList() {
        XCTAssertEqual(AgentButtons.parse(#"["Yes","No","Don't \"merge\" ✅"]"#), ["Yes", "No", #"Don't "merge" ✅"#])
    }

    /// No label, an empty one and a broken one give no buttons.
    func testNoButtons() {
        for value in [nil, "", "[]", "[\"Yes\"", "[1,2]", "   "] as [String?] {
            XCTAssertEqual(AgentButtons.parse(value), [], value ?? "nil")
        }
    }

    /// A value that is not a list is one button.
    func testPlainTextIsOneButton() {
        XCTAssertEqual(AgentButtons.parse("Merge"), ["Merge"])
    }

    /// Only the first four show. Texts that repeat, are too long, or have a second line do not.
    func testLimits() {
        XCTAssertEqual(AgentButtons.parse(#"["1","2","3","4","5"]"#), ["1", "2", "3", "4"])
        let longest = String(repeating: "a", count: 30)
        XCTAssertEqual(AgentButtons.parse(#"["\#(longest)","\#(longest)b","One\nTwo","Yes"," Yes ",""]"#), [longest, "Yes"])
    }

    /// Buttons show only while an agent is there and can take an answer.
    func testShowsOnlyWhenAnAgentCanAnswer() {
        for state in ["done", "idle", "error"] { XCTAssertEqual(terminal(state, #"["Merge"]"#).offeredButtons, ["Merge"], state) }
        for state in ["working", "blocked", nil] { XCTAssertEqual(terminal(state, #"["Merge"]"#).offeredButtons, [], state ?? "nil") }
        XCTAssertEqual(terminal("done", nil).offeredButtons, [])
        var finished = terminal("done", #"["Merge"]"#)
        finished.state = "finished"
        XCTAssertEqual(finished.offeredButtons, [])
    }

    /// A turn starts when an agent at rest begins to work, and not after a permission question.
    func testTurnStart() {
        XCTAssertTrue(AgentButtons.startsTurn(from: .done, to: .working))
        XCTAssertTrue(AgentButtons.startsTurn(from: .idle, to: .working))
        XCTAssertTrue(AgentButtons.startsTurn(from: nil, to: .working))
        XCTAssertFalse(AgentButtons.startsTurn(from: .blocked, to: .working))
        XCTAssertFalse(AgentButtons.startsTurn(from: .working, to: .working))
        XCTAssertFalse(AgentButtons.startsTurn(from: .working, to: .done))
    }

    /// Any message answers the agent. A slash command does so only when it is a button.
    func testWhatCountsAsAnAnswer() {
        XCTAssertTrue(AgentButtons.isAnswer("Merge", to: ["Merge"]))
        XCTAssertTrue(AgentButtons.isAnswer("Do something else", to: ["Merge"]))
        XCTAssertTrue(AgentButtons.isAnswer("/compact", to: ["/compact"]))
        XCTAssertFalse(AgentButtons.isAnswer("/model", to: ["Merge"]))
    }

    /// Runs two devices on a real Core: a label one of them sets shows on both, an answer
    /// takes it away from both, and an answer that fails puts it back.
    @MainActor
    func testTwoDevicesShareTheButtons() async throws {
        guard TransportFactory.localCoreBinary() != nil else { throw XCTSkip("Herdr Core is not installed") }
        let devices = (0..<2).map { index in
            MachineSession(id: "device-\(index)") { try TransportFactory.make(target: .local, session: LiveCoreTests.session) }
        }
        struct TooLate: Error { var what: String }
        /// Waits until something is true, or ends the test.
        func wait(_ what: String, until done: () -> Bool) async throws {
            for _ in 0..<80 where !done() { try await Task.sleep(nanoseconds: 100_000_000) }
            guard done() else { throw TooLate(what: what) }
        }
        devices.forEach { $0.start() }
        defer { devices.forEach { $0.stop() } }
        try await wait("both connect") { devices.allSatisfy { $0.phase == .connected } }
        // The program reports what an agent reports: it works for each line it reads, then is done.
        let report = #"printf '\033]7501;state=done:app=test\007'; while read -r line; do printf '\033]7501;state=working:app=test\007'; sleep 1; printf '\033]7501;state=done:app=test\007'; done"#
        let term = try await devices[0].runTerminal(argv: ["/bin/sh", "-c", report], cwd: "/tmp", labels: ["shellac.test": "1"], keep: false)
        let address = term.address
        /// The value of the buttons label as each device knows it.
        func labels() -> [String?] { devices.map { $0.terminals[address]?.labels?[AgentButtons.label] } }
        let value = #"["Merge","Not yet"]"#

        try await devices[0].setLabels(address, [AgentButtons.label: value])
        try await wait("both show the buttons") { labels() == [value, value] }

        struct Failed: Error {}
        do {
            try await devices[1].answer(address, with: "Merge") {
                XCTAssertNil(devices[1].terminals[address]?.labels?[AgentButtons.label], "gone before the text is sent")
                throw Failed()
            }
            XCTFail("the error must reach the caller")
        } catch is Failed {}
        try await wait("a failed answer puts them back") { labels() == [value, value] }

        try await devices[1].answer(address, with: "/model") {}
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(labels(), [value, value], "a command is no answer")

        try await devices[1].answer(address, with: "Merge") {}
        try await wait("an answer takes them from both") { labels() == [nil, nil] }

        // A turn that starts in the terminal itself takes old buttons away too.
        try await wait("the agent is done") { devices.allSatisfy { $0.terminals[address]?.agentState == .done } }
        try await devices[0].setLabels(address, [AgentButtons.label: value])
        try await wait("both show the buttons again") { devices.allSatisfy { $0.terminals[address]?.offeredButtons == ["Merge", "Not yet"] } }
        _ = try await devices[0].call("terminal.keys", ["terminal": .string(address), "keys": ["enter"]])
        try await wait("a new turn takes them from both") { labels() == [nil, nil] }

        try? await devices[0].killTerminal(address)
        try? await devices[0].removeTerminal(address)
    }
}
