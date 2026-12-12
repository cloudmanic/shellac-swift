//
// AppKeys.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrKit
import HerdrSSH
import Security

/// The SSH key the app signs in with. It is kept in the person's iCloud Keychain, so the Mac,
/// iPhone and iPad apps all hold the same key, and a machine that allows it lets all of them in.
enum AppKeys {
    private static let service = "com.cloudmanic.herdrplus.app-key"
    /// The keychain group both apps can read.
    private static let group = "AA76KHYRNV.com.cloudmanic.herdrplus.shared"
    /// The name a machine sees beside the key in its `authorized_keys` file.
    static let comment = "herdr-plus"

    /// One key as it is stored, with the time it was made.
    private struct Stored: Codable {
        var key: Data
        var created: Double
    }

    /// Every key, oldest first. Two devices can each make a key before they know of the
    /// other's, so there can be more than one, and a sign-in offers all of them.
    static func all(paths: HerdrPaths) -> [SSHIdentity] {
        read(paths: paths).stored.sorted { ($0.created, $0.key.base64EncodedString()) < ($1.created, $1.key.base64EncodedString()) }
            .compactMap { try? SSHIdentity(rawRepresentation: $0.key) }
    }

    /// The key that is added to a new machine: the oldest, which is the same on every device.
    /// With `creating`, a key is made when the keychain says there is none. It is not made
    /// when the keychain cannot be read, because a key that machines already allow could be
    /// there.
    static func primary(paths: HerdrPaths, creating: Bool) -> SSHIdentity? {
        if let first = all(paths: paths).first { return first }
        guard creating, read(paths: paths).empty else { return nil }
        let made = SSHIdentity()
        save(Stored(key: made.rawRepresentation, created: Date().timeIntervalSince1970), identity: made, paths: paths)
        return all(paths: paths).first
    }

    /// The line a machine needs in `~/.ssh/authorized_keys`, or nil when no key was made yet.
    static func publicKeyLine(paths: HerdrPaths) -> String? {
        primary(paths: paths, creating: false)?.publicKeyLine(comment: comment)
    }

    /// A file that holds the keys when the keychain is not used: for a run with its own
    /// settings folder, and for a build without the signing the keychain asks for.
    private static func file(paths: HerdrPaths) -> URL { paths.cache.appendingPathComponent("app-keys.json") }

    /// The key file of a run that keeps its keys in a file by design, or nil.
    private static func chosenFile(paths: HerdrPaths) -> URL? {
        let environment = ProcessInfo.processInfo.environment
        #if DEBUG
        if let path = environment["HERDR_PLUS_KEY_FILE"], !path.isEmpty { return URL(fileURLWithPath: path) }
        #endif
        if let home = environment["HERDR_PLUS_HOME"], !home.isEmpty { return file(paths: paths) }
        return nil
    }

    /// What identifies the app's keys in the keychain.
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccessGroup as String: group, kSecAttrSynchronizable as String: true,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// Reads the stored keys. `empty` is true only when the store answered and holds none.
    private static func read(paths: HerdrPaths) -> (stored: [Stored], empty: Bool) {
        if let url = chosenFile(paths: paths) { return readFile(url) }
        var ask = query
        ask[kSecReturnData as String] = true
        ask[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(ask as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            let stored = (result as? [Data] ?? []).compactMap { try? JSONDecoder().decode(Stored.self, from: $0) }
            return (stored, stored.isEmpty)
        case errSecItemNotFound:
            return ([], true)
        case errSecMissingEntitlement:
            return readFile(file(paths: paths))
        default:
            return ([], false)
        }
    }

    /// Stores a new key.
    private static func save(_ stored: Stored, identity: SSHIdentity, paths: HerdrPaths) {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        if let url = chosenFile(paths: paths) { return writeFile(url, adding: stored) }
        var item = query
        // The public half names the item, so two devices that each made a key keep both.
        item[kSecAttrAccount as String] = identity.publicKeyLine(comment: "")
        item[kSecAttrLabel as String] = "Herdr Plus SSH key"
        item[kSecValueData as String] = data
        // Readable after the first unlock, so a connection can come back while the screen is locked.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(item as CFDictionary, nil) == errSecMissingEntitlement { writeFile(file(paths: paths), adding: stored) }
    }

    /// Reads the key file.
    private static func readFile(_ url: URL) -> (stored: [Stored], empty: Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], true) }
        guard let data = try? Data(contentsOf: url), let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return ([], false) }
        return (stored, stored.isEmpty)
    }

    /// Adds a key to the key file, which only the person's account can read.
    private static func writeFile(_ url: URL, adding stored: Stored) {
        let all = readFile(url).stored + [stored]
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
