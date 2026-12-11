//
// TerminalStream.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrProtocol

/// A live attachment to one terminal: output comes in, keys and size changes go out.
public final class TerminalStream: @unchecked Sendable {
    public let channel: UInt32
    public let terminal: Terminal
    private weak var connection: CoreConnection?
    private let lock = NSLock()
    private var handler: (@Sendable (StreamEvent) -> Void)?
    private var backlog: [StreamEvent] = []
    private var closed = false

    /// Binds a stream to its channel and starts collecting events until a handler is set.
    init(channel: UInt32, terminal: Terminal, connection: CoreConnection) {
        self.channel = channel
        self.terminal = terminal
        self.connection = connection
        connection.claimStream(channel) { [weak self] event in
            self?.receive(event)
        }
    }

    /// Sets where output goes. Events that arrived first are replayed in order, so the first
    /// paint is never lost between attaching and the view being ready.
    public func onEvent(_ handler: @escaping @Sendable (StreamEvent) -> Void) {
        lock.lock()
        self.handler = handler
        let waiting = backlog
        backlog.removeAll()
        lock.unlock()
        for event in waiting { handler(event) }
    }

    /// Sends typed or pasted bytes to the program.
    public func send(_ data: Data) {
        guard !data.isEmpty else { return }
        // Core rejects frames over 16 MiB, and smaller frames keep a big paste from stalling.
        var offset = 0
        while offset < data.count {
            let end = min(offset + 64 * 1024, data.count)
            connection?.send(Frame(channel: channel, kind: .data, payload: data.subdata(in: offset..<end)))
            offset = end
        }
    }

    /// Tells Core this viewer's grid size, which claims control of the terminal's size.
    public func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0 else { return }
        connection?.send(.resize(channel: channel, cols: UInt16(clamping: cols), rows: UInt16(clamping: rows)))
    }

    /// Tells Core whether this viewer has keyboard focus.
    public func setFocus(_ focused: Bool) {
        connection?.send(.focus(channel: channel, focused: focused))
    }

    /// Returns credit for bytes the view has drawn. Core stops sending when credit runs out,
    /// so calling this only after drawing is what keeps a flood of output from freezing the app.
    public func acknowledge(bytes: Int) {
        guard bytes > 0 else { return }
        connection?.send(.credit(channel: channel, bytes: UInt32(clamping: bytes)))
    }

    /// Detaches from the terminal. The program keeps running in Core.
    public func close() {
        lock.lock()
        let wasClosed = closed
        closed = true
        handler = nil
        lock.unlock()
        guard !wasClosed else { return }
        connection?.send(Frame(channel: channel, kind: .close))
        connection?.releaseStream(channel)
    }

    /// Delivers an event to the handler, or holds it until one is set.
    private func receive(_ event: StreamEvent) {
        lock.lock()
        if case .closed = event { closed = true }
        guard let handler else {
            backlog.append(event)
            lock.unlock()
            return
        }
        lock.unlock()
        handler(event)
    }
}
