//
// ChatRows.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// One row of the chat view. A run of tool calls is one row, so a long piece of work reads
/// as one line and not as a wall of cards.
public struct ChatEntry: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case user(String)
        case image(ChatImage)
        case assistant(String)
        case command(String)
        /// One or more tool calls with no words between them.
        case tools([ToolCall])
        case turnEnd(TimeInterval)
    }

    public var id: String
    public var kind: Kind
    public var time: Date?

    /// Builds a row.
    public init(id: String, kind: Kind, time: Date? = nil) {
        self.id = id
        self.kind = kind
        self.time = time
    }

    /// The rows for a conversation. A row of tools keeps the id of its first tool, so the row
    /// stays the same row while more tools join it.
    public static func rows(from items: [ChatItem]) -> [ChatEntry] {
        var rows: [ChatEntry] = []
        for item in items {
            switch item.kind {
            case .user(let text): rows.append(ChatEntry(id: item.id, kind: .user(text), time: item.time))
            case .image(let image): rows.append(ChatEntry(id: item.id, kind: .image(image), time: item.time))
            case .assistant(let text): rows.append(ChatEntry(id: item.id, kind: .assistant(text), time: item.time))
            case .command(let line): rows.append(ChatEntry(id: item.id, kind: .command(line), time: item.time))
            case .turnEnd(let spent): rows.append(ChatEntry(id: item.id, kind: .turnEnd(spent), time: item.time))
            case .tool(let call):
                if let last = rows.indices.last, case .tools(let calls) = rows[last].kind {
                    rows[last].kind = .tools(calls + [call])
                } else {
                    rows.append(ChatEntry(id: item.id, kind: .tools([call]), time: item.time))
                }
            }
        }
        return rows
    }

    /// True for a row the agent made.
    public var isAgent: Bool {
        switch kind {
        case .assistant, .tools, .turnEnd: return true
        case .user, .image, .command: return false
        }
    }
}

/// Words for a run of tool calls.
public enum ToolSummary {
    /// The kinds of work a tool can be, in the words the summary uses.
    private enum Work: Hashable {
        case read, edit, command, search, page, web, agent, plan, other
    }

    /// The kind of work a tool does.
    private static func work(of name: String) -> Work {
        switch name {
        case "Read": return .read
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return .edit
        case "Bash": return .command
        case "Grep", "Glob": return .search
        case "WebFetch": return .page
        case "WebSearch": return .web
        case "Agent": return .agent
        case "Plan": return .plan
        default: return .other
        }
    }

    /// The words for a number of one kind of work.
    private static func phrase(_ work: Work, _ count: Int) -> String {
        let one = count == 1
        switch work {
        case .read: return one ? "read 1 file" : "read \(count) files"
        case .edit: return one ? "edited 1 file" : "edited \(count) files"
        case .command: return one ? "ran 1 command" : "ran \(count) commands"
        case .search: return one ? "ran 1 search" : "ran \(count) searches"
        case .page: return one ? "opened 1 page" : "opened \(count) pages"
        case .web: return one ? "searched the web" : "searched the web \(count) times"
        case .agent: return one ? "started 1 agent" : "started \(count) agents"
        case .plan: return "updated the plan"
        case .other: return one ? "used 1 tool" : "used \(count) tools"
        }
    }

    /// One sentence for a run of tools, such as "Read 4 files, edited 3 files, ran 2 commands".
    /// Files are counted once each, however often the agent went back to them.
    public static func sentence(for calls: [ToolCall]) -> String {
        var order: [Work] = []
        var counts: [Work: Int] = [:]
        var files: [Work: Set<String>] = [:]
        for call in calls {
            let kind = work(of: call.name)
            if counts[kind] == nil { order.append(kind) }
            if kind == .read || kind == .edit {
                // The same file read twice is one file. A call with no path still counts.
                let key = call.summary.isEmpty ? call.id : call.summary
                files[kind, default: []].insert(key)
                counts[kind] = files[kind]?.count
            } else {
                counts[kind, default: 0] += 1
            }
        }
        var parts = order.prefix(3).map { phrase($0, counts[$0] ?? 0) }
        let rest = order.dropFirst(3).reduce(0) { $0 + (counts[$1] ?? 0) }
        if rest > 0 { parts.append("and \(rest) more") }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// How many of the calls failed.
    public static func failures(in calls: [ToolCall]) -> Int { calls.filter(\.failed).count }

    /// A length of time in short words: "41s", "12m 27s", "1h 4m".
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m \(total % 60)s" }
        return "\(total / 3600)h \(total % 3600 / 60)m"
    }
}
