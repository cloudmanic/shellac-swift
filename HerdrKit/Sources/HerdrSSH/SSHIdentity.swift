//
// SSHIdentity.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Crypto
import Foundation
import NIOSSH

/// A key the app signs in with. The app cannot use the keys or the key agent of the
/// computer, so it has a key of its own, and each machine is told to allow that key.
public struct SSHIdentity: Sendable, Equatable {
    let key: Curve25519.Signing.PrivateKey

    /// Makes a new key.
    public init() {
        key = Curve25519.Signing.PrivateKey()
    }

    /// Reads a key back from the bytes that `rawRepresentation` gave.
    public init(rawRepresentation: Data) throws {
        key = try Curve25519.Signing.PrivateKey(rawRepresentation: rawRepresentation)
    }

    /// The secret bytes of the key, for the device's keychain.
    public var rawRepresentation: Data { key.rawRepresentation }

    /// The public half as one line for a machine's `authorized_keys` file.
    public func publicKeyLine(comment: String) -> String {
        let line = String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey)
        let name = comment.split(whereSeparator: \.isWhitespace).joined(separator: "-")
        return name.isEmpty ? line : line + " " + name
    }

    /// The shell line that allows this key on a machine. It adds the key once, and makes the
    /// folder and file with the modes `sshd` asks for.
    public func installLine(comment: String) -> String {
        let line = publicKeyLine(comment: comment)
        return "mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && "
            + "(grep -qxF '\(line)' ~/.ssh/authorized_keys || echo '\(line)' >> ~/.ssh/authorized_keys)"
    }

    /// Two identities are the same when they hold the same key.
    public static func == (a: SSHIdentity, b: SSHIdentity) -> Bool { a.rawRepresentation == b.rawRepresentation }
}

/// Who to sign in as, where, and with what.
public struct SSHLogin: Sendable, Equatable {
    public var host: String
    public var port: Int
    public var user: String
    /// The app's keys, tried in this order. There is more than one when two devices each made
    /// a key before they knew of the other's.
    public var identities: [SSHIdentity]
    /// A password, tried when every key is refused. Used once, to allow the key.
    public var password: String?

    /// Describes a login.
    public init(host: String, port: Int = 22, user: String, identities: [SSHIdentity] = [], password: String? = nil) {
        self.host = host
        self.port = port
        self.user = user
        self.identities = identities
        self.password = password
    }
}
