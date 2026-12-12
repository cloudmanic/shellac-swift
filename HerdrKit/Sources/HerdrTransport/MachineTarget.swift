//
// MachineTarget.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// How to reach one machine's Core.
public enum MachineTarget: Codable, Equatable, Hashable, Sendable {
    /// The Core on this Mac.
    case local
    /// A Core reached with the system `ssh`. `host` is anything `ssh` accepts, including an
    /// alias from the person's own SSH config.
    case ssh(host: String)

    /// A short description for the UI.
    public var summary: String {
        switch self {
        case .local: return "This Mac"
        case .ssh(let host): return host
        }
    }
}

/// The shell line that starts the conversation with Core on a remote machine.
public enum CoreCommand {
    /// The line for a Core session; nil or empty means the machine's default session.
    public static func connectLine(session: String?) -> String {
        // A non-interactive remote shell often lacks ~/.local/bin, where Core installs itself.
        var line = "PATH=\"$HOME/.local/bin:$PATH\"; "
        if let session, !session.isEmpty { line += "HC_SESSION='\(session)' " }
        return line + "exec hc connect"
    }
}

#if os(macOS)
/// Builds the process that carries Core's protocol for a target.
public enum TransportFactory {
    /// Where `hc` is installed when the app is started from the Dock, which gets a bare PATH.
    static let localCandidates = [
        "~/.local/bin/hc", "/usr/local/bin/hc", "/opt/homebrew/bin/hc",
        "/Applications/Herdr Core.app/Contents/MacOS/hc",
    ]

    /// Finds the `hc` program on this Mac, or nil when Core is not installed.
    public static func localCoreBinary() -> URL? {
        let fm = FileManager.default
        for candidate in localCandidates {
            let path = (candidate as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    /// The `ssh` arguments for a remote Core. BatchMode makes `ssh` fail instead of asking a
    /// question nobody can see; the keep-alive options find a dead line in under a minute.
    public static func sshArguments(host: String, session: String?, extraOptions: [String] = []) -> [String] {
        return [
            "-T",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=10",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
        ] + extraOptions + [host, CoreCommand.connectLine(session: session)]
    }

    /// Creates the transport for a target. Throws `ConnectFailure.coreMissing` when this Mac
    /// has no Core to talk to.
    public static func make(target: MachineTarget, session: String?, extraEnvironment: [String: String] = [:]) throws -> ProcessTransport {
        var env = ProcessInfo.processInfo.environment
        env.merge(extraEnvironment) { _, new in new }
        switch target {
        case .local:
            guard let hc = localCoreBinary() else {
                throw ConnectFailureError(.coreMissing("Herdr Core is not installed on this Mac."))
            }
            if let session, !session.isEmpty { env["HC_SESSION"] = session } else { env.removeValue(forKey: "HC_SESSION") }
            return ProcessTransport(executable: hc, arguments: ["connect"], environment: env)
        case .ssh(let host):
            // Extra `ssh` options for tests, so a test can use its own known-hosts file.
            let extra = (env["HERDR_PLUS_SSH_OPTIONS"] ?? "").split(separator: " ").map(String.init)
            return ProcessTransport(
                executable: URL(fileURLWithPath: "/usr/bin/ssh"),
                arguments: sshArguments(host: host, session: session, extraOptions: extra),
                environment: env
            )
        }
    }
}
#endif

/// Wraps a `ConnectFailure` so it can be thrown.
public struct ConnectFailureError: Error, Equatable {
    public var failure: ConnectFailure

    /// Wraps a failure.
    public init(_ failure: ConnectFailure) { self.failure = failure }
}
