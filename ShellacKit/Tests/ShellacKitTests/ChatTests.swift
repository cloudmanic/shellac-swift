//
// ChatTests.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacChat

/// Tests for reading an agent's conversation file into chat entries.
final class ChatTests: XCTestCase {
    /// Lines in the shape Claude Code writes them.
    private let lines = [
        #"{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"Fix the login bug"},"uuid":"u1","timestamp":"2026-12-11T10:00:00.123Z"}"#,
        #"{"parentUuid":"u1","isSidechain":false,"message":{"role":"assistant","content":[{"type":"thinking","thinking":"hmm"}]},"type":"assistant","uuid":"a0","timestamp":"2026-12-11T10:00:01.000Z"}"#,
        #"{"parentUuid":"a0","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"I will look at **login.swift**."}]},"type":"assistant","uuid":"a1","timestamp":"2026-12-11T10:00:02.000Z"}"#,
        #"{"parentUuid":"a1","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"swift test\necho done","description":"Run the tests"}}]},"type":"assistant","uuid":"a2"}"#,
        #"{"parentUuid":"a2","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Edit","input":{"file_path":"/Users/me/app/Sources/login.swift","old_string":"a == b","new_string":"a != b"}}]},"type":"assistant","uuid":"a3"}"#,
        #"{"parentUuid":"a3","isSidechain":false,"type":"user","message":{"role":"user","content":[{"tool_use_id":"t1","type":"tool_result","content":"2 tests passed"}]},"uuid":"u2"}"#,
        #"{"parentUuid":"u2","isSidechain":false,"type":"user","message":{"role":"user","content":[{"tool_use_id":"t2","type":"tool_result","content":[{"type":"text","text":"File not found"}],"is_error":true}]},"uuid":"u3"}"#,
        #"{"parentUuid":"u3","isSidechain":true,"type":"user","message":{"role":"user","content":"a helper agent's task"},"uuid":"s1"}"#,
        #"{"parentUuid":"u3","isSidechain":false,"isMeta":true,"type":"user","message":{"role":"user","content":"a note the program wrote"},"uuid":"m1"}"#,
        #"{"parentUuid":"u3","isSidechain":false,"type":"user","message":{"role":"user","content":"<command-name>/clear</command-name>\n<command-message>clear</command-message>\n<command-args></command-args>"},"uuid":"u4"}"#,
        #"{"parentUuid":"u4","isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"text","text":"Thanks<system-reminder>hidden</system-reminder>"},{"type":"image","source":{}}]},"uuid":"u5"}"#,
        #"{"type":"api-request","sessionId":"x","params":{"big":"record"}}"#,
        "this line is not JSON",
    ]

    /// The conversation comes out in order, with the records a person never sees left out.
    func testClaudeTranscriptEntries() {
        var reader = ClaudeTranscript()
        reader.ingest(text: lines.joined(separator: "\n"))
        let kinds = reader.items.map(\.kind)
        XCTAssertEqual(kinds.count, 7)
        XCTAssertEqual(kinds[0], .user("Fix the login bug"))
        XCTAssertEqual(kinds[1], .assistant("I will look at **login.swift**."))
        guard case .tool(let bash) = kinds[2], case .tool(let edit) = kinds[3] else { return XCTFail("tools missing") }
        XCTAssertEqual(bash.name, "Bash")
        XCTAssertEqual(bash.summary, "Run the tests")
        XCTAssertEqual(bash.detail, "swift test\necho done")
        XCTAssertEqual(bash.result, "2 tests passed")
        XCTAssertFalse(bash.failed)
        XCTAssertEqual(edit.summary, "Sources/login.swift")
        XCTAssertEqual(edit.removed, "a == b")
        XCTAssertEqual(edit.added, "a != b")
        XCTAssertEqual(edit.result, "File not found")
        XCTAssertTrue(edit.failed)
        XCTAssertEqual(kinds[4], .command("/clear"))
        XCTAssertEqual(kinds[5], .user("[Image]"))
        XCTAssertEqual(kinds[6], .user("Thanks"))
        XCTAssertNotNil(reader.items[0].time)
    }

    /// A summary of an older part of the conversation is stored as a message from the person,
    /// as plain text or as blocks. The chat must not show it.
    func testClaudeTranscriptLeavesSummariesOut() {
        var reader = ClaudeTranscript()
        reader.ingest(text: [
            #"{"type":"user","isCompactSummary":true,"isVisibleInTranscriptOnly":true,"message":{"role":"user","content":"This session is being continued from a previous conversation."},"uuid":"s1"}"#,
            #"{"type":"user","isCompactSummary":true,"message":{"role":"user","content":[{"type":"text","text":"Summary: the person asked for a fix."}]},"uuid":"s2"}"#,
            #"{"type":"user","message":{"role":"user","content":"Carry on"},"uuid":"s3"}"#,
        ].joined(separator: "\n"))
        XCTAssertEqual(reader.items.map(\.kind), [.user("Carry on")])
    }

    /// A picture the person sent comes out as a picture, with its bytes, before the words
    /// sent with it. The mark the program leaves in the words is taken out.
    func testClaudeTranscriptImage() {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let line = #"{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Image #1] What is this?"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(bytes.base64EncodedString())"}}]},"uuid":"i1"}"#
        var reader = ClaudeTranscript()
        reader.ingest(text: line)
        XCTAssertEqual(reader.items.count, 2)
        XCTAssertEqual(reader.items[1].kind, .user("What is this?"))
        guard case .image(let image) = reader.items[0].kind else { return XCTFail("image missing") }
        XCTAssertEqual(image.data, bytes)
        XCTAssertEqual(image.mediaType, "image/png")
    }

    /// Reading the same lines twice, or in two parts, gives the same entries once.
    func testClaudeTranscriptInParts() {
        var whole = ClaudeTranscript()
        whole.ingest(text: lines.joined(separator: "\n"))
        var parts = ClaudeTranscript()
        parts.ingest(text: lines[0..<5].joined(separator: "\n"))
        guard case .tool(let pending) = parts.items[2].kind else { return XCTFail("tool missing") }
        XCTAssertFalse(pending.finished)
        parts.ingest(text: lines[3...].joined(separator: "\n"))
        XCTAssertEqual(parts.items, whole.items)
    }

    /// Long tool output is cut, and unknown tools still show something useful.
    func testToolSummaries() {
        let long = String(repeating: "x", count: ClaudeTranscript.textLimit + 50)
        XCTAssertTrue(ClaudeTranscript.cut(long).hasSuffix("(50 more characters)"))
        let unknown = ClaudeTranscript.toolCall(id: "1", name: "mcp__github__create_issue", input: ["title": "Bug"])
        XCTAssertEqual(unknown.name, "github · create_issue")
        XCTAssertEqual(unknown.summary, "Bug")
        let grep = ClaudeTranscript.toolCall(id: "2", name: "Grep", input: ["pattern": "TODO", "path": "/a/b/c/d"])
        XCTAssertEqual(grep.summary, "TODO  in c/d")
    }

    /// The header the read prints is understood, and anything else is refused.
    func testParseChunk() {
        XCTAssertEqual(ChatFeed.parse("HPCHAT abc 120 more\nline1\nline2\n"), ChatChunk(session: "abc", size: 120, full: false, body: "line1\nline2\n"))
        XCTAssertEqual(ChatFeed.parse("HPCHAT - 0 full\n"), ChatChunk(session: nil, size: 0, full: true, body: ""))
        XCTAssertNil(ChatFeed.parse("sh: no such file"))
        XCTAssertNil(ChatFeed.parse(""))
    }

    /// The read runs in a real shell against a made-up home folder: first the end of the
    /// file, then only what was added, then the whole end again when the conversation changes.
    func testReadScriptAgainstFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-chat-\(UUID().uuidString)")
        let sessions = home.appendingPathComponent(".claude/sessions"), project = home.appendingPathComponent(".claude/projects/-tmp-app")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        /// Runs the read the way the machine would and returns what it printed.
        func read(conversation: String?, offset: Int) throws -> ChatChunk? {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", ChatFeed.script(pid: 4242, conversation: conversation, offset: offset)]
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return ChatFeed.parse(String(decoding: data, as: UTF8.self))
        }

        XCTAssertEqual(try read(conversation: nil, offset: 0), ChatChunk(session: nil, size: 0, full: true, body: ""))

        try #"{"pid":4242,"sessionId":"conv-1","cwd":"/tmp/app"}"#.write(to: sessions.appendingPathComponent("4242.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try read(conversation: nil, offset: 0), ChatChunk(session: "conv-1", size: 0, full: true, body: ""))

        let file = project.appendingPathComponent("conv-1.jsonl")
        let first = lines[0] + "\n" + lines[11] + "\n"
        try first.write(to: file, atomically: true, encoding: .utf8)
        let one = try XCTUnwrap(try read(conversation: nil, offset: 0))
        XCTAssertEqual(one, ChatChunk(session: "conv-1", size: first.utf8.count, full: true, body: lines[0] + "\n"))

        let handle = try FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        handle.write((lines[2] + "\n").data(using: .utf8)!)
        try handle.close()
        let two = try XCTUnwrap(try read(conversation: "conv-1", offset: one.size))
        XCTAssertEqual(two, ChatChunk(session: "conv-1", size: first.utf8.count + lines[2].utf8.count + 1, full: false, body: lines[2] + "\n"))
        let none = try XCTUnwrap(try read(conversation: "conv-1", offset: two.size))
        XCTAssertEqual(none, ChatChunk(session: "conv-1", size: two.size, full: false, body: ""))

        try #"{"pid":4242,"sessionId":"conv-2"}"#.write(to: sessions.appendingPathComponent("4242.json"), atomically: true, encoding: .utf8)
        try (lines[9] + "\n").write(to: project.appendingPathComponent("conv-2.jsonl"), atomically: true, encoding: .utf8)
        let three = try XCTUnwrap(try read(conversation: "conv-1", offset: two.size))
        XCTAssertEqual(three, ChatChunk(session: "conv-2", size: lines[9].utf8.count + 1, full: true, body: lines[9] + "\n"))

        // After the person starts a new conversation, the record still names the old one.
        try #"{"pid":4242,"sessionId":"conv-2","formerNames":[{"name":"Old","sessionId":"conv-1"}]}"#.write(to: sessions.appendingPathComponent("4242.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try read(conversation: nil, offset: 0)?.session, "conv-2")
    }

    /// The read leaves out the pictures a tool returned, keeps a picture the person sent,
    /// sends only the end of a long file, and starts again when the app is far behind.
    /// The pictures of one tool are then read by themselves.
    func testReadScriptLeavesToolPicturesOut() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-chat-\(UUID().uuidString)")
        let sessions = home.appendingPathComponent(".claude/sessions"), project = home.appendingPathComponent(".claude/projects/-tmp-app")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        /// Runs a shell line the way the machine would and returns what it printed.
        func run(_ line: String) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", line]
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }

        let shot = String(repeating: "iVBORw0KGgo+/A9B", count: 40_000)
        let filler = String(repeating: "x", count: 900)
        let old = (0..<700).map { #"{"parentUuid":null,"type":"assistant","uuid":"old\#($0)","message":{"role":"assistant","content":[{"type":"text","text":"\#(filler)"}]}}"# }
        let use = #"{"parentUuid":null,"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_9","name":"Read","input":{"file_path":"/tmp/shot.png"}}]}}"#
        let result = #"{"parentUuid":"a1","type":"user","uuid":"u1","message":{"role":"user","content":[{"tool_use_id":"toolu_9","type":"tool_result","content":[{"type":"image","source":{"type":"base64","data":"\#(shot)","media_type":"image/png"}}]}]},"toolUseResult":{"type":"image","file":{"base64":"\#(shot)","type":"image/png"}}}"#
        let sent = #"{"parentUuid":null,"type":"user","uuid":"u2","message":{"role":"user","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"aGVsbG8="}},{"type":"text","text":"Look at this."}]}}"#
        let text = (old + [use, result, sent]).joined(separator: "\n") + "\n"
        try #"{"pid":4242,"sessionId":"conv-1"}"#.write(to: sessions.appendingPathComponent("4242.json"), atomically: true, encoding: .utf8)
        try text.write(to: project.appendingPathComponent("conv-1.jsonl"), atomically: true, encoding: .utf8)

        let first = try XCTUnwrap(ChatFeed.parse(try run(ChatFeed.script(pid: 4242, conversation: nil, offset: 0))))
        XCTAssertTrue(first.full)
        XCTAssertEqual(first.size, text.utf8.count)
        XCTAssertLessThanOrEqual(first.body.utf8.count, ChatFeed.firstSendBytes)
        XCTAssertFalse(first.body.contains("iVBORw0KGgo"), "a tool's picture was sent")
        XCTAssertTrue(first.body.contains("aGVsbG8="), "the person's picture was left out")

        var transcript = ClaudeTranscript()
        transcript.ingest(text: first.body)
        let tools = transcript.items.compactMap { item -> ToolCall? in if case .tool(let call) = item.kind { return call } else { return nil } }
        XCTAssertEqual(tools.map(\.picturesLeftOut), [1])
        XCTAssertEqual(tools.first?.images.count, 0)
        XCTAssertEqual(tools.first?.result, "")
        XCTAssertEqual(transcript.items.last?.kind, .user("Look at this."))
        XCTAssertFalse(transcript.items.contains { $0.id == "old0" }, "the start of a long file was sent")

        // A little behind reads only what is new. Far behind reads the end again.
        let near = try XCTUnwrap(ChatFeed.parse(try run(ChatFeed.script(pid: 4242, conversation: "conv-1", offset: text.utf8.count - sent.utf8.count - 1))))
        XCTAssertEqual(near, ChatChunk(session: "conv-1", size: text.utf8.count, full: false, body: sent + "\n"))
        let far = try XCTUnwrap(ChatFeed.parse(try run(ChatFeed.script(pid: 4242, conversation: "conv-1", offset: 0))))
        XCTAssertEqual(far.full, text.utf8.count > ChatFeed.catchUpBytes)

        let line = try run(try XCTUnwrap(ChatFeed.pictureScript(conversation: "conv-1", tool: "toolu_9")))
        XCTAssertLessThan(line.utf8.count, shot.utf8.count + 2000, "the second copy of the picture was sent")
        let pictures = ClaudeTranscript.pictures(inLine: line, tool: "toolu_9")
        XCTAssertEqual(pictures.count, 1)
        XCTAssertEqual(pictures.first?.data, Data(base64Encoded: shot))
        XCTAssertNil(ChatFeed.pictureScript(conversation: "conv-1", tool: "x'; rm -rf ~; '"))
    }

    /// A picture a tool returned is kept as a picture, not as a word in its place.
    func testToolResultPictures() {
        let rows = [
            #"{"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"tool_use","id":"t9","name":"Read","input":{"file_path":"/tmp/shot.png"}}]}}"#,
            #"{"type":"user","uuid":"u1","message":{"role":"user","content":[{"tool_use_id":"t9","type":"tool_result","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"aGVsbG8="}}]}]}}"#,
        ]
        var transcript = ClaudeTranscript()
        transcript.ingest(text: rows.joined(separator: "\n"))
        guard case .tool(let call)? = transcript.items.first?.kind else { return XCTFail("no tool entry") }
        XCTAssertEqual(call.images.count, 1)
        XCTAssertEqual(call.images.first?.data, Data("hello".utf8))
        XCTAssertEqual(call.result, "")
        XCTAssertEqual(ClaudeTranscript.resultText(.array([.object(["type": .string("image")])])), "[Image]")
    }

    /// Command and skill files become commands, with the name from the file's place and the
    /// description from the top of the file.
    func testCommandFilesAreRead() {
        let output = [
            "HPCMD\tuser\t/Users/me/.claude/commands/ship.md",
            "---", "description: \"Ship the branch\"", "argument-hint: [branch]", "---", "Do it.",
            "HPCMD\tuser\t/Users/me/.claude/skills/short/SKILL.md",
            "---", "name: tldr", "description: >", "  A short", "  summary.", "---",
            "HPCMD\tplugin\t/Users/me/.claude/plugins/cache/market/stripe/1.2.0/skills/test-cards/SKILL.md",
            "---", "name: test-cards", "description: Card numbers for tests", "---",
            "HPCMD\tproject\t/work/app/.claude/commands/deploy.md",
            "# Deploy the app", "",
            "HPCMD\tuser\t/Users/me/.claude/skills/hidden/SKILL.md",
            "---", "name: hidden", "user-invocable: false", "---",
        ].joined(separator: "\n")
        let found = ClaudeCommands.parse(output)
        XCTAssertEqual(found.map(\.name), ["ship", "tldr", "stripe:test-cards", "deploy"])
        XCTAssertEqual(found[0].description, "Ship the branch")
        XCTAssertEqual(found[0].argumentHint, "[branch]")
        XCTAssertEqual(found[1].description, "A short summary.")
        XCTAssertEqual(found[2].source, .plugin)
        XCTAssertEqual(found[3].description, "Deploy the app")
    }

    /// What the person typed picks the commands: names that start with it are first.
    func testCommandMatching() {
        let all = ClaudeCommands.merged(found: [SlashCommand("stripe:test-cards", "", source: .plugin), SlashCommand("clear", "A file with the name of a built-in command", source: .user)])
        XCTAssertEqual(all.filter { $0.name == "clear" }.map(\.source), [.builtIn])
        XCTAssertEqual(ClaudeCommands.matches("", in: all).count, all.count)
        XCTAssertEqual(ClaudeCommands.matches("cl", in: all).first?.name, "clear")
        XCTAssertEqual(ClaudeCommands.matches("MOD", in: all).first?.name, "model")
        XCTAssertEqual(ClaudeCommands.matches("test", in: all).first?.name, "stripe:test-cards")
        XCTAssertTrue(ClaudeCommands.matches("zzzz", in: all).isEmpty)
    }

    /// A skill name in the middle of a message is found at the caret and can be completed.
    func testSkillTokenInMessage() {
        let token = ClaudeCommands.skillToken(in: "give me the /tl", caret: 15)
        XCTAssertEqual(token, SkillToken(typed: "tl", head: "give me the ", tail: ""))
        XCTAssertEqual(token?.filled(with: "tldr").text, "give me the /tldr ")
        XCTAssertEqual(token?.filled(with: "tldr").caret, 18)
        // The caret is in the middle of the message: the rest of it is kept.
        let middle = ClaudeCommands.skillToken(in: "use /ha now", caret: 7)
        XCTAssertEqual(middle?.filled(with: "harbor").text, "use /harbor now")
        XCTAssertEqual(middle?.filled(with: "harbor").caret, 12)
        XCTAssertEqual(ClaudeCommands.skillToken(in: "use /", caret: 5)?.typed, "")
        XCTAssertEqual(ClaudeCommands.skillToken(in: "line one\n/tl", caret: 12)?.typed, "tl")
        // Not a skill: a command at the start, a path, a slash inside a word, a caret inside the name.
        XCTAssertNil(ClaudeCommands.skillToken(in: "/clear", caret: 6))
        XCTAssertNil(ClaudeCommands.skillToken(in: "open /usr/bin", caret: 13))
        XCTAssertNil(ClaudeCommands.skillToken(in: "and/or", caret: 6))
        XCTAssertNil(ClaudeCommands.skillToken(in: "use /harbor", caret: 7))
        XCTAssertNil(ClaudeCommands.skillToken(in: "use /tldr ", caret: 10))
        XCTAssertNil(ClaudeCommands.skillToken(in: "short", caret: 99))
    }

    /// The search for command files runs in a real shell against a made-up home folder.
    func testCommandScriptAgainstFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-cmd-\(UUID().uuidString)")
        let work = home.appendingPathComponent("work/app/src")
        defer { try? FileManager.default.removeItem(at: home) }

        /// Writes a file and the folders above it.
        func write(_ path: String, _ text: String) throws {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try write(".claude/commands/ship.md", "---\ndescription: Ship it\n---\n")
        try write(".claude/skills/tldr/SKILL.md", "---\nname: tldr\ndescription: Short\n---\n")
        try write(".claude/skills/tldr/notes.md", "Not a command.")
        try write("work/app/.claude/commands/it's.md", "Deploy")
        try write("work/app/.claude/commands/deploy.md", "Deploy")
        let plugin = home.appendingPathComponent(".claude/plugins/cache/market/tools/1.0.0").path
        try write(".claude/plugins/cache/market/tools/1.0.0/commands/lint.md", "Lint")
        try write(".claude/plugins/cache/market/unused/1.0.0/commands/old.md", "Old")
        try write(".claude/plugins/installed_plugins.json", "{\n \"plugins\": {\n  \"tools@market\": [ {\n   \"installPath\": \"\(plugin)\",\n   \"version\": \"1.0.0\" } ] } }\n")

        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ClaudeCommands.script(cwd: work.path)]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let names = ClaudeCommands.parse(String(decoding: data, as: UTF8.self)).map(\.name).sorted()
        XCTAssertEqual(names, ["deploy", "it's", "ship", "tldr", "tools:lint"])
    }

    /// A Markdown table is read into a header, alignments and full rows; a line with a pipe
    /// and no divider row under it is not a table.
    func testMarkdownTable() {
        let lines = [
            "| # | Name | Note |",
            "|---|:---:|---:|",
            "| 1 | **Huntaway** | My top pick |",
            "| 2 | `a | b` | x \\| y |",
            "| 3 | short |",
            "",
            "After the table.",
        ]
        let found = MarkdownTable.read(lines, at: 0)
        XCTAssertEqual(found?.count, 5)
        XCTAssertEqual(found?.table.header, ["#", "Name", "Note"])
        XCTAssertEqual(found?.table.alignments, [.leading, .center, .trailing])
        XCTAssertEqual(found?.table.rows, [["1", "**Huntaway**", "My top pick"], ["2", "`a | b`", "x | y"], ["3", "short", ""]])
        XCTAssertNil(MarkdownTable.read(["a | b", "c | d"], at: 0))
        XCTAssertNil(MarkdownTable.read(["| a | b |", "|---|"], at: 0))
        XCTAssertNil(MarkdownTable.read(["| a | b |"], at: 0))
        XCTAssertNil(MarkdownTable.divider("--- some text"))
        XCTAssertEqual(MarkdownTable.read(["a | b", "--- | ---", "1 | 2"], at: 0)?.table.rows, [["1", "2"]])
    }

    /// The model, effort, branch and context come from the answers, and a command's output
    /// changes the model and effort before the next answer.
    func testAgentStatus() {
        var reader = ClaudeTranscript()
        reader.ingest(text: #"""
        {"type":"assistant","uuid":"a1","gitBranch":"main","effort":"medium","message":{"model":"claude-fable-5-2","usage":{"input_tokens":2,"cache_creation_input_tokens":1000,"cache_read_input_tokens":279000},"content":[{"type":"text","text":"Hi"}]}}
        """#)
        XCTAssertEqual(reader.status.modelName, "Fable 5.2")
        XCTAssertEqual(reader.status.effort, "medium")
        XCTAssertEqual(reader.status.branch, "main")
        XCTAssertEqual(reader.status.contextTokens, 280_002)
        XCTAssertEqual(reader.status.contextPercent, 28)
        reader.ingest(text: #"""
        {"type":"user","uuid":"u1","gitBranch":"fix-login","message":{"content":"<local-command-stdout>Set model to `Opus 5.5 (default)` and saved as your default for new sessions</local-command-stdout>"}}
        {"type":"user","uuid":"u2","message":{"content":[{"type":"text","text":"<local-command-stdout>Set effort level to high (this session only): More</local-command-stdout>"}]}}
        """#)
        XCTAssertEqual(reader.status.modelName, "Opus 5.5")
        XCTAssertEqual(reader.status.effort, "high")
        XCTAssertEqual(reader.status.branch, "fix-login")
        reader.ingest(text: #"""
        {"type":"assistant","uuid":"a2","effort":"high","message":{"model":"claude-opus-5-5-20261101","usage":{"input_tokens":50000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0},"content":[{"type":"text","text":"Ok"}]}}
        """#)
        XCTAssertEqual(reader.status.modelName, "Opus 5.5")
        XCTAssertEqual(reader.status.contextPercent, 5)
        var old = AgentStatus()
        old.model = "claude-sonnet-4-5-20250929"
        old.contextTokens = 50_000
        XCTAssertEqual(old.contextPercent, 25)
        XCTAssertEqual(AgentStatus.name(forModel: "claude-haiku-5-5"), "Haiku 5.5")
    }
}

/// The reader of the Markdown that agents write.
final class MarkdownDocumentTests: XCTestCase {
    /// Makes a bullet item with one paragraph.
    private func bullet(_ text: String) -> MarkdownListItem { MarkdownListItem(marker: .bullet, blocks: [.paragraph(text)]) }

    /// Paragraphs, headings, a bold line as a label, and a rule.
    func testBlocks() {
        let nodes = MarkdownDocument.parse("Done.\n\n## Result ##\n\n**Mobile**\n\nTwo lines\nof text.\n\n---\n\n**Not** a label")
        XCTAssertEqual(nodes, [
            .paragraph("Done."), .heading("Result", level: 2), .label("Mobile"), .paragraph("Two lines\nof text."), .rule, .paragraph("**Not** a label"),
        ])
    }

    /// A label right over its list, with no blank line between them.
    func testLabelOverList() {
        let nodes = MarkdownDocument.parse("**Mobile**\n- One icon.\n- A long item\nthat wraps by hand.\n\n**Desktop:**\n- Nothing.")
        XCTAssertEqual(nodes, [
            .label("Mobile"), .list([bullet("One icon."), bullet("A long item\nthat wraps by hand.")]),
            .label("Desktop:"), .list([bullet("Nothing.")]),
        ])
    }

    /// Lists inside lists, numbers, tasks, and items with blank lines between them.
    func testLists() {
        let nodes = MarkdownDocument.parse("1. First\n   - inner a\n   - inner b\n2. Second\n\n3) Third\n\n- [ ] open\n- [x] done\n* plain")
        XCTAssertEqual(nodes, [
            .list([
                MarkdownListItem(marker: .number(1), blocks: [.paragraph("First"), .list([bullet("inner a"), bullet("inner b")])]),
                MarkdownListItem(marker: .number(2), blocks: [.paragraph("Second")]),
                MarkdownListItem(marker: .number(3), blocks: [.paragraph("Third")]),
            ]),
            .list([
                MarkdownListItem(marker: .task(false), blocks: [.paragraph("open")]),
                MarkdownListItem(marker: .task(true), blocks: [.paragraph("done")]),
                bullet("plain"),
            ]),
        ])
    }

    /// A nested list with two spaces of indent, and an item that holds a paragraph and a code block.
    func testListBodies() {
        let nodes = MarkdownDocument.parse("- Top\n  - Child\n    - Grandchild\n- Run this:\n\n  ```sh\n  - not a list\n  make\n  ```\n\n  Then wait.\n\nAfter.")
        XCTAssertEqual(nodes, [
            .list([
                MarkdownListItem(marker: .bullet, blocks: [.paragraph("Top"), .list([
                    MarkdownListItem(marker: .bullet, blocks: [.paragraph("Child"), .list([bullet("Grandchild")])]),
                ])]),
                MarkdownListItem(marker: .bullet, blocks: [.paragraph("Run this:"), .code("- not a list\nmake", language: "sh"), .paragraph("Then wait.")]),
            ]),
            .paragraph("After."),
        ])
    }

    /// Code blocks keep their text as it is, also when the answer stops inside one.
    func testCode() {
        XCTAssertEqual(MarkdownDocument.parse("```swift\nlet a = 1\n\n# not a heading\n```\ntext"), [.code("let a = 1\n\n# not a heading", language: "swift"), .paragraph("text")])
        XCTAssertEqual(MarkdownDocument.parse("Look:\n```\nhalf"), [.paragraph("Look:"), .code("half", language: nil)])
        XCTAssertEqual(MarkdownDocument.parse("```inline``` stays text"), [.paragraph("```inline``` stays text")])
    }

    /// Quotes hold blocks, and a table is still read as a table.
    func testQuoteAndTable() {
        XCTAssertEqual(MarkdownDocument.parse("> Note\n> - one\n> - two\n\nEnd"), [.quote([.paragraph("Note"), .list([bullet("one"), bullet("two")])]), .paragraph("End")])
        let nodes = MarkdownDocument.parse("| A | B |\n|---|---|\n| 1 | 2 |")
        guard case .table(let table)? = nodes.first else { return XCTFail("no table") }
        XCTAssertEqual(table.rows, [["1", "2"]])
    }

    /// Text that only looks like a list stays a paragraph.
    func testNotLists() {
        XCTAssertEqual(MarkdownDocument.parse("*bold start* of a line\n1.5 is a number\n-dash"), [.paragraph("*bold start* of a line\n1.5 is a number\n-dash")])
    }
}

/// The rows of the chat view and the words for a run of tools.
final class ChatRowsTests: XCTestCase {
    /// Makes a tool entry.
    private func tool(_ id: String, _ name: String, _ summary: String = "", failed: Bool = false) -> ChatItem {
        ChatItem(id: id, kind: .tool(ToolCall(id: id, name: name, summary: summary, result: "", failed: failed)))
    }

    /// Tools with no words between them make one row; words start a new row.
    func testRows() {
        let rows = ChatEntry.rows(from: [
            ChatItem(id: "u", kind: .user("hi")), tool("a", "Read", "a.swift"), tool("b", "Bash"),
            ChatItem(id: "t", kind: .assistant("ok")), tool("c", "Edit", "a.swift"), ChatItem(id: "e", kind: .turnEnd(61)),
        ])
        XCTAssertEqual(rows.map(\.id), ["u", "a", "t", "c", "e"])
        guard case .tools(let first) = rows[1].kind, case .tools(let second) = rows[3].kind else { return XCTFail("no tool rows") }
        XCTAssertEqual(first.map(\.id), ["a", "b"])
        XCTAssertEqual(second.map(\.id), ["c"])
        XCTAssertEqual(rows.map(\.isAgent), [false, true, true, true, true])
    }

    /// The sentence counts each file once and names at most three kinds of work.
    func testSentence() {
        let calls = [tool("1", "Read", "a"), tool("2", "Read", "a"), tool("3", "Read", "b"), tool("4", "Edit", "a"), tool("5", "Bash", failed: true), tool("6", "Bash"), tool("7", "Grep"), tool("8", "WebSearch")]
            .compactMap { item -> ToolCall? in if case .tool(let call) = item.kind { return call } else { return nil } }
        XCTAssertEqual(ToolSummary.sentence(for: calls), "Read 2 files, edited 1 file, ran 2 commands, and 2 more")
        XCTAssertEqual(ToolSummary.failures(in: calls), 1)
        XCTAssertEqual(ToolSummary.sentence(for: Array(calls[6...])), "Ran 1 search, searched the web")
    }

    /// Times read the way a person says them.
    func testDuration() {
        XCTAssertEqual(ToolSummary.duration(41.2), "41s")
        XCTAssertEqual(ToolSummary.duration(747), "12m 27s")
        XCTAssertEqual(ToolSummary.duration(3840), "1h 4m")
    }

    /// The agent's end-of-turn record becomes an entry, and a side conversation's does not.
    func testTurnEnd() {
        var reader = ClaudeTranscript()
        reader.ingest(text: """
        {"parentUuid":"p","isSidechain":false,"type":"system","subtype":"turn_duration","durationMs":59515,"timestamp":"2026-12-11T06:34:32.522Z","uuid":"d1"}
        {"parentUuid":"p","isSidechain":true,"type":"system","subtype":"turn_duration","durationMs":10,"timestamp":"2026-12-11T06:34:33.000Z","uuid":"d2"}
        {"parentUuid":"p","isSidechain":false,"type":"system","subtype":"other","uuid":"d3"}
        """)
        XCTAssertEqual(reader.items.map(\.kind), [.turnEnd(59.515)])
        XCTAssertNotNil(reader.items.first?.time)
    }
}

/// Tests for reading a machine's Claude sign-in and the plan limits Anthropic reports.
final class AgentUsageTests: XCTestCase {
    /// A home folder with a Claude sign-in in a stand-in keychain and in a file, and stand-in
    /// `security` and `curl` programs, so the usage script runs without the real ones.
    private func makeUsageHome(keychain: String?, file: String?) throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-usage-\(UUID().uuidString)")
        let bin = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        func tool(_ name: String, _ body: String) throws {
            let url = bin.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body).write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        if let keychain {
            try keychain.write(to: home.appendingPathComponent("keychain.json"), atomically: true, encoding: .utf8)
            try tool("security", "cat \"$HOME/keychain.json\"\n")
        } else {
            try tool("security", "exit 44\n")
        }
        if let file { try file.write(to: home.appendingPathComponent(".claude/.credentials.json"), atomically: true, encoding: .utf8) }
        // Keeps what it was given on its input and on its command line, to check where the
        // sign-in went, and answers each question the way Anthropic does.
        try tool("curl", """
        cat >> "$HOME/curl-input"
        echo "$@" >> "$HOME/curl-args"
        case "$*" in
          *oauth/profile*) printf '%s' '{"account":{"email":"me@example.com"},"organization":{"organization_type":"claude_max","plan_display_name":"Ultra"}}' ;;
          *) printf '%s' '{"limits":[{"kind":"session","percent":12,"percent_precise":11.8,"resets_at":"2026-12-20T22:00:00+00:00"}]}' ;;
        esac
        printf '\\n@@status 200\\n'
        """)
        try """
        {
          "numStartups": 5,
          "oauthAccount": {
            "accountUuid": "acct-1",
            "ccOnboardingFlags": {
              "seen": true
            },
            "emailAddress": "me@example.com",
            "displayName": "Me",
            "organizationName": "Me's Organization"
          },
          "projects": {
            "/x": { "emailAddress": "someone-else@example.com" }
          }
        }
        """.write(to: home.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        return home
    }

    /// Runs the usage script in a home folder, the way Core does.
    private func runUsage(_ home: URL, ask: Bool) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", AgentUsage.script(ask: ask)]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// A stored sign-in in the shape Claude Code writes it, with an MCP sign-in before it.
    private func login(token: String, expires: Int, account: String) -> String {
        #"{"mcpOAuth":{"x|1":{"accessToken":"mcp-token","expiresAt":9999999999999}},"claudeAiOauth":{"accessToken":"\#(token)","refreshToken":"r","expiresAt":\#(expires),"scopes":["user:inference"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x","accountUuid":"\#(account)"}}"#
    }

    /// The script uses the sign-in that lasts longest, says whose it is, and never prints it.
    func testUsageScriptPicksTheNewestSignIn() throws {
        let later = 4_102_444_800_000
        let home = try makeUsageHome(keychain: login(token: "kc-token", expires: later, account: "acct-1"),
                                     file: login(token: "file-token", expires: 1_000, account: "acct-old"))
        defer { try? FileManager.default.removeItem(at: home) }
        let output = try runUsage(home, ask: false)
        XCTAssertFalse(output.contains("kc-token"))
        XCTAssertFalse(output.contains("file-token"))
        let probe = AgentUsage.parse(output)
        XCTAssertEqual(probe.state, .found)
        XCTAssertEqual(probe.account, UsageAccount(id: "acct-1", email: "me@example.com", name: "Me", organization: "Me's Organization", plan: "Max"))
        XCTAssertEqual(probe.expiresAt, Date(timeIntervalSince1970: Double(later) / 1000))

        // With the file newer, the file's sign-in is the one used.
        try login(token: "file-token", expires: later + 1, account: "acct-2").write(to: home.appendingPathComponent(".claude/.credentials.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(AgentUsage.parse(try runUsage(home, ask: false)).account?.id, "acct-2")
    }

    /// Asking gets the numbers and the plan's name from the profile, and sends the sign-in
    /// to curl on its input, not on its command line, where other people on the machine
    /// could see it.
    func testUsageScriptAsksAnthropic() throws {
        let home = try makeUsageHome(keychain: nil, file: login(token: "file-token", expires: 4_102_444_800_000, account: "acct-1"))
        defer { try? FileManager.default.removeItem(at: home) }
        let output = try runUsage(home, ask: true)
        XCTAssertFalse(output.contains("file-token"))
        let probe = AgentUsage.parse(output)
        XCTAssertEqual(probe.state.report?.limits, [
            UsageLimit(kind: .session, percent: 11.8, resetsAt: ISO8601DateFormatter().date(from: "2026-12-20T22:00:00Z")),
        ])
        XCTAssertEqual(probe.profilePlan, "Ultra")
        XCTAssertEqual(probe.account?.plan, "Ultra")
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent("curl-input"), encoding: .utf8), String(repeating: "Authorization: Bearer file-token\n", count: 2))
        XCTAssertFalse(try String(contentsOf: home.appendingPathComponent("curl-args"), encoding: .utf8).contains("file-token"))
    }

    /// No sign-in, and a sign-in past its time, are told apart, and Anthropic is not asked.
    func testUsageScriptWithoutAUsableSignIn() throws {
        let none = try makeUsageHome(keychain: nil, file: nil)
        defer { try? FileManager.default.removeItem(at: none) }
        XCTAssertEqual(AgentUsage.parse(try runUsage(none, ask: true)).state, .signedOut)

        let old = try makeUsageHome(keychain: nil, file: login(token: "t", expires: 1_000, account: "acct-1"))
        defer { try? FileManager.default.removeItem(at: old) }
        let probe = AgentUsage.parse(try runUsage(old, ask: true))
        XCTAssertEqual(probe.state, .expired)
        XCTAssertEqual(probe.account?.id, "acct-1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.appendingPathComponent("curl-input").path))
    }

    /// Anthropic's answer: every limit, the model of a weekly one, and the warning levels.
    func testUsageReport() throws {
        let answer = #"""
        {"five_hour":{"utilization":12.0},"limits":[
          {"kind":"weekly_scoped","percent":0,"percent_precise":0.0,"resets_at":"2026-12-23T11:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"}}},
          {"kind":"session","percent":12,"percent_precise":11.8,"resets_at":"2026-12-20T22:00:00.250+00:00"},
          {"kind":"weekly_all","percent":33,"percent_precise":32.3,"resets_at":"2026-12-23T11:00:00+00:00"},
          {"kind":"something_new","percent":5}
        ],"meter":{"show_from":70.0,"warning":80.0,"critical":95.0}}
        """#
        let report = try XCTUnwrap(AgentUsage.parseReport(Data(answer.utf8)))
        XCTAssertEqual(report.limits.map(\.title), ["5-hour limit", "Weekly · all models", "Weekly · Fable"])
        XCTAssertEqual(report.limits.map(\.percent), [11.8, 32.3, 0])
        XCTAssertNotNil(report.limits[0].resetsAt)
        XCTAssertEqual(report.warning, 80)
        XCTAssertEqual(report.critical, 95)

        // An answer without the list still gives the limits it has.
        let older = #"{"five_hour":{"utilization":40,"resets_at":"2026-12-20T22:00:00+00:00"},"seven_day":{"utilization":10},"seven_day_opus":null}"#
        XCTAssertEqual(AgentUsage.parseReport(Data(older.utf8))?.limits.map(\.kind), [.session, .weekly])
        XCTAssertNil(AgentUsage.parseReport(Data("{}".utf8)))
    }

    /// How far through its window a limit is, and the plan's name.
    func testUsagePaceAndPlan() {
        let reset = Date(timeIntervalSince1970: 1_000_000)
        let week = UsageLimit(kind: .weekly, percent: 30, resetsAt: reset)
        XCTAssertEqual(week.elapsedPercent(at: reset.addingTimeInterval(-3.5 * 86400)), 50)
        XCTAssertEqual(week.elapsedPercent(at: reset.addingTimeInterval(60)), 100)
        XCTAssertEqual(UsageLimit(kind: .session, percent: 0, resetsAt: reset).elapsedPercent(at: reset.addingTimeInterval(-5 * 3600)), 0)
        XCTAssertNil(UsageLimit(kind: .session, percent: 0, resetsAt: nil).elapsedPercent(at: reset))

        XCTAssertEqual(AgentUsage.planName(tier: "default_claude_max_5x", subscription: "max"), "Max")
        XCTAssertEqual(AgentUsage.planName(tier: "default_claude_max_20x", subscription: nil), "Max")
        XCTAssertEqual(AgentUsage.planName(tier: nil, subscription: "pro"), "Pro")
        XCTAssertNil(AgentUsage.planName(tier: "", subscription: nil))

        // The profile's own name wins; without one, its kind names the plan.
        XCTAssertEqual(AgentUsage.planName(profile: Data(#"{"organization":{"organization_type":"claude_max","plan_display_name":"Ultra"}}"#.utf8)), "Ultra")
        XCTAssertEqual(AgentUsage.planName(profile: Data(#"{"organization":{"organization_type":"claude_max"}}"#.utf8)), "Max")
        XCTAssertNil(AgentUsage.planName(profile: Data("{}".utf8)))

        // A profile that did not answer leaves the plan the stored sign-in knows.
        let probe = AgentUsage.parse("account a\nplan max\n@@usage\n{\"limits\":[{\"kind\":\"weekly_all\",\"percent\":3}]}\n@@status 200\n@@profile\nbusy\n@@status 500\n")
        XCTAssertNil(probe.profilePlan)
        XCTAssertEqual(probe.account?.plan, "Max")
        XCTAssertEqual(probe.state.report?.limits.first?.percent, 3)
    }

    /// When Anthropic says no, or cannot be reached, the reason is kept.
    func testUsageRefused() {
        let busy = AgentUsage.parse("account a\nexpires 0\n@@usage\n{\"error\":{\"type\":\"rate_limit_error\",\"message\":\"Slow down\"}}\n@@status 429\n")
        XCTAssertEqual(busy.state, .refused(429, "Slow down"))
        let offline = AgentUsage.parse("account a\n@@usage\ncurl: (6) Could not resolve host: api.anthropic.com\n@@status 000\n")
        XCTAssertEqual(offline.state, .unreachable("curl: (6) Could not resolve host: api.anthropic.com"))
    }
}
