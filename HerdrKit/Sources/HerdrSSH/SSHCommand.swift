//
// SSHCommand.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrTransport

/// What one command on a machine gave back.
public struct SSHCommandResult: Sendable, Equatable {
    /// The command's exit code. 255 when the connection itself failed.
    public var exitCode: Int32
    public var output: String
    /// The command's error output, or the reason the connection failed.
    public var diagnostics: String

    /// True when the command ran and ended well.
    public var succeeded: Bool { exitCode == 0 }
    /// The failure sorted into a kind the UI knows how to explain.
    public var failure: ConnectFailure { ConnectFailure.classify(TransportClose(exitCode: exitCode, diagnostics: diagnostics)) }
}

/// Runs one command on a machine and waits for it. Used for the small jobs around a
/// connection, such as allowing the device's key.
public enum SSHCommand {
    /// Signs in, runs `line` in the machine's shell, and returns its output. The connection
    /// is dropped after `timeout` seconds.
    public static func run(_ line: String, login: SSHLogin, hostKeys: SSHHostKeyChecking, timeout: TimeInterval = 30) async -> SSHCommandResult {
        let transport = SSHTransport(login: login, command: line, hostKeys: hostKeys)
        let output = Collected()
        return await withCheckedContinuation { continuation in
            transport.onReceive = { output.append($0) }
            transport.onClose = { close in
                // The transport is held until here, so it lives as long as the command.
                _ = transport
                continuation.resume(returning: SSHCommandResult(
                    exitCode: close.exitCode ?? 255, output: output.text, diagnostics: close.diagnostics.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
            try? transport.start()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { transport.close() }
        }
    }
}

/// Gathers a command's output from the connection's thread.
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    /// Adds a chunk.
    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    /// Everything gathered so far, as text.
    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
