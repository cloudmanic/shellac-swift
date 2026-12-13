//
// ChatModel.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// One tool the agent used, with what it was asked to do and what came back.
public struct ToolCall: Equatable, Sendable {
    public var id: String
    public var name: String
    /// One line that says what the tool did, such as the command or the file.
    public var summary: String
    /// The longer input shown when the card is opened: a command, or a file's new text.
    public var detail: String
    /// The text an edit removed and the text it added, when the tool changed a file.
    public var removed: String?
    public var added: String?
    /// What the tool returned. Nil while it is still running.
    public var result: String?
    /// The pictures the tool returned, such as a picture file it read.
    public var images: [ChatImage] = []
    /// How many pictures the tool returned that were not sent with the conversation.
    public var picturesLeftOut = 0
    public var failed: Bool

    /// Builds a tool call that has not returned yet.
    public init(id: String, name: String, summary: String, detail: String = "", removed: String? = nil, added: String? = nil, result: String? = nil, failed: Bool = false) {
        self.id = id
        self.name = name
        self.summary = summary
        self.detail = detail
        self.removed = removed
        self.added = added
        self.result = result
        self.failed = failed
    }

    /// True once the tool has returned.
    public var finished: Bool { result != nil }
}

/// A picture in the conversation.
public struct ChatImage: Equatable, Sendable {
    public var id: String
    /// The picture's bytes, in the format `mediaType` names.
    public var data: Data
    public var mediaType: String

    /// Builds a picture entry.
    public init(id: String, data: Data, mediaType: String) {
        self.id = id
        self.data = data
        self.mediaType = mediaType
    }

    /// Two pictures are the same when they are the same entry. Comparing the bytes of every
    /// picture on each read of the file would be slow, and an entry's bytes never change.
    public static func == (a: ChatImage, b: ChatImage) -> Bool { a.id == b.id }
}

/// One entry in a conversation, in the order it happened.
public struct ChatItem: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Something the person typed.
        case user(String)
        /// A picture the person sent.
        case image(ChatImage)
        /// Something the agent said, as Markdown.
        case assistant(String)
        /// A slash command the person ran, such as `/clear`.
        case command(String)
        /// A tool the agent used.
        case tool(ToolCall)
        /// The agent finished a turn, after working this many seconds.
        case turnEnd(TimeInterval)
    }

    public var id: String
    public var kind: Kind
    public var time: Date?

    /// Builds an entry.
    public init(id: String, kind: Kind, time: Date? = nil) {
        self.id = id
        self.kind = kind
        self.time = time
    }
}

/// Reads an agent's conversation file, a few lines at a time, into chat entries. Each coding
/// agent writes its own format, so each one gets its own reader behind this one shape.
public protocol TranscriptReader: Sendable {
    /// Every entry read so far, oldest first.
    var items: [ChatItem] { get }
    /// Reads more lines of the file. Lines it does not understand are skipped.
    mutating func ingest(lines: [Substring])
}

extension TranscriptReader {
    /// Reads a block of text that holds whole lines.
    public mutating func ingest(text: String) {
        ingest(lines: text.split(separator: "\n", omittingEmptySubsequences: true))
    }
}
