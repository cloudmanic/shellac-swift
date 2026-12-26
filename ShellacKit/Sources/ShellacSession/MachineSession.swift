//
// MachineSession.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Combine
import Foundation
import ShellacProtocol
import ShellacTransport

/// Where a machine's connection stands, in the terms the UI shows.
public enum ConnectionPhase: Equatable, Sendable {
    /// Not started, or stopped on purpose.
    case idle
    /// A connection attempt is running.
    case connecting
    /// Connected and receiving events.
    case connected
    /// The last attempt failed; another is scheduled for `retryAt`.
    case waiting(ConnectFailure, retryAt: Date)

    /// True only when calls can be made.
    public var isConnected: Bool { self == .connected }
}

/// Something that happened on a machine that parts of the app other than the terminal list
/// care about.
public enum SessionNotice: Sendable {
    /// A terminal's agent state changed from one word to another.
    case statusChanged(terminal: Terminal, from: AgentState?, to: AgentState?)
    /// A named document changed on Core; its value must be read again.
    case documentChanged(name: String)
    /// The connection came up (again); documents and attachments must be refreshed.
    case connected
    /// A terminal's program ended for good. `reason` is Core's word for why.
    case terminalFinished(terminal: Terminal, reason: String?)
}

/// The live connection to one machine's Core. It holds the machine's terminal list, keeps it
/// current from events, and reconnects by itself whenever the line drops.
@MainActor
public final class MachineSession: ObservableObject, Identifiable {
    public nonisolated let id: String
    @Published public private(set) var phase: ConnectionPhase = .idle
    @Published public private(set) var terminals: [String: Terminal] = [:]
    @Published public private(set) var hello: HelloResult?
    /// Rises on every successful connect so views know to attach again.
    @Published public private(set) var epoch = 0

    /// Things other parts of the app react to.
    public let notices = PassthroughSubject<SessionNotice, Never>()

    private let makeTransport: () throws -> ByteTransport
    private var connection: CoreConnection?
    private var attempt = 0
    private var retryTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var eventBuffer = Data()
    private var lastSeq = 0
    private var wantsConnection = false

    /// Creates a session. `makeTransport` is called for every connection attempt, because a
    /// transport cannot be reused once it has closed.
    public init(id: String, makeTransport: @escaping () throws -> ByteTransport) {
        self.id = id
        self.makeTransport = makeTransport
    }

    /// Starts connecting and keeps the machine connected until `stop()`.
    public func start() {
        guard !wantsConnection else { return }
        wantsConnection = true
        connectNow()
    }

    /// Disconnects and stops reconnecting.
    public func stop() {
        wantsConnection = false
        retryTask?.cancel()
        watchdogTask?.cancel()
        connection?.onClose = nil
        connection?.close()
        connection = nil
        phase = .idle
    }

    /// Tries again immediately instead of waiting for the back-off. Used after wake, after a
    /// network change, and when the person asks.
    public func reconnectNow() {
        guard wantsConnection else { return }
        if phase == .connected || phase == .connecting { return }
        attempt = 0
        connectNow()
    }

    /// Drops the current line and connects again. Used when the line looks dead but has not
    /// closed, which happens after sleep.
    public func forceReconnect() {
        guard wantsConnection else { return }
        watchdogTask?.cancel()
        connection?.onClose = nil
        connection?.close()
        connection = nil
        attempt = 0
        connectNow()
    }

    /// Runs one connection attempt.
    private func connectNow() {
        retryTask?.cancel()
        phase = .connecting
        Task { await self.connect() }
    }

    /// Opens the transport, shakes hands, subscribes to events and loads the snapshot.
    private func connect() async {
        let transport: ByteTransport
        do {
            transport = try makeTransport()
        } catch let error as ConnectFailureError {
            scheduleRetry(error.failure)
            return
        } catch {
            scheduleRetry(.other("\(error)"))
            return
        }

        let conn = CoreConnection(transport: transport)
        // The close reason is the only place SSH explains a failed login, so it is captured
        // even when it arrives before the handshake error does.
        let closeBox = CloseBox()
        conn.onClose = { [weak self] close in
            closeBox.set(close)
            Task { @MainActor in self?.connectionClosed(conn, close) }
        }
        do {
            let hello = try await conn.open()
            let sub = try await conn.call("events.subscribe", [:], as: SubscribeResult.self)
            guard wantsConnection else { conn.close(); return }
            self.connection = conn
            self.hello = hello
            self.lastSeq = sub.seq
            self.terminals = Dictionary(sub.terminals.map { ($0.address, $0) }, uniquingKeysWith: { _, b in b })
            self.eventBuffer = Data()
            if let channel = sub.channel {
                conn.claimStream(channel) { [weak self] event in
                    Task { @MainActor in self?.eventStream(event, channel: channel, on: conn) }
                }
            }
            attempt = 0
            phase = .connected
            epoch += 1
            startWatchdog()
            notices.send(.connected)
        } catch {
            conn.onClose = nil
            conn.close()
            // Give the process a moment to report why it died before classifying the failure.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if let close = closeBox.get() {
                scheduleRetry(ConnectFailure.classify(close))
            } else if let rpc = error as? RPCError {
                scheduleRetry(.other(rpc.description))
            } else if case ConnectionError.timeout = error {
                scheduleRetry(.unreachable("The machine did not answer in time."))
            } else {
                scheduleRetry(.other("\(error)"))
            }
        }
    }

    /// Reacts to the live connection dropping.
    private func connectionClosed(_ conn: CoreConnection, _ close: TransportClose) {
        guard conn === connection else { return }
        connection = nil
        watchdogTask?.cancel()
        guard wantsConnection else { return }
        scheduleRetry(ConnectFailure.classify(close))
    }

    /// Schedules the next attempt. Failures a person must fix are retried slowly; a dropped
    /// line is retried fast at first so a Wi-Fi change heals in a second or two.
    private func scheduleRetry(_ failure: ConnectFailure) {
        guard wantsConnection else { return }
        attempt += 1
        let delay: TimeInterval
        switch failure {
        case .needsLogin, .coreMissing:
            delay = min(30 * Double(attempt), 300)
        default:
            let steps: [TimeInterval] = [1, 2, 4, 8, 15, 30, 60]
            delay = steps[min(attempt - 1, steps.count - 1)]
        }
        phase = .waiting(failure, retryAt: Date().addingTimeInterval(delay))
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.retryFired()
        }
    }

    /// Runs the scheduled attempt if nothing else has reconnected meanwhile.
    private func retryFired() {
        guard wantsConnection, case .waiting = phase else { return }
        connectNow()
    }

    /// Watches for a silent line. Core sends a heartbeat every 15 seconds, so 20 seconds of
    /// silence means a heartbeat is late: a probe then tells within seconds whether the line
    /// still answers. A lost network does not close the line, so this is how a dead line is found.
    private func startWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            var probedAt = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                guard let conn = self.connection else { continue }
                let silence = Date().timeIntervalSince(conn.lastActivity)
                if silence > 60 {
                    self.forceReconnect()
                    return
                }
                if silence > 20, Date().timeIntervalSince(probedAt) > 10 {
                    probedAt = Date()
                    self.probe()
                }
            }
        }
    }

    /// Handles bytes on the events channel: JSON messages separated by newlines.
    private func eventStream(_ event: StreamEvent, channel: UInt32, on conn: CoreConnection) {
        guard conn === connection else { return }
        guard case .data(let data) = event else { return }
        conn.send(.credit(channel: channel, bytes: UInt32(clamping: data.count)))
        eventBuffer.append(data)
        while let newline = eventBuffer.firstIndex(of: 0x0a) {
            let line = Data(eventBuffer[eventBuffer.startIndex..<newline])
            eventBuffer = Data(eventBuffer[(newline + 1)...])
            if !line.isEmpty { handleNotification(line) }
        }
        // A frame may also carry exactly one message with no trailing newline.
        if !eventBuffer.isEmpty, (try? RPCMessage.parse(eventBuffer)) != nil {
            let line = eventBuffer
            eventBuffer = Data()
            handleNotification(line)
        }
    }

    /// Applies one notification from the events channel.
    private func handleNotification(_ data: Data) {
        guard case .notification(let method, let params)? = try? RPCMessage.parse(data) else { return }
        switch method {
        case "event":
            guard let event = CoreEvent(params: params) else { return }
            // After a `missed` snapshot, older events still in flight must not be applied.
            if event.seq != 0, event.seq <= lastSeq { return }
            if event.seq != 0 { lastSeq = event.seq }
            apply(event)
        case "missed":
            lastSeq = params["seq"]?.intValue ?? lastSeq
            if let list = try? params["terminals"]?.decode([Terminal].self) {
                terminals = Dictionary(list.map { ($0.address, $0) }, uniquingKeysWith: { _, b in b })
            }
            // Documents are not in snapshots, so anything watching one must read it again.
            notices.send(.connected)
        default:
            break
        }
    }

    /// Applies one event to the terminal list, following Core's table of event types.
    func apply(_ event: CoreEvent) {
        if event.type == "doc" {
            if let name = event.data["name"]?.stringValue { notices.send(.documentChanged(name: name)) }
            return
        }
        guard let address = event.terminal else { return }
        switch event.type {
        case "created", "restarted":
            if let record = try? event.data.decode(Terminal.self) { terminals[address] = record }
        case "removed":
            terminals.removeValue(forKey: address)
        case "labels":
            if let record = try? event.data["record"]?.decode(Terminal.self) {
                terminals[address] = record
            } else if var t = terminals[address] {
                t.labels = (try? event.data["labels"]?.decode([String: String].self)) ?? [:]
                terminals[address] = t
            }
        case "status":
            guard var t = terminals[address] else { return }
            let before = t.agentState
            let statusValue = event.data["status"]
            t.status = (statusValue == nil || statusValue!.isNull) ? nil : try? statusValue!.decode(TerminalStatus.self)
            if let reported = event.data["reported"]?.boolValue { t.reported = reported }
            if let ms = event.data["status_ms"], case .number(let n) = ms { t.statusMs = n }
            terminals[address] = t
            if AgentButtons.startsTurn(from: before, to: t.agentState) { removeButtons(address) }
            if before != t.agentState {
                notices.send(.statusChanged(terminal: t, from: before, to: t.agentState))
            }
        case "turn":
            guard var t = terminals[address] else { return }
            t.turn = event.data["turn"]?.intValue ?? t.turn
            terminals[address] = t
        case "title":
            guard var t = terminals[address] else { return }
            t.title = event.data["title"]?.stringValue
            terminals[address] = t
        case "keep":
            guard var t = terminals[address] else { return }
            t.keep = event.data["keep"]?.boolValue
            terminals[address] = t
        case "size":
            guard var t = terminals[address] else { return }
            t.cols = event.data["cols"]?.intValue ?? t.cols
            t.rows = event.data["rows"]?.intValue ?? t.rows
            terminals[address] = t
        case "foreground":
            guard var t = terminals[address] else { return }
            t.foreground = event.data.isNull ? nil : try? event.data.decode(Foreground.self)
            terminals[address] = t
        case "finished":
            guard var t = terminals[address] else { return }
            t.state = "finished"
            t.reason = event.data["reason"]?.stringValue
            t.exitCode = event.data["exit_code"]?.intValue
            t.foreground = nil
            terminals[address] = t
            notices.send(.terminalFinished(terminal: t, reason: t.reason))
        case "lost":
            guard var t = terminals[address] else { return }
            t.reason = event.data["reason"]?.stringValue
            t.exitCode = event.data["exit_code"]?.intValue
            t.pid = nil
            t.foreground = nil
            terminals[address] = t
        default:
            break
        }
    }

    /// Checks that the line still answers, and connects again when nothing comes back in
    /// `timeout`. A line can look open after a network change while nothing gets through.
    public func probe(timeout: TimeInterval = 5) {
        guard let conn = connection, phase == .connected else { return }
        let askedAt = Date()
        let answered = Task { _ = try? await conn.call("server.status") }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard let self, conn === self.connection else { return }
            // Anything that arrived after the question was asked shows the line is alive.
            if conn.lastActivity < askedAt {
                answered.cancel()
                self.forceReconnect()
            }
        }
    }

    // MARK: - Calls

    /// The open connection, or a clear error when the machine is offline.
    private func requireConnection() throws -> CoreConnection {
        guard let connection else { throw SessionError.notConnected }
        return connection
    }

    /// Makes a raw call to this machine's Core.
    public func call(_ method: String, _ params: JSONValue = [:]) async throws -> JSONValue {
        try await requireConnection().call(method, params)
    }

    /// Starts a new terminal. With no argv or line, Core starts the machine's own shell.
    public func runTerminal(argv: [String] = [], line: String? = nil, cwd: String?, labels: [String: String], cols: Int = 100, rows: Int = 30, keep: Bool = true) async throws -> Terminal {
        var params: [String: JSONValue] = [
            "labels": .object(labels.mapValues { .string($0) }),
            "size": ["cols": .number(Double(cols)), "rows": .number(Double(rows))],
            "keep": .bool(keep),
            // A terminal the person opens must not be tied to whichever terminal the app runs in.
            "no_parent": true,
        ]
        if !argv.isEmpty { params["argv"] = .array(argv.map { .string($0) }) }
        if let line { params["line"] = .string(line) }
        if let cwd, !cwd.isEmpty { params["cwd"] = .string(cwd) }
        let terminal = try await requireConnection().call("terminal.run", .object(params), as: Terminal.self)
        // The `created` event will also arrive; adding it now lets the caller use it at once.
        // When the event came first, its record can already hold newer facts than this one.
        if terminals[terminal.address] == nil { terminals[terminal.address] = terminal }
        return terminal
    }

    /// Ends a terminal's program.
    public func killTerminal(_ address: String) async throws {
        _ = try await requireConnection().call("terminal.kill", ["terminal": .string(address)])
    }

    /// Removes a finished terminal's record from Core.
    public func removeTerminal(_ address: String) async throws {
        _ = try await requireConnection().call("terminal.rm", ["terminal": .string(address)])
    }

    /// Sets labels on a terminal. A nil value removes that label.
    public func setLabels(_ address: String, _ labels: [String: String?]) async throws {
        // Core removes a label when it is set to the empty string.
        let map = labels.mapValues { JSONValue.string($0 ?? "") }
        _ = try await requireConnection().call("terminal.label", ["terminal": .string(address), "labels": .object(map)])
    }

    /// Takes an agent's answer buttons away on every device. They go from this one at once.
    /// The task that is returned ends when Core has the change.
    @discardableResult
    private func removeButtons(_ address: String) -> Task<Void, Never>? {
        guard terminals[address]?.labels?[AgentButtons.label] != nil else { return nil }
        terminals[address]?.labels?[AgentButtons.label] = nil
        return Task { try? await setLabels(address, [AgentButtons.label: nil]) }
    }

    /// Sends `text` to an agent with `send`, and takes the agent's answer buttons away when
    /// the text answers them. They go before the text is sent, so that a second press, here or
    /// on another device, finds no button. They come back when the text could not be sent.
    public func answer(_ address: String, with text: String, by send: () async throws -> Void) async throws {
        let offered = terminals[address]?.labels?[AgentButtons.label]
        guard let offered, AgentButtons.isAnswer(text, to: AgentButtons.parse(offered)) else { return try await send() }
        let removal = removeButtons(address)
        do {
            try await send()
        } catch {
            // Core must get the two changes in this order, or the buttons stay away.
            await removal?.value
            try? await setLabels(address, [AgentButtons.label: offered])
            throw error
        }
    }

    /// Opens a raw stream to a terminal. `history` is how many scrollback lines Core paints first.
    public func attach(_ address: String, cols: Int, rows: Int, history: Int = 2000, display: JSONValue? = nil) async throws -> TerminalStream {
        let conn = try requireConnection()
        var params: [String: JSONValue] = [
            "terminal": .string(address),
            "cols": .number(Double(max(cols, 2))),
            "rows": .number(Double(max(rows, 2))),
            "history": .number(Double(history)),
        ]
        if let display { params["display"] = display }
        let result = try await conn.call("terminal.attach", .object(params), as: AttachResult.self)
        return TerminalStream(channel: result.channel, terminal: result.terminal, connection: conn)
    }

    /// Runs one program on the machine without a terminal and returns what it wrote.
    public func exec(argv: [String], cwd: String? = nil, timeout: Double = 60) async throws -> ExecResult {
        var params: [String: JSONValue] = ["argv": .array(argv.map { .string($0) }), "timeout": .number(timeout)]
        if let cwd { params["cwd"] = .string(cwd) }
        return try await requireConnection().call("machine.exec", .object(params), as: ExecResult.self)
    }

    /// Runs one shell line on the machine without a terminal.
    public func exec(line: String, cwd: String? = nil, timeout: Double = 60) async throws -> ExecResult {
        var params: [String: JSONValue] = ["line": .string(line), "timeout": .number(timeout)]
        if let cwd { params["cwd"] = .string(cwd) }
        return try await requireConnection().call("machine.exec", .object(params), as: ExecResult.self)
    }

    /// Reads a document and its version from this machine's Core.
    public func getDocument(_ name: String) async throws -> DocGetResult {
        try await requireConnection().call("doc.get", ["name": .string(name)], as: DocGetResult.self)
    }

    /// Writes a document if `version` is still current; returns the new version. Core
    /// answers a stale write with an error of kind `conflict`.
    public func setDocument(_ name: String, value: JSONValue, version: Int) async throws -> Int {
        try await requireConnection().call("doc.set", ["name": .string(name), "value": value, "version": .number(Double(version))], as: DocSetResult.self).version
    }

    /// Writes bytes to a file beside a terminal, on its machine, and returns the file's path
    /// there. This is how a pasted image reaches an agent.
    public func putFile(terminal address: String, name: String, data: Data) async throws -> String {
        let result = try await requireConnection().call("terminal.put", [
            "terminal": .string(address), "name": .string(name), "data": .string(data.base64EncodedString()),
        ])
        guard let path = result["path"]?.stringValue else { throw SessionError.unexpectedReply("terminal.put returned no path") }
        return path
    }
}

/// Errors raised by a session before a call reaches Core.
public enum SessionError: Error, Equatable, LocalizedError {
    case notConnected
    case unexpectedReply(String)

    /// A sentence fit to show a person.
    public var errorDescription: String? {
        switch self {
        case .notConnected: return "This machine is not connected right now."
        case .unexpectedReply(let text): return text
        }
    }
}

/// Holds a close reason set from the transport's queue and read from the main actor.
private final class CloseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TransportClose?

    /// Stores the reason.
    func set(_ close: TransportClose) {
        lock.lock()
        value = close
        lock.unlock()
    }

    /// Reads the reason, if one has been stored.
    func get() -> TransportClose? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
