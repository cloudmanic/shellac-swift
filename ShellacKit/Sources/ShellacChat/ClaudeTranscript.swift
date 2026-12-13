//
// ClaudeTranscript.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacProtocol

/// Reads Claude Code's conversation file. Each line of the file is one JSON record; only the
/// records a person would call "the conversation" become entries.
public struct ClaudeTranscript: TranscriptReader {
    public private(set) var items: [ChatItem] = []
    /// The agent's model, effort, branch and context, from the newest records.
    public private(set) var status = AgentStatus()
    /// Where each tool call sits in `items`, so its result can be added when it arrives.
    private var toolIndex: [String: Int] = [:]
    /// Records already read. The app can read the same part of the file twice after a reconnect.
    private var seen: Set<String> = []

    /// The longest tool input or output kept. Longer text is cut so one huge file read cannot
    /// make the view slow.
    static let textLimit = 6000

    /// Creates an empty reader.
    public init() {}

    /// Reads more lines of the file.
    public mutating func ingest(lines: [Substring]) {
        for line in lines {
            guard let data = line.data(using: .utf8),
                  let record = try? JSONDecoder().decode(JSONValue.self, from: data) else { continue }
            ingest(record)
        }
    }

    /// Keeps the agent's setup up to date from a record. An answer carries the model, the
    /// effort and the tokens it read; what a command printed carries a change made since.
    private mutating func readStatus(_ record: JSONValue, type: String, message: JSONValue) {
        if let branch = record["gitBranch"]?.stringValue, !branch.isEmpty { status.branch = branch }
        if type == "assistant" {
            if let model = message["model"]?.stringValue, model.hasPrefix("claude") {
                status.model = model
                status.announcedModel = nil
            }
            if let effort = record["effort"]?.stringValue, !effort.isEmpty { status.effort = effort }
            if let usage = message["usage"] {
                let read = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].compactMap { usage[$0]?.intValue }
                if !read.isEmpty { status.contextTokens = read.reduce(0, +) }
            }
            return
        }
        let texts = message["content"]?.stringValue.map { [$0] }
            ?? message["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue } ?? []
        for text in texts where text.contains("<local-command-stdout>") { status.read(commandOutput: text) }
    }

    /// Reads one record. Records from helper agents and records the program wrote for itself
    /// are left out, because the person did not say them and the agent did not say them to the person.
    private mutating func ingest(_ record: JSONValue) {
        if record["isSidechain"]?.boolValue == true { return }
        if record["type"]?.stringValue == "system" { return ingestTurnEnd(record) }
        guard let type = record["type"]?.stringValue, type == "user" || type == "assistant" else { return }
        guard let uuid = record["uuid"]?.stringValue, let message = record["message"] else { return }
        guard seen.insert(uuid).inserted else { return }
        readStatus(record, type: type, message: message)
        let time = record["timestamp"]?.stringValue.flatMap(Self.parseTime)
        // A summary of an older part of the conversation is written as if the person said it.
        // The agent's own terminal does not show it.
        let meta = record["isMeta"]?.boolValue == true || record["isCompactSummary"]?.boolValue == true

        if let text = message["content"]?.stringValue {
            if type == "user", !meta { addUserText(text, id: uuid, time: time) }
            return
        }
        guard let blocks = message["content"]?.arrayValue else { return }
        // The person's words are held back until the end of the record, so that the pictures
        // they sent with a message come before its text, the way a chat shows them.
        var personText: [(id: String, text: String)] = []
        defer { for entry in personText { addUserText(entry.text, id: entry.id, time: time) } }
        for (n, block) in blocks.enumerated() {
            let id = "\(uuid)-\(n)"
            switch block["type"]?.stringValue {
            case "text":
                guard let text = block["text"]?.stringValue else { continue }
                if type == "assistant" {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { items.append(ChatItem(id: id, kind: .assistant(trimmed), time: time)) }
                } else if !meta {
                    personText.append((id, text))
                }
            case "image":
                guard type == "user", !meta else { continue }
                if let encoded = block["source"]?["data"]?.stringValue, let data = Data(base64Encoded: encoded) {
                    let image = ChatImage(id: id, data: data, mediaType: block["source"]?["media_type"]?.stringValue ?? "image/png")
                    items.append(ChatItem(id: id, kind: .image(image), time: time))
                } else {
                    // A picture this reader cannot decode still shows that a picture was sent.
                    items.append(ChatItem(id: id, kind: .user("[Image]"), time: time))
                }
            case "tool_use":
                guard let toolID = block["id"]?.stringValue, toolIndex[toolID] == nil else { continue }
                let call = Self.toolCall(id: toolID, name: block["name"]?.stringValue ?? "Tool", input: block["input"] ?? .null)
                toolIndex[toolID] = items.count
                items.append(ChatItem(id: id, kind: .tool(call), time: time))
            case "tool_result":
                guard let toolID = block["tool_use_id"]?.stringValue, let index = toolIndex[toolID],
                      case .tool(var call) = items[index].kind else { continue }
                call.images = Self.resultImages(block["content"], id: toolID)
                call.picturesLeftOut = Self.picturesLeftOut(block["content"])
                call.result = Self.cut(Self.resultText(block["content"], namesPictures: call.images.isEmpty && call.picturesLeftOut == 0))
                call.failed = block["is_error"]?.boolValue == true
                items[index].kind = .tool(call)
            default:
                continue
            }
        }
    }

    /// Adds the line that ends a turn. The agent writes how long the turn took once it stops.
    private mutating func ingestTurnEnd(_ record: JSONValue) {
        guard record["subtype"]?.stringValue == "turn_duration", let uuid = record["uuid"]?.stringValue,
              let spent = record["durationMs"]?.intValue, seen.insert(uuid).inserted else { return }
        items.append(ChatItem(id: uuid, kind: .turnEnd(Double(spent) / 1000), time: record["timestamp"]?.stringValue.flatMap(Self.parseTime)))
    }

    /// Adds something the person typed. The program wraps slash commands and its own notes in
    /// tags; commands are shown as commands and the notes are left out.
    private mutating func addUserText(_ raw: String, id: String, time: Date?) {
        if let name = Self.tagValue("command-name", in: raw) {
            let args = Self.tagValue("command-args", in: raw) ?? ""
            let line = args.isEmpty ? name : "\(name) \(args)"
            items.append(ChatItem(id: id, kind: .command(line), time: time))
            return
        }
        let text = Self.strippingPictureMarks(Self.strippingNotes(raw)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        items.append(ChatItem(id: id, kind: .user(text), time: time))
    }

    // MARK: - Tools

    /// Turns a tool's input into the short line and the detail a person wants to see for it.
    static func toolCall(id: String, name: String, input: JSONValue) -> ToolCall {
        func str(_ key: String) -> String { input[key]?.stringValue ?? "" }
        switch name {
        case "Bash":
            let command = str("command")
            let title = str("description")
            return ToolCall(id: id, name: name, summary: title.isEmpty ? firstLine(command) : title, detail: cut(command))
        case "Read":
            return ToolCall(id: id, name: name, summary: shortPath(str("file_path")))
        case "Write":
            return ToolCall(id: id, name: name, summary: shortPath(str("file_path")), added: cut(str("content")))
        case "Edit":
            return ToolCall(id: id, name: name, summary: shortPath(str("file_path")), removed: cut(str("old_string")), added: cut(str("new_string")))
        case "Grep", "Glob":
            let path = str("path")
            return ToolCall(id: id, name: name, summary: path.isEmpty ? str("pattern") : "\(str("pattern"))  in \(shortPath(path))")
        case "Agent", "Task":
            return ToolCall(id: id, name: "Agent", summary: str("description"), detail: cut(str("prompt")))
        case "WebFetch":
            return ToolCall(id: id, name: name, summary: str("url"), detail: cut(str("prompt")))
        case "WebSearch":
            return ToolCall(id: id, name: name, summary: str("query"))
        case "TodoWrite":
            let todos = input["todos"]?.arrayValue ?? []
            let lines = todos.map { todo -> String in
                let mark = todo["status"]?.stringValue == "completed" ? "✓" : (todo["status"]?.stringValue == "in_progress" ? "▸" : "○")
                return "\(mark) \(todo["content"]?.stringValue ?? "")"
            }
            return ToolCall(id: id, name: "Plan", summary: "\(todos.count) steps", detail: lines.joined(separator: "\n"))
        default:
            // A tool this reader does not know still shows its name and its input.
            let shown = name.hasPrefix("mcp__") ? name.split(separator: "__").suffix(2).joined(separator: " · ") : name
            let first = input.objectValue?.sorted { $0.key < $1.key }.compactMap { $0.value.stringValue }.first ?? ""
            let data = (try? JSONEncoder.pretty.encode(input)) ?? Data()
            return ToolCall(id: id, name: shown, summary: firstLine(first), detail: cut(String(decoding: data, as: UTF8.self)))
        }
    }

    /// The text of a tool's result, which is either plain text or a list of parts.
    /// `namesPictures` puts a word in place of each picture, for when the pictures
    /// themselves cannot be shown.
    static func resultText(_ content: JSONValue?, namesPictures: Bool = true) -> String {
        guard let content else { return "" }
        if let text = content.stringValue { return text }
        let parts = content.arrayValue ?? []
        return parts.map { part -> String in
            if let text = part["text"]?.stringValue { return text }
            return namesPictures && part["type"]?.stringValue == "image" ? "[Image]" : ""
        }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The pictures in a tool's result.
    static func resultImages(_ content: JSONValue?, id: String) -> [ChatImage] {
        let parts = content?.arrayValue ?? []
        return parts.enumerated().compactMap { index, part in
            guard part["type"]?.stringValue == "image", let text = part["source"]?["data"]?.stringValue,
                  let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters), !data.isEmpty else { return nil }
            return ChatImage(id: "\(id)-\(index)", data: data, mediaType: part["source"]?["media_type"]?.stringValue ?? "image/png")
        }
    }

    /// How many pictures a tool's result names without their data. The read of the
    /// conversation empties them, and the view fetches them when it shows them.
    static func picturesLeftOut(_ content: JSONValue?) -> Int {
        (content?.arrayValue ?? []).filter { $0["type"]?.stringValue == "image" && ($0["source"]?["data"]?.stringValue ?? "").isEmpty }.count
    }

    /// The pictures of one tool's result, from the line of the file that holds it.
    public static func pictures(inLine line: String, tool: String) -> [ChatImage] {
        guard let data = line.data(using: .utf8), let record = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [] }
        for block in record["message"]?["content"]?.arrayValue ?? [] where block["tool_use_id"]?.stringValue == tool {
            return resultImages(block["content"], id: tool)
        }
        return []
    }

    // MARK: - Text helpers

    /// Cuts long text and says that it was cut.
    static func cut(_ text: String) -> String {
        guard text.count > textLimit else { return text }
        return String(text.prefix(textLimit)) + "\n… (\(text.count - textLimit) more characters)"
    }

    /// The first line of some text, kept short enough for a one-line summary.
    static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return line.count > 160 ? String(line.prefix(160)) + "…" : line
    }

    /// The last two parts of a path, which is enough to know the file without filling the line.
    static func shortPath(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count <= 2 ? path : parts.suffix(2).joined(separator: "/")
    }

    /// The text inside the first `<tag>…</tag>` pair, if there is one.
    static func tagValue(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"), let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
        return String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Removes the notes the program adds around what the person typed.
    static func strippingNotes(_ text: String) -> String {
        var out = text
        for tag in ["system-reminder", "local-command-stdout", "local-command-stderr", "local-command-caveat", "command-message", "command-args", "command-contents", "task-notification"] {
            while let open = out.range(of: "<\(tag)>"), let close = out.range(of: "</\(tag)>", range: open.upperBound..<out.endIndex) {
                out.removeSubrange(open.lowerBound..<close.upperBound)
            }
        }
        return out
    }

    /// Removes the `[Image #1]` marks the program puts where a picture was pasted. The
    /// picture itself is shown, so the mark would only be noise.
    static func strippingPictureMarks(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[Image #\d+\] ?"#, with: "", options: .regularExpression)
    }

    /// Reads the file's timestamps, which carry fractions of a second.
    static func parseTime(_ text: String) -> Date? {
        fractionFormatter.date(from: text) ?? plainFormatter.date(from: text)
    }

    private static let plainFormatter = ISO8601DateFormatter()
    private static let fractionFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

extension JSONEncoder {
    /// An encoder whose output a person can read.
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
