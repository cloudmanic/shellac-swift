//
// UnitTests.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacProtocol
@testable import ShellacTransport
@testable import ShellacLayout
@testable import ShellacWorktrees
@testable import ShellacTheme
@testable import ShellacConfig

/// Tests that need no Core: wire format, layout tree edits, grouping, themes and config files.
final class UnitTests: XCTestCase {
    /// Frames survive being split at every possible byte boundary.
    func testFrameParserHandlesArbitrarySplits() throws {
        let frames = [
            Frame(channel: 0, kind: .data, payload: Data("{\"a\":1}".utf8)),
            Frame.resize(channel: 7, cols: 120, rows: 40),
            Frame(channel: 7, kind: .data, payload: Data(repeating: 0x41, count: 1000)),
            Frame(channel: 9, kindRaw: 99, payload: Data()),
        ]
        let wire = frames.reduce(Data()) { $0 + $1.encoded() }
        for chunk in [1, 2, 5, 9, 10, 333, wire.count] {
            var parser = FrameParser()
            var out: [Frame] = []
            var i = 0
            while i < wire.count {
                let end = min(i + chunk, wire.count)
                out += try parser.feed(wire.subdata(in: i..<end))
                i = end
            }
            XCTAssertEqual(out, frames, "chunk \(chunk)")
        }
        XCTAssertEqual(frames[1].gridSize()?.cols, 120)
        XCTAssertEqual(frames[1].gridSize()?.rows, 40)
        XCTAssertNil(frames[3].kind)
    }

    /// An oversized length is rejected instead of buffering forever.
    func testFrameParserRejectsHugePayload() {
        var bad = Data()
        bad.appendLE(UInt32(1))
        bad.append(0)
        bad.appendLE(UInt32(Frame.maxPayload + 1))
        var parser = FrameParser()
        XCTAssertThrowsError(try parser.feed(bad))
    }

    /// Responses, errors and notifications are told apart.
    func testRPCParsing() throws {
        let ok = try RPCMessage.parse(Data(#"{"jsonrpc":"2.0","id":3,"result":{"x":1}}"#.utf8))
        XCTAssertEqual(ok, .response(id: 3, result: .success(["x": 1])))
        let err = try RPCMessage.parse(Data(#"{"jsonrpc":"2.0","id":4,"error":{"code":-32000,"message":"no","data":{"kind":"conflict","hint":"h"}}}"#.utf8))
        guard case .response(4, .failure(let e)) = err else { return XCTFail() }
        XCTAssertEqual(e.kind, "conflict")
        let note = try RPCMessage.parse(Data(#"{"jsonrpc":"2.0","method":"heartbeat","params":{"seq":2}}"#.utf8))
        XCTAssertEqual(note, .notification(method: "heartbeat", params: ["seq": 2]))
    }

    /// Whole numbers are written without a fraction, which Core's integer fields require.
    func testIntegersEncodeWithoutFraction() throws {
        let data = try RPCRequest.encode(id: 1, method: "m", params: ["cols": 80])
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"cols\":80"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("80.0"))
    }

    /// A real terminal record from Core decodes, including fields we do not model.
    func testTerminalDecodes() throws {
        let json = #"{"address":"t1","argv":["/bin/zsh","-l"],"cols":80,"created_ms":1796972328285,"cwd":"/tmp","exit_code":null,"keep":false,"labels":{"shellac.pane":"abc"},"name":null,"pid":52216,"rows":24,"state":"live","status":{"state":"blocked","kind":"permission","app":"claude-code"},"title":"","turn":0,"future_field":{"x":1}}"#
        let t = try JSONDecoder().decode(Terminal.self, from: Data(json.utf8))
        XCTAssertEqual(t.agentState, .blocked)
        XCTAssertEqual(t.labels?[LayoutLabels.pane], "abc")
        XCTAssertTrue(t.isLive)
        XCTAssertEqual(t.displayName, "zsh")
    }

    /// SSH error text is sorted into the states the UI explains.
    func testFailureClassification() {
        func c(_ s: String, _ code: Int32 = 255) -> ConnectFailure { .classify(TransportClose(exitCode: code, diagnostics: s)) }
        if case .needsLogin = c("user@host: Permission denied (publickey).") {} else { XCTFail() }
        if case .needsLogin = c("Host key verification failed.") {} else { XCTFail() }
        if case .coreMissing = c("sh: hc: command not found", 127) {} else { XCTFail() }
        if case .unreachable = c("ssh: Could not resolve hostname nope: nodename nor servname provided") {} else { XCTFail() }
        if case .unreachable = c("ssh: connect to host x port 22: Operation timed out") {} else { XCTFail() }
        if case .other = c("") {} else { XCTFail() }
    }

    /// The remote command adds Core's install folder to PATH and never asks questions.
    func testSSHArguments() {
        let args = TransportFactory.sshArguments(host: "box", session: "s1")
        XCTAssertTrue(args.contains("BatchMode=yes"))
        XCTAssertEqual(args[args.count - 2], "box")
        XCTAssertTrue(args.last!.contains("HC_SESSION='s1' exec hc connect"))
        XCTAssertTrue(args.last!.contains("$HOME/.local/bin"))
    }

    /// Splitting, splitting again in the same direction, and removing keep the tree tidy.
    func testPaneTreeEdits() {
        let a = Pane(id: "a"), b = Pane(id: "b"), c = Pane(id: "c"), d = Pane(id: "d")
        var root = PaneNode.pane(a)
        root = root.splitting(pane: "a", axis: .horizontal, newPane: b)
        root = root.splitting(pane: "b", axis: .horizontal, newPane: c)
        guard case .split(let s) = root else { return XCTFail() }
        XCTAssertEqual(s.children.count, 3, "same-axis split joins the existing split")
        XCTAssertEqual(s.fractions.reduce(0, +), 1, accuracy: 0.0001)
        XCTAssertEqual(root.paneIDs, ["a", "b", "c"])

        root = root.splitting(pane: "b", axis: .vertical, newPane: d)
        XCTAssertEqual(root.paneIDs, ["a", "b", "d", "c"])

        root = root.removing(pane: "d")!
        XCTAssertEqual(root.paneIDs, ["a", "b", "c"])
        guard case .split(let s2) = root else { return XCTFail() }
        XCTAssertEqual(s2.children.count, 3, "a one-child split collapses into its child")

        root = root.removing(pane: "a")!.removing(pane: "c")!
        XCTAssertEqual(root, .pane(b))
        XCTAssertNil(root.removing(pane: "b"))
    }

    /// The layout document survives a round trip through JSON.
    func testLayoutRoundTrip() throws {
        var space = Space(name: "Web", project: "Harbor", cwd: "/code/harbor")
        space.tabs[0].root = space.tabs[0].root.splitting(pane: space.tabs[0].root.paneIDs[0], axis: .vertical, newPane: Pane())
        let doc = LayoutDocument(spaces: [space])
        let value = try JSONValue.from(doc)
        XCTAssertEqual(try value.decode(LayoutDocument.self), doc)
        XCTAssertEqual(doc.location(ofPane: space.paneIDs[1])?.space.id, space.id)
    }

    /// A browser pane keeps its page through JSON, and a document written before browser
    /// panes existed still reads, with every pane a terminal.
    func testBrowserPaneRoundTrip() throws {
        var space = Space(name: "Web", project: "Harbor", cwd: "/code/harbor")
        let tab = ShellacLayout.Tab.browser(url: "https://www.github.com/cloudmanic")
        space.tabs.append(tab)
        var doc = LayoutDocument(spaces: [space])
        XCTAssertEqual(tab.name, "github.com")
        XCTAssertEqual(try JSONValue.from(doc).decode(LayoutDocument.self), doc)

        let paneID = tab.root.paneIDs[0]
        doc.updateWeb(pane: paneID) { $0.chromeless = true }
        XCTAssertEqual(doc.web(pane: paneID)?.isChromeless, true)
        XCTAssertNil(doc.web(pane: space.paneIDs[0]), "a terminal pane has no page")
        XCTAssertEqual(doc.space(space.id)?.tabs[1].root.terminalPaneIDs, [])
        XCTAssertEqual(doc.space(space.id)?.tabs[0].root.terminalPaneIDs, space.tabs[0].root.paneIDs)

        // Changing the page of a terminal pane must not turn it into a browser.
        doc.updateWeb(pane: space.paneIDs[0]) { $0.url = "https://example.com" }
        XCTAssertNil(doc.web(pane: space.paneIDs[0]))

        let old = #"{"v":1,"spaces":[{"id":"s","name":"A","project":"","cwd":"/","tabs":[{"id":"t","name":"Tab 1","root":{"pane":{"id":"p"}}}],"createdMs":1}]}"#
        let read = try JSONDecoder().decode(LayoutDocument.self, from: Data(old.utf8))
        XCTAssertNil(read.web(pane: "p"))
    }

    /// A browser tab takes its page's title until a person names it, and only from the
    /// page in its first pane.
    func testBrowserTabName() {
        var space = Space(name: "Web", project: "", cwd: "/")
        var tab = ShellacLayout.Tab.browser()
        let first = tab.root.paneIDs[0]
        let second = Pane(web: BrowserPage(url: "https://example.com"))
        tab.root = tab.root.splitting(pane: first, axis: .horizontal, newPane: second)
        space.tabs = [tab]
        var doc = LayoutDocument(spaces: [space])

        doc.nameTab(fromPage: first, title: "  Pull requests · cloudmanic/shellac-swift and a very long tail  ")
        XCTAssertEqual(doc.spaces[0].tabs[0].name, "Pull requests · cloudmanic/shellac-swif…")
        doc.nameTab(fromPage: second.id, title: "Example")
        XCTAssertNotEqual(doc.spaces[0].tabs[0].name, "Example", "only the first pane names the tab")

        doc.updateTab(space: space.id, tab: tab.id) { $0.name = "Mine"; $0.renamed = true }
        doc.nameTab(fromPage: first, title: "Another page")
        XCTAssertEqual(doc.spaces[0].tabs[0].name, "Mine")
    }

    /// Typed text becomes an address, a bare host gets a scheme, and words become a search.
    func testWebAddress() {
        XCTAssertEqual(WebAddress.url(from: "https://github.com/a?b=1")?.absoluteString, "https://github.com/a?b=1")
        XCTAssertEqual(WebAddress.url(from: " github.com/cloudmanic ")?.absoluteString, "https://github.com/cloudmanic")
        XCTAssertEqual(WebAddress.url(from: "localhost:3000/x")?.absoluteString, "http://localhost:3000/x")
        XCTAssertEqual(WebAddress.url(from: "192.168.1.5:8080")?.absoluteString, "http://192.168.1.5:8080")
        XCTAssertEqual(WebAddress.url(from: "swift actors & tasks")?.absoluteString, "https://www.google.com/search?q=swift%20actors%20%26%20tasks")
        XCTAssertNil(WebAddress.url(from: "   "))
        XCTAssertTrue(WebAddress.isShareable("https://example.com/a"))
        XCTAssertFalse(WebAddress.isShareable("about:blank"))
        XCTAssertEqual(WebAddress.host(of: "https://www.github.com/x"), "github.com")
    }

    /// Spaces group by project across machines, worktrees nest, and order is respected.
    func testSidebarOrder() {
        let siblings: [(id: String, key: Double)] = [("a", 100), ("b", 200), ("c", 300)]
        XCTAssertEqual(SidebarOrder.keys(placing: "x", among: siblings, beside: "b", after: false), ["x": 150])
        XCTAssertEqual(SidebarOrder.keys(placing: "x", among: siblings, beside: "b", after: true), ["x": 250])
        XCTAssertEqual(SidebarOrder.keys(placing: "x", among: siblings, beside: "c", after: true), ["x": 1300])
        XCTAssertEqual(SidebarOrder.keys(placing: "x", among: siblings, beside: nil, after: false), ["x": -900])
        XCTAssertEqual(SidebarOrder.keys(placing: "x", among: [], beside: nil, after: false), [:])
        // Two neighbors with the same key leave no room, so all get new keys in the new order.
        XCTAssertEqual(SidebarOrder.keys(placing: "x", among: [("a", 5), ("b", 5)], beside: "b", after: false), ["a": 5, "x": 1005, "b": 2005])
        XCTAssertEqual(SidebarOrder.projects(["a", "b", "c"], moving: "a", beside: "c", after: true), ["b", "c", "a"])
        XCTAssertEqual(SidebarOrder.projects(["a", "b", "c"], moving: "c", beside: "a", after: false), ["c", "a", "b"])
        XCTAssertEqual(SidebarOrder.projects(["a", "b", "c"], moving: "a", beside: "b", after: true), ["b", "a", "c"])
        XCTAssertEqual(SidebarOrder.projects(["a", "b"], moving: "a", beside: "a", after: true), ["a", "b"])
        var moved = Space(name: "late", project: "p", cwd: "/")
        let early = Space(name: "early", project: "p", cwd: "/")
        moved.order = early.createdMs - 1000
        let tree = ProjectTree.build(machines: [("m", "M", [early, moved])], order: [])
        XCTAssertEqual(tree.first?.spaces.map(\.space.name), ["late", "early"])
    }

    func testProjectTree() {
        var web = Space(id: "web", name: "Web", project: "Harbor", cwd: "/w")
        web.createdMs = 1
        var wt = Space(id: "wt", name: "fix-bug", project: "Harbor", cwd: "/wt", parentID: "web")
        wt.createdMs = 2
        var mobile = Space(id: "mob", name: "Mobile", project: "Harbor", cwd: "/m")
        mobile.createdMs = 3
        let other = Space(id: "o", name: "Site", project: "", cwd: "/s")
        let tree = ProjectTree.build(
            machines: [("m1", "rager", [web, wt, other]), ("m2", "cascade", [mobile])],
            order: ["Zeta", "Harbor"], extraProjects: ["Zeta"]
        )
        XCTAssertEqual(tree.map(\.name), ["Zeta", "Harbor", ProjectTree.unnamedProject])
        XCTAssertEqual(tree[1].spaces.map(\.space.name), ["Web", "Mobile"])
        XCTAssertEqual(tree[1].spaces[0].worktrees.map(\.space.name), ["fix-bug"])
        XCTAssertEqual(tree[1].spaces[1].machineName, "cascade")
    }

    /// The sidebar search keeps a whole project when its name matches, and otherwise only the
    /// spaces and worktrees that match.
    func testProjectTreeFilter() {
        let web = Space(id: "web", name: "Web", project: "Harbor", cwd: "/w")
        let wt = Space(id: "wt", name: "fix-bug", project: "Harbor", cwd: "/wt", parentID: "web")
        let other = Space(id: "wt2", name: "add-login", project: "Harbor", cwd: "/wt2", parentID: "web")
        let mobile = Space(id: "mob", name: "Mobile", project: "Harbor", cwd: "/m")
        let site = Space(id: "s", name: "Site", project: "Skyclerk", cwd: "/s")
        let tree = ProjectTree.build(machines: [("m", "M", [web, wt, other, mobile, site])], order: [])

        XCTAssertEqual(ProjectTree.filter(tree, query: "  "), tree)
        XCTAssertEqual(ProjectTree.filter(tree, query: "harb").first?.spaces.count, 2)
        let bySpace = ProjectTree.filter(tree, query: "MOB")
        XCTAssertEqual(bySpace.map(\.name), ["Harbor"])
        XCTAssertEqual(bySpace.first?.spaces.map(\.space.name), ["Mobile"])
        let byWorktree = ProjectTree.filter(tree, query: "bug")
        XCTAssertEqual(byWorktree.first?.spaces.map(\.space.name), ["Web"])
        XCTAssertEqual(byWorktree.first?.spaces.first?.worktrees.map(\.space.name), ["fix-bug"])
        XCTAssertEqual(ProjectTree.filter(tree, query: "web").first?.spaces.first?.worktrees.count, 2)
        XCTAssertTrue(ProjectTree.filter(tree, query: "nothing").isEmpty)
    }

    /// Branch names become safe folder names, and unsafe branch names are refused.
    func testWorktreeNames() {
        XCTAssertEqual(WorktreeService.slug("feature/add login"), "feature-add-login")
        XCTAssertEqual(WorktreeService.slug("///"), "worktree")
        XCTAssertTrue(WorktreeService.isValidBranch("spicer/fix-123"))
        XCTAssertFalse(WorktreeService.isValidBranch("--force"))
        XCTAssertFalse(WorktreeService.isValidBranch("a b"))
        XCTAssertFalse(WorktreeService.isValidBranch("a..b"))
        XCTAssertFalse(WorktreeService.isValidBranch(""))
    }

    /// Hex colors parse with and without alpha; themes round-trip and have 16 ANSI colors.
    func testThemes() throws {
        XCTAssertEqual(HexColor("#ff0000").rgba.r, 1)
        XCTAssertEqual(HexColor("#00000080").rgba.a, 128.0 / 255, accuracy: 0.001)
        XCTAssertEqual(HexColor("#3B93FF55").rgbHex, "#3b93ff")
        for theme in Theme.builtIn {
            XCTAssertEqual(theme.terminal.ansi.count, 16)
            let data = try JSONEncoder().encode(theme)
            XCTAssertEqual(try JSONDecoder().decode(Theme.self, from: data), theme)
        }
        XCTAssertEqual(ThemeMode.system.resolve(systemIsDark: true).id, "dark")
    }

    /// Config files are created in subfolders, load defaults, and tolerate missing keys.
    func testConfigStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConfigStore(paths: ShellacPaths(root: root))
        XCTAssertEqual(store.loadMachines().first?.id, "local")
        var settings = store.loadSettings()
        settings.terminalFontSize = 15
        store.save(settings)
        XCTAssertEqual(store.loadSettings().terminalFontSize, 15)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("config/settings.json").path))

        try Data(#"{"themeMode":"dark"}"#.utf8).write(to: root.appendingPathComponent("config/settings.json"))
        XCTAssertEqual(store.loadSettings().themeMode, "dark")
        XCTAssertEqual(store.loadSettings().terminalFontSize, 13)
        XCTAssertTrue(store.loadSettings().showAgentsInbox)
        settings.showAgentsInbox = false
        store.save(settings)
        XCTAssertFalse(store.loadSettings().showAgentsInbox)
        XCTAssertTrue(store.loadSettings().terminalMessageBox)
        settings.terminalMessageBox = false
        store.save(settings)
        XCTAssertFalse(store.loadSettings().terminalMessageBox)

        var state = LocalState()
        state.projectOrder = ["A"]
        state.lastCrashCheck = 42
        store.save(state)
        // The whole state must come back, so a field left out of the loader is caught here.
        XCTAssertEqual(store.loadState(), state)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("cache/state.json").path))
    }

    // MARK: Process transport

    #if os(macOS)
    /// Sending to a helper that has already ended must be harmless. By default macOS ends the
    /// whole app for such a write, so without the guard this test ends the test run.
    func testSendingToAnEndedProcessDoesNotEndTheApp() throws {
        let transport = ProcessTransport(executable: URL(fileURLWithPath: "/usr/bin/true"), arguments: [])
        let ended = expectation(description: "the process ended")
        transport.onClose = { _ in ended.fulfill() }
        try transport.start()
        wait(for: [ended], timeout: 10)

        transport.send(Data("hello".utf8))
        // The write runs on the transport's own queue, so it needs a moment to happen.
        Thread.sleep(forTimeInterval: 0.3)
        transport.close()
    }
    #endif
}
