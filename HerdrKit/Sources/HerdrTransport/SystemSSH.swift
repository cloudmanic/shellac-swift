//
// SystemSSH.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// What this Mac's own SSH settings say about a host.
public struct ResolvedHost: Equatable, Sendable {
    /// The real address behind the name the person typed.
    public var hostName: String
    public var user: String
    public var port: Int
    /// True when the settings send the connection through another machine or program.
    public var needsSystemSSH: Bool

    /// Describes a host.
    public init(hostName: String, user: String, port: Int, needsSystemSSH: Bool) {
        self.hostName = hostName
        self.user = user
        self.port = port
        self.needsSystemSSH = needsSystemSSH
    }

    /// Reads the output of `ssh -G`, which lists every setting as `name value`.
    public static func parse(_ output: String) -> ResolvedHost? {
        var values: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            if parts.count == 2, values[parts[0]] == nil { values[parts[0]] = parts[1] }
        }
        guard let host = values["hostname"], let user = values["user"], !host.isEmpty, !user.isEmpty else { return nil }
        let through = [values["proxyjump"], values["proxycommand"]].compactMap { $0 }.contains { !$0.isEmpty && $0 != "none" }
        return ResolvedHost(hostName: host, user: user, port: values["port"].flatMap(Int.init) ?? 22, needsSystemSSH: through)
    }
}

#if os(macOS)
/// The Mac's own `ssh` program. The app uses it for one thing: to sign in to a new machine
/// the way the person already can, so that the app's key can be added there.
public enum SystemSSH {
    /// Extra `ssh` options for tests, so a test can use its own settings file.
    private static var extraOptions: [String] {
        (ProcessInfo.processInfo.environment["HERDR_PLUS_SSH_OPTIONS"] ?? "").split(separator: " ").map(String.init)
    }

    /// Asks `ssh` what it would connect to for a host. Nothing is sent over the network.
    public static func resolve(host: String) async -> ResolvedHost? {
        guard let result = try? await CoreInstaller.run(
            executable: URL(fileURLWithPath: "/usr/bin/ssh"), arguments: extraOptions + ["-G", host], timeout: 10
        ), result.code == 0 else { return nil }
        return ResolvedHost.parse(result.output)
    }

    /// Runs a shell line on a host with the Mac's own `ssh`, which signs in with the keys the
    /// person already has. It never asks a question, so it fails when a password is needed.
    /// The account and port are given for a host that this Mac's SSH settings do not know.
    public static func run(_ line: String, host: String, user: String? = nil, port: Int? = nil, timeout: TimeInterval = 30) async -> (code: Int32, output: String) {
        var arguments = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10"] + extraOptions
        if let user, !host.contains("@") { arguments += ["-l", user] }
        if let port { arguments += ["-p", String(port)] }
        arguments += [host, line]
        return (try? await CoreInstaller.run(executable: URL(fileURLWithPath: "/usr/bin/ssh"), arguments: arguments, timeout: timeout)) ?? (255, "")
    }
}
#endif
