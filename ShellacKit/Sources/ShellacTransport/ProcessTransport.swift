//
// ProcessTransport.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

#if os(macOS)
import Foundation

/// Carries Core's protocol over a child process's stdin and stdout: `hc connect` for this
/// Mac, or `ssh <host> hc connect` for a remote machine.
public final class ProcessTransport: ByteTransport, @unchecked Sendable {
    public var onReceive: (@Sendable (Data) -> Void)?
    public var onClose: (@Sendable (TransportClose) -> Void)?

    private let executable: URL
    private let arguments: [String]
    private let environment: [String: String]?
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    /// Writes block when the pipe is full, so they run off the caller's thread, in order.
    private let writeQueue = DispatchQueue(label: "shellac.transport.write")
    private let stateQueue = DispatchQueue(label: "shellac.transport.state")
    private var stderrText = Data()
    private var closed = false

    /// Describes the process to run. Nothing starts until `start()`.
    public init(executable: URL, arguments: [String], environment: [String: String]? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
    }

    /// Launches the process and begins delivering its output.
    public func start() throws {
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // The process can end between two writes, most often while the Mac sleeps. macOS answers
        // a write to its closed pipe by ending the whole app, unless the pipe opts out.
        _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            self.onReceive?(data)
        }
        // Error output is kept (capped) because it is the only explanation of a failed login.
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            self.stateQueue.sync {
                if self.stderrText.count < 16_384 { self.stderrText.append(data) }
            }
        }
        process.terminationHandler = { [weak self] proc in
            self?.finish(exitCode: proc.terminationStatus)
        }
        try process.run()
    }

    /// Queues bytes for the process's stdin.
    public func send(_ data: Data) {
        writeQueue.async { [weak self] in
            guard let self else { return }
            // A write to a dead process throws; the termination handler reports the close.
            try? self.stdinPipe.fileHandleForWriting.write(contentsOf: data)
        }
    }

    /// Ends the process. Closing stdin first lets `hc connect` and `ssh` leave cleanly.
    public func close() {
        writeQueue.async { [weak self] in
            try? self?.stdinPipe.fileHandleForWriting.close()
        }
        if process.isRunning { process.terminate() }
    }

    /// Reports the close exactly once, after draining what the process wrote last.
    private func finish(exitCode: Int32) {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        let alreadyClosed: Bool = stateQueue.sync {
            let was = closed
            closed = true
            return was
        }
        guard !alreadyClosed else { return }
        if let rest = try? stdoutPipe.fileHandleForReading.readToEnd(), !rest.isEmpty {
            onReceive?(rest)
        }
        let tail = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
        let text: String = stateQueue.sync {
            stderrText.append(tail)
            return String(decoding: stderrText, as: UTF8.self)
        }
        onClose?(TransportClose(exitCode: exitCode, diagnostics: text))
    }
}
#endif
