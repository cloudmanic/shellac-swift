//
// CoreConnection.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrProtocol
import HerdrTransport

/// What arrives on a stream channel.
public enum StreamEvent: Sendable {
    /// Raw bytes: terminal output, or JSON lines on the events channel.
    case data(Data)
    /// Core says the terminal grid is now this size.
    case resize(cols: Int, rows: Int)
    /// The stream is over. The value is Core's JSON reason, or null for a plain close.
    case closed(JSONValue)
}

/// Errors raised by a connection itself, as opposed to errors Core returns for a call.
public enum ConnectionError: Error, Equatable {
    /// The transport closed; every pending call fails with this.
    case closed(TransportClose)
    /// Core sent bytes that are not its protocol.
    case protocolViolation(String)
    /// The handshake did not finish in time.
    case timeout
}

/// One open, framed connection to a Core. It matches replies to calls and routes stream
/// frames to whoever opened each channel.
public final class CoreConnection: @unchecked Sendable {
    private let transport: ByteTransport
    /// All mutable state is touched only on this queue.
    private let queue = DispatchQueue(label: "herdrplus.connection")
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var streams: [UInt32: @Sendable (StreamEvent) -> Void] = [:]
    /// Frames for a channel nobody has claimed yet. Core starts sending on a new channel
    /// right after the reply that names it, before the caller can register a handler.
    private var unclaimed: [UInt32: [Frame]] = [:]
    private var framed = false
    private var lineBuffer = Data()
    private var parser = FrameParser()
    private var closeReason: TransportClose?
    private var lastReceive = Date()

    /// Called once, on a private queue, when the connection is gone.
    public var onClose: (@Sendable (TransportClose) -> Void)?

    /// Wraps a transport. Nothing is sent until `open()`.
    public init(transport: ByteTransport) {
        self.transport = transport
    }

    /// When bytes last arrived; a long silence means the line is dead even if nothing closed it.
    public var lastActivity: Date { queue.sync { lastReceive } }

    /// Starts the transport, performs the handshake and switches to framed mode.
    public func open(timeout: TimeInterval = 20) async throws -> HelloResult {
        transport.onReceive = { [weak self] data in
            self?.queue.async { self?.receive(data) }
        }
        transport.onClose = { [weak self] close in
            self?.queue.async { self?.handleClose(close) }
        }
        try transport.start()

        // A stuck SSH login would otherwise leave the handshake waiting forever.
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, !self.framed else { return }
            self.failAll(ConnectionError.timeout)
            self.transport.close()
        }
        queue.asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }

        let result = try await call("hello", ["framed": true, "generation": 1])
        return try result.decode(HelloResult.self)
    }

    /// Makes one call and returns Core's loose JSON result.
    public func call(_ method: String, _ params: JSONValue = [:]) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let reason = self.closeReason {
                    continuation.resume(throwing: ConnectionError.closed(reason))
                    return
                }
                let id = self.nextID
                self.nextID += 1
                do {
                    let body = try RPCRequest.encode(id: id, method: method, params: params)
                    self.pending[id] = continuation
                    if self.framed {
                        self.transport.send(Frame(channel: 0, kind: .data, payload: body).encoded())
                    } else {
                        self.transport.send(body + Data([0x0a]))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Makes one call and decodes the result into a typed model.
    public func call<T: Decodable>(_ method: String, _ params: JSONValue = [:], as type: T.Type) async throws -> T {
        try await call(method, params).decode(T.self)
    }

    /// Claims a stream channel. Frames that arrived before the claim are delivered first, in order.
    public func claimStream(_ channel: UInt32, handler: @escaping @Sendable (StreamEvent) -> Void) {
        queue.async {
            self.streams[channel] = handler
            if let waiting = self.unclaimed.removeValue(forKey: channel) {
                for frame in waiting { self.dispatch(frame) }
            }
        }
    }

    /// Stops routing a channel, for when its owner has gone away.
    public func releaseStream(_ channel: UInt32) {
        queue.async { self.streams.removeValue(forKey: channel) }
    }

    /// Sends a raw frame, for stream input, resize, focus, credit and close.
    public func send(_ frame: Frame) {
        queue.async {
            guard self.closeReason == nil, self.framed else { return }
            self.transport.send(frame.encoded())
        }
    }

    /// Closes the connection. `onClose` still fires.
    public func close() {
        transport.close()
    }

    /// Feeds received bytes through the plain-mode line reader, then the frame parser.
    private func receive(_ data: Data) {
        lastReceive = Date()
        var rest = data
        if !framed {
            // The hello reply is the only plain-mode line; everything after its newline is frames.
            lineBuffer.append(rest)
            guard let newline = lineBuffer.firstIndex(of: 0x0a) else { return }
            let line = Data(lineBuffer[lineBuffer.startIndex..<newline])
            rest = Data(lineBuffer[(newline + 1)...])
            lineBuffer = Data()
            framed = true
            handleRPC(line)
        }
        guard !rest.isEmpty else { return }
        do {
            for frame in try parser.feed(rest) { dispatch(frame) }
        } catch {
            failAll(ConnectionError.protocolViolation("\(error)"))
            transport.close()
        }
    }

    /// Routes one frame: channel 0 is JSON-RPC, every other channel is a stream.
    private func dispatch(_ frame: Frame) {
        if frame.channel == 0 {
            if frame.kind == .data { handleRPC(frame.payload) }
            return
        }
        guard let handler = streams[frame.channel] else {
            unclaimed[frame.channel, default: []].append(frame)
            return
        }
        switch frame.kind {
        case .data:
            handler(.data(frame.payload))
        case .resize, .sizeControl:
            if let size = frame.gridSize() { handler(.resize(cols: size.cols, rows: size.rows)) }
        case .close:
            streams.removeValue(forKey: frame.channel)
            let reason = (try? JSONDecoder().decode(JSONValue.self, from: frame.payload)) ?? .null
            handler(.closed(reason))
        default:
            break
        }
    }

    /// Resumes the caller waiting for a reply. Notifications on channel 0 are ignored because
    /// in framed mode events arrive on their own channel.
    private func handleRPC(_ data: Data) {
        guard let message = try? RPCMessage.parse(data) else { return }
        if case .response(let id, let result) = message, let continuation = pending.removeValue(forKey: id) {
            continuation.resume(with: result.mapError { $0 as Error })
        }
    }

    /// Records the close, fails pending calls, ends every stream, and tells the owner.
    private func handleClose(_ close: TransportClose) {
        guard closeReason == nil else { return }
        closeReason = close
        failAll(ConnectionError.closed(close))
        let open = streams
        streams.removeAll()
        for (_, handler) in open { handler(.closed(["reason": "disconnected"])) }
        onClose?(close)
    }

    /// Fails every call still waiting for a reply.
    private func failAll(_ error: Error) {
        let waiting = pending
        pending.removeAll()
        for (_, continuation) in waiting { continuation.resume(throwing: error) }
    }
}
