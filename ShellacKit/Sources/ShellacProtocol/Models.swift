//
// Models.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// What an agent program says about itself. Core stores the program's own words, so `state`
/// stays a string and unknown words are tolerated.
public struct TerminalStatus: Codable, Equatable, Sendable {
    public var state: String
    public var kind: String?
    public var app: String?
    public var title: String?
    public var msg: String?
    public var progress: Int?

    /// Builds a status; mostly for tests and previews.
    public init(state: String, kind: String? = nil, app: String? = nil, title: String? = nil, msg: String? = nil, progress: Int? = nil) {
        self.state = state
        self.kind = kind
        self.app = app
        self.title = title
        self.msg = msg
        self.progress = progress
    }
}

/// The agent states the UI treats specially. Anything else a program reports is `.other`.
public enum AgentState: String, Sendable, CaseIterable {
    case blocked, error, done, working, idle, other

    /// Maps a program's own state word onto the states the UI knows.
    public init(word: String?) {
        self = AgentState(rawValue: word ?? "") ?? .other
    }

    /// How urgently a person should look: lower sorts first.
    public var urgency: Int {
        switch self {
        case .blocked: return 0
        case .error: return 1
        case .done: return 2
        case .working: return 3
        case .idle: return 4
        case .other: return 5
        }
    }
}

/// The program currently in the foreground of a terminal.
public struct Foreground: Codable, Equatable, Sendable {
    public var pid: Int
    public var name: String
    public var argv: [String]
    public var cwd: String

    /// Builds a record from its parts.
    public init(pid: Int, name: String, argv: [String], cwd: String) {
        self.pid = pid
        self.name = name
        self.argv = argv
        self.cwd = cwd
    }

    /// The shell that waits for a command, as a program to start. Nil when another program runs,
    /// and for a shell that runs a script. A login shell has a dash before its name.
    public var shell: String? {
        guard let first = argv.first, argv.dropFirst().allSatisfy({ $0.hasPrefix("-") }) else { return nil }
        let program = first.hasPrefix("-") ? String(first.dropFirst()) : first
        let known: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ash", "ksh", "mksh", "tcsh", "csh"]
        return known.contains((program as NSString).lastPathComponent) ? program : nil
    }
}

/// One terminal as Core describes it. Only `address` is required so that records from older
/// or newer Cores still decode.
public struct Terminal: Codable, Equatable, Identifiable, Sendable {
    public var address: String
    public var name: String?
    public var title: String?
    public var cwd: String?
    public var argv: [String]?
    public var cols: Int?
    public var rows: Int?
    public var state: String?
    public var labels: [String: String]?
    public var status: TerminalStatus?
    public var statusMs: Double?
    public var reported: Bool?
    public var turn: Int?
    public var keep: Bool?
    public var parent: String?
    public var pid: Int?
    public var reason: String?
    public var exitCode: Int?
    public var foreground: Foreground?
    public var createdMs: Double?

    public var id: String { address }

    enum CodingKeys: String, CodingKey {
        case address, name, title, cwd, argv, cols, rows, state, labels, status, reported, turn, keep, parent, pid, reason, foreground
        case statusMs = "status_ms"
        case exitCode = "exit_code"
        case createdMs = "created_ms"
    }

    /// Builds a terminal record; mostly for tests and previews.
    public init(address: String, name: String? = nil, title: String? = nil, cwd: String? = nil, state: String? = "live", labels: [String: String]? = nil, status: TerminalStatus? = nil) {
        self.address = address
        self.name = name
        self.title = title
        self.cwd = cwd
        self.state = state
        self.labels = labels
        self.status = status
    }

    /// True while the terminal still has, or is waiting to get back, a running program.
    public var isLive: Bool { state == nil || state == "live" }

    /// The agent state for display, read from the program's status report.
    public var agentState: AgentState? {
        guard let status else { return nil }
        return AgentState(word: status.state)
    }

    /// The folder the terminal is in right now, falling back to where it started.
    public var currentDirectory: String? { foreground?.cwd ?? cwd }

    /// The best short name to show for this terminal.
    public var displayName: String {
        if let name, !name.isEmpty { return name }
        if let t = status?.title, !t.isEmpty { return t }
        if let title, !title.isEmpty { return title }
        if let fg = foreground?.name, !fg.isEmpty { return fg }
        if let first = argv?.first { return (first as NSString).lastPathComponent }
        return address
    }
}

/// Core's identity, as returned by `hello`.
public struct CoreInfo: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
}

/// The handshake reply: what this Core is and what it can do.
public struct HelloResult: Codable, Equatable, Sendable {
    public var core: CoreInfo
    public var version: String
    public var generation: Int
    public var features: [String]
    public var methods: [String]
    public var framed: Bool?
}

/// The reply to `events.subscribe`: a snapshot, and the channel events arrive on.
public struct SubscribeResult: Codable, Sendable {
    public var seq: Int
    public var terminals: [Terminal]
    public var channel: UInt32?
}

/// The reply to `terminal.attach`.
public struct AttachResult: Codable, Sendable {
    public var channel: UInt32
    public var terminal: Terminal
    public var automaticInput: Bool?
    public var sizeControl: Bool?

    enum CodingKeys: String, CodingKey {
        case channel, terminal
        case automaticInput = "automatic_input"
        case sizeControl = "size_control"
    }
}

/// The reply to `machine.exec`. Output arrives base64-encoded so binary output survives JSON.
public struct ExecResult: Codable, Sendable {
    public var code: Int?
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool?

    enum CodingKeys: String, CodingKey {
        case code, stdout, stderr
        case timedOut = "timed_out"
    }

    /// Standard output decoded as text.
    public var stdoutText: String { ExecResult.text(stdout) }
    /// Standard error decoded as text.
    public var stderrText: String { ExecResult.text(stderr) }
    /// True when the program ran and exited with zero.
    public var succeeded: Bool { code == 0 && timedOut != true }

    /// Decodes a base64 output field into text; empty when it is not valid base64.
    private static func text(_ b64: String) -> String {
        guard let d = Data(base64Encoded: b64) else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
}

/// The reply to `doc.get`.
public struct DocGetResult: Codable, Sendable {
    public var value: JSONValue?
    public var version: Int
}

/// The reply to `doc.set`.
public struct DocSetResult: Codable, Sendable {
    public var version: Int
}

/// One event from the `events.subscribe` stream.
public struct CoreEvent: Sendable {
    public var seq: Int
    public var type: String
    public var terminal: String?
    public var data: JSONValue

    /// Reads an event out of an `event` notification's params.
    public init?(params: JSONValue) {
        guard let type = params["type"]?.stringValue else { return nil }
        self.seq = params["seq"]?.intValue ?? 0
        self.type = type
        self.terminal = params["terminal"]?.stringValue
        self.data = params["data"] ?? .null
    }
}
