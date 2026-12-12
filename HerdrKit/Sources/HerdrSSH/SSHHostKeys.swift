//
// SSHHostKeys.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// Decides if a machine is the one it claims to be, from the key it shows.
public protocol SSHHostKeyChecking: Sendable {
    /// True when the key may be trusted for this host and port. `key` is in the form
    /// `ssh-ed25519 AAAA…`.
    func accepts(host: String, port: Int, key: String) -> Bool
}

/// Remembers the key each machine showed the first time, and refuses a different key later.
/// This is the "accept new" rule of `ssh`: the first meeting is trusted, a change is not.
public final class KnownHosts: SSHHostKeyChecking, @unchecked Sendable {
    private let url: URL?
    private let lock = NSLock()
    private var keys: [String: String]

    /// Opens the list kept in a file. With no file the list lives only as long as the object.
    public init(url: URL? = nil) {
        self.url = url
        keys = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    /// The name a host is kept under.
    private func name(_ host: String, _ port: Int) -> String { "\(host.lowercased()):\(port)" }

    /// Trusts a key that is new, and a key that is the one remembered.
    public func accepts(host: String, port: Int, key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let name = name(host, port)
        if let known = keys[name] { return known == key }
        keys[name] = key
        save()
        return true
    }

    /// Forgets a machine's key, so that its next key is trusted. For a machine that was set up again.
    public func forget(host: String, port: Int) {
        lock.lock()
        defer { lock.unlock() }
        keys.removeValue(forKey: name(host, port))
        save()
    }

    /// Writes the list to its file. Called with the lock held.
    private func save() {
        guard let url, let data = try? JSONEncoder().encode(keys) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
