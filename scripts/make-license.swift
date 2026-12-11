//
// make-license.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//
// Usage:
//   swift scripts/make-license.swift --new-key            Create the signing key (once) and print the PUBLIC key.
//   swift scripts/make-license.swift person@example.com   Print a license key for that person.
//
// The private signing key lives outside the repository, at
// ~/.config/herdr-plus/license-signing-key (mode 600). Whoever holds it can mint licenses.

import CryptoKit
import Foundation

let keyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/herdr-plus/license-signing-key")

/// Base64 without the characters that are awkward in a key people copy and paste.
func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

/// Reads the private signing key from its file.
func loadKey() throws -> Curve25519.Signing.PrivateKey {
    let text = try String(contentsOf: keyURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let raw = Data(base64Encoded: text) else { throw CocoaError(.fileReadCorruptFile) }
    return try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
}

let args = CommandLine.arguments.dropFirst()
guard let first = args.first else {
    print("usage: make-license.swift --new-key | <email>")
    exit(2)
}

if first == "--new-key" {
    if FileManager.default.fileExists(atPath: keyURL.path) {
        // Replacing the key would make every license already sold stop working.
        let key = try loadKey()
        print("A signing key already exists. Public key:\n\(key.publicKey.rawRepresentation.base64EncodedString())")
        exit(0)
    }
    let key = Curve25519.Signing.PrivateKey()
    try FileManager.default.createDirectory(at: keyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try key.rawRepresentation.base64EncodedString().write(to: keyURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    print("Public key:\n\(key.publicKey.rawRepresentation.base64EncodedString())")
    exit(0)
}

let key = try loadKey()
let payload: [String: Any] = ["email": first, "issued": Int(Date().timeIntervalSince1970), "product": "herdr-plus"]
let body = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
let signature = try key.signature(for: body)
print("HP1.\(base64url(body)).\(base64url(signature))")
