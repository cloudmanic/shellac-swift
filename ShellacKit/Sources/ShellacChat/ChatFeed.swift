//
// ChatFeed.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Combine
import Foundation
import ShellacProtocol
import ShellacSession

/// What one read of the conversation file returned.
struct ChatChunk: Equatable {
    /// The conversation's id, or nil when the agent has not recorded one.
    var session: String?
    /// The size of the file, which is where the next read starts.
    var size: Int
    /// True when the lines are the end of the whole file and not only what is new.
    var full: Bool
    var body: String
}

/// Follows one agent's conversation on its machine and keeps the chat entries up to date.
/// The agent writes the conversation to a file beside itself; this asks the machine for the
/// new part of that file about once a second, over the connection the terminals already use.
@MainActor
public final class ChatFeed: ObservableObject {
    public enum Phase: Equatable, Sendable {
        /// The first read has not come back yet.
        case loading
        /// The agent has no conversation on record.
        case noConversation
        case ready
    }

    @Published public private(set) var items: [ChatItem] = []
    @Published public private(set) var phase: Phase = .loading
    /// The agent's model, effort, branch and context.
    @Published public private(set) var status = AgentStatus()

    private let session: MachineSession
    private var reader = ClaudeTranscript()
    /// The agent's process on its machine. Its conversation is looked up from this.
    private var pid: Int?
    private var conversation: String?
    private var offset = 0
    private var task: Task<Void, Never>?
    /// How long to wait between reads. Shorter while the agent works, so its words appear sooner.
    public var interval: TimeInterval = 1.0

    /// How much of the end of the file the first read looks at.
    nonisolated static let firstWindowBytes = 6_000_000
    /// How much the first read sends, counted from the end. Older entries are left out so
    /// that opening the view is quick on a slow link.
    nonisolated static let firstSendBytes = 500_000
    /// The most new text a later read takes. More means the app was away for a long time,
    /// and then the end is read again like the first time.
    nonisolated static let catchUpBytes = 3_000_000

    /// The pictures already fetched, by tool call.
    private var pictures: [String: [ChatImage]] = [:]

    /// The views that show this feed now.
    private var watchers: Set<UUID> = []

    /// Binds a feed to the machine the agent runs on.
    public init(session: MachineSession) {
        self.session = session
    }

    /// Points the feed at an agent's process. A new process means a new conversation.
    public func follow(pid: Int) {
        guard pid != self.pid else { return }
        self.pid = pid
        reset()
    }

    /// Starts reading. Safe to call when already started.
    public func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let wait = await self?.poll() ?? 1.0
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    /// Stops reading. What was read stays, so the view shows it at once when it starts again.
    public func stop() {
        task?.cancel()
        task = nil
    }

    /// Starts reading for one view. A pane's view can be made again while the old one is
    /// still on its way out, and the old one must not stop the reading the new one needs.
    public func start(for watcher: UUID) {
        watchers.insert(watcher)
        start()
    }

    /// Stops reading once no view shows this feed.
    public func stop(for watcher: UUID) {
        watchers.remove(watcher)
        if watchers.isEmpty { stop() }
    }

    /// Forgets what was read, so the next read starts from the end of the file again.
    private func reset() {
        reader = ClaudeTranscript()
        items = []
        status = AgentStatus()
        conversation = nil
        offset = 0
        pictures = [:]
        phase = .loading
    }

    /// Reads the pictures one tool returned. The regular reads leave them out, because
    /// they are large and show only when the tool's row is open.
    public func pictures(forTool id: String) async -> [ChatImage] {
        if let have = pictures[id] { return have }
        guard let conversation, let line = Self.pictureScript(conversation: conversation, tool: id),
              let result = try? await session.exec(line: line, timeout: 20) else { return [] }
        let found = ClaudeTranscript.pictures(inLine: result.stdoutText, tool: id)
        if !found.isEmpty { pictures[id] = found }
        return found
    }

    /// Does one read and returns how long to wait before the next one.
    private func poll() async -> TimeInterval {
        guard let pid else { return interval }
        do {
            let line = Self.script(pid: pid, conversation: conversation, offset: offset)
            let result = try await session.exec(line: line, timeout: 20)
            guard let chunk = Self.parse(result.stdoutText) else { return interval }
            // The process changed while the read was on its way, so this answer is for the old one.
            guard pid == self.pid else { return 0.1 }
            apply(chunk)
            return interval
        } catch {
            // Offline. The session reconnects by itself, so this only has to wait.
            return 2.0
        }
    }

    /// Takes in one read.
    private func apply(_ chunk: ChatChunk) {
        guard let id = chunk.session else {
            if phase != .noConversation { phase = .noConversation }
            return
        }
        if chunk.full || id != conversation {
            reader = ClaudeTranscript()
            conversation = id
        }
        offset = chunk.size
        reader.ingest(text: chunk.body)
        if reader.items != items { items = reader.items }
        if reader.status != status { status = reader.status }
        if phase != .ready { phase = .ready }
    }

    // MARK: - The read itself

    /// The shell line that reads the file. It finds the conversation from the agent's process
    /// record, then prints a header and the lines. The record also names the conversations
    /// the agent had before, so only the first `sessionId` in it is the current one. Only
    /// lines that can be chat entries are sent. The pictures a tool returned are emptied,
    /// because the file holds each one twice and one screenshot is larger than a whole
    /// turn of text. A line can hold a picture the person sent, so lines are only cut when
    /// they are far larger than a picture gets.
    nonisolated static func script(pid: Int, conversation: String?, offset: Int) -> String {
        let known = conversation ?? "-"
        let pick = #"grep -E '^\{"parentUuid"|^\{"type":"(user|assistant)"' | sed -E '/"type":"tool_result"/s~"(data|base64)":"[A-Za-z0-9+/=]*"~"\1":""~g' | cut -c1-6000000"#
        return """
        s=$(grep -o '"sessionId" *: *"[^"]*"' "$HOME/.claude/sessions/\(pid).json" 2>/dev/null | head -1 | sed 's/.*"\\([^"]*\\)"$/\\1/'); \
        if [ -z "$s" ]; then echo "HPCHAT - 0 full"; exit 0; fi; \
        f=$(ls -t "$HOME"/.claude/projects/*/"$s".jsonl 2>/dev/null | head -1); \
        if [ -z "$f" ]; then echo "HPCHAT $s 0 full"; exit 0; fi; \
        sz=$(wc -c < "$f" | tr -d ' '); \
        if [ "$s" = "\(known)" ] && [ "$sz" -ge \(offset) ] && [ $((sz - \(offset))) -le \(catchUpBytes) ]; then \
        echo "HPCHAT $s $sz more"; tail -c +\(offset + 1) "$f" | head -c $((sz - \(offset))) | \(pick); \
        else \
        echo "HPCHAT $s $sz full"; tail -c \(firstWindowBytes) "$f" | head -c \(firstWindowBytes) | \(pick) | tail -c \(firstSendBytes); \
        fi; exit 0
        """
    }

    /// The shell line that prints the record with one tool's result, pictures included.
    /// Nil when a name has a character that a conversation or a tool call never has.
    nonisolated static func pictureScript(conversation: String, tool: String) -> String? {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard !conversation.isEmpty, !tool.isEmpty, (conversation + tool).unicodeScalars.allSatisfy(plain.contains) else { return nil }
        return #"f=$(ls -t "$HOME"/.claude/projects/*/"\#(conversation)".jsonl 2>/dev/null | head -1); if [ -n "$f" ]; then grep -F -m 1 '"tool_use_id":"\#(tool)"' "$f" | sed -E 's~"base64":"[A-Za-z0-9+/=]*"~"base64":""~g' | cut -c1-6000000; fi; exit 0"#
    }

    /// Splits what the shell line printed into its header and the lines after it.
    nonisolated static func parse(_ output: String) -> ChatChunk? {
        let split = output.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let header = split.first else { return nil }
        let words = header.split(separator: " ")
        guard words.count == 4, words[0] == "HPCHAT", let size = Int(words[2]) else { return nil }
        let body = split.count > 1 ? String(split[1]) : ""
        return ChatChunk(session: words[1] == "-" ? nil : String(words[1]), size: size, full: words[3] == "full", body: body)
    }
}
