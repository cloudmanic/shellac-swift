//
// CoreInstaller.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// Installs and updates Herdr Core on a machine, and tells which version is the newest.
public enum CoreInstaller {
    /// Where Herdr publishes the newest version of Core.
    public static let latestURL = URL(string: "https://releases.herdr.dev/core/latest.json")!

    /// Herdr's own install line. It installs Core when the machine has none and updates it
    /// when it has one, and it keeps running terminals.
    public static let installLine = "curl -fsSL https://releases.herdr.dev/core/install.sh | sh"

    /// The version in Herdr's release file, or nil when the file is not what is expected.
    public static func parseLatest(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (object["version"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// True when version `current` is older than version `latest`. The parts are compared
    /// as numbers, so 0.1.9 is older than 0.1.10.
    public static func isOlder(_ current: String, than latest: String) -> Bool {
        /// The numbers of a version such as `hc 0.1.23` or `0.2.0-beta`.
        func parts(_ text: String) -> [Int] {
            let bare = text.split(separator: " ").last.map(String.init) ?? text
            return bare.split(whereSeparator: { $0 == "." || $0 == "-" }).prefix(3).map { Int($0) ?? 0 }
        }
        let a = parts(current), b = parts(latest)
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0, right = index < b.count ? b[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    #if os(macOS)
    /// The program and arguments that run the install line on a target. A remote machine
    /// is reached with the same `ssh` the connection uses, so it needs no other access.
    public static func command(for target: MachineTarget, line: String = installLine, extraOptions: [String] = []) -> (executable: URL, arguments: [String]) {
        switch target {
        case .local:
            return (URL(fileURLWithPath: "/bin/sh"), ["-c", line])
        case .ssh(let host):
            return (URL(fileURLWithPath: "/usr/bin/ssh"), ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10"] + extraOptions + [host, line])
        }
    }

    /// The shell line that restarts Core. Running terminals keep running through it.
    public static func restartLine(session: String?) -> String {
        var line = "PATH=\"$HOME/.local/bin:$PATH\"; "
        if let session, !session.isEmpty { line += "HC_SESSION='\(session)' " }
        return line + "hc server restart"
    }

    /// Restarts Core on a target. It runs beside Core, not through it, because Core
    /// ends everything it started when it stops.
    public static func restart(on target: MachineTarget, session: String?) async throws {
        let extra = (ProcessInfo.processInfo.environment["HERDR_PLUS_SSH_OPTIONS"] ?? "").split(separator: " ").map(String.init)
        let (executable, arguments) = command(for: target, line: restartLine(session: session), extraOptions: extra)
        let result = try await run(executable: executable, arguments: arguments, timeout: 60)
        guard result.code == 0 else {
            throw CoreInstallError(result.output.split(separator: "\n").last.map(String.init) ?? "Herdr Core did not restart.")
        }
    }

    /// Runs the install line, or another line, on a target and waits for it. Throws the
    /// line's own last output when it fails, because that says what was wrong.
    public static func install(on target: MachineTarget, line: String = installLine, timeout: TimeInterval = 300) async throws -> String {
        let extra = (ProcessInfo.processInfo.environment["HERDR_PLUS_SSH_OPTIONS"] ?? "").split(separator: " ").map(String.init)
        let (executable, arguments) = command(for: target, line: line, extraOptions: extra)
        let result = try await run(executable: executable, arguments: arguments, timeout: timeout)
        let lastLine = result.output.split(separator: "\n").last.map(String.init) ?? ""
        guard result.code == 0 else { throw CoreInstallError(lastLine.isEmpty ? "The installer stopped with code \(result.code)." : lastLine) }
        return lastLine
    }

    /// Runs a program and gives back its exit code and everything it wrote.
    static func run(executable: URL, arguments: [String], timeout: TimeInterval) async throws -> (code: Int32, output: String) {
        try await withCheckedThrowingContinuation { done in
            let process = Process()
            let pipe = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            // The reading happens on its own queue, so a program that writes a lot cannot stall.
            DispatchQueue.global(qos: .userInitiated).async {
                do { try process.run() } catch { done.resume(throwing: CoreInstallError(error.localizedDescription)); return }
                let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                stop.cancel()
                done.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
    #endif
}

/// Why Core could not be installed or updated.
public struct CoreInstallError: Error, LocalizedError, Equatable {
    public var message: String

    /// Wraps the installer's message.
    public init(_ message: String) { self.message = message }

    public var errorDescription: String? { message }
}
