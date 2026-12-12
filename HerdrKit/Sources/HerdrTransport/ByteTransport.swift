//
// ByteTransport.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// Why a transport stopped carrying bytes.
public struct TransportClose: Sendable, Equatable {
    /// The carrier's exit code, when it was a process that ended.
    public var exitCode: Int32?
    /// What the carrier wrote to its error output, for telling the person what went wrong.
    public var diagnostics: String

    /// Builds a close reason.
    public init(exitCode: Int32? = nil, diagnostics: String = "") {
        self.exitCode = exitCode
        self.diagnostics = diagnostics
    }
}

/// A two-way byte pipe to one Core. Core's protocol runs unchanged over any of these, which
/// is what lets the Mac use the system `ssh` and the iPhone use its own SSH code.
public protocol ByteTransport: AnyObject {
    /// Called with each chunk of bytes from Core, on a private queue.
    var onReceive: (@Sendable (Data) -> Void)? { get set }
    /// Called once when the pipe is gone, on a private queue.
    var onClose: (@Sendable (TransportClose) -> Void)? { get set }
    /// Opens the pipe. Set the callbacks first so no bytes are missed.
    func start() throws
    /// Queues bytes for Core; order is preserved.
    func send(_ data: Data)
    /// Closes the pipe. `onClose` still fires.
    func close()
}

/// The reason a connection attempt failed, in terms a person can act on.
public enum ConnectFailure: Equatable, Sendable {
    /// SSH wanted a password, passphrase or host-key answer that only a person can give.
    case needsLogin(String)
    /// The machine answered but has no `hc` program.
    case coreMissing(String)
    /// The machine could not be reached at all.
    case unreachable(String)
    /// Anything else, with the raw text.
    case other(String)

    /// Sorts a failed carrier's exit code and error text into one of the cases above.
    public static func classify(_ close: TransportClose) -> ConnectFailure {
        let text = close.diagnostics.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        let lastLine = text.split(separator: "\n").last.map(String.init) ?? text

        let loginSigns = ["permission denied", "host key verification failed", "passphrase", "too many authentication failures", "no supported authentication", "sign_and_send_pubkey", "agent refused"]
        if loginSigns.contains(where: lower.contains) { return .needsLogin(lastLine) }

        let missingSigns = ["command not found", "hc: not found", "no such file or directory"]
        if close.exitCode == 127 || missingSigns.contains(where: lower.contains) { return .coreMissing(lastLine) }

        let unreachableSigns = ["could not resolve hostname", "timed out", "connection refused", "no route to host", "network is unreachable", "network is down", "connection closed", "connection reset", "broken pipe", "host is down"]
        if unreachableSigns.contains(where: lower.contains) { return .unreachable(lastLine) }

        return .other(lastLine.isEmpty ? "The connection ended." : lastLine)
    }
}
