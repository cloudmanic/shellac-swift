//
// DeviceKey.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrSSH
import Security

/// Keeps this device's SSH key in the keychain. The key never leaves the device, and each
/// machine is told to allow it.
enum DeviceKey {
    private static let service = "com.cloudmanic.herdrplus.device-key"
    private static let account = "ssh-ed25519"

    /// The device's key, made on first use.
    ///
    /// A new key is only made when the keychain says there is none. When the keychain cannot
    /// be read for another reason, the key that every machine already allows must not be
    /// replaced, so a key for this run only is handed out.
    static func load() -> SSHIdentity {
        let found = read()
        if let data = found.data, let identity = try? SSHIdentity(rawRepresentation: data) { return identity }
        let made = SSHIdentity()
        if found.missing { save(made.rawRepresentation) }
        return made
    }

    /// What identifies the key in the keychain.
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// Reads the key's bytes. `missing` is true only when there is no key at all.
    private static func read() -> (data: Data?, missing: Bool) {
        var ask = query
        ask[kSecReturnData as String] = true
        ask[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(ask as CFDictionary, &result)
        if status == errSecSuccess { return (result as? Data, false) }
        #if targetEnvironment(simulator)
        // A simulator build can be without the signing the keychain asks for.
        if let data = try? Data(contentsOf: simulatorFile) { return (data, false) }
        return (nil, true)
        #else
        return (nil, status == errSecItemNotFound)
        #endif
    }

    /// Stores the key's bytes. They can be read after the device was unlocked once, so a
    /// connection can come back while the screen is locked, and they stay on this device.
    private static func save(_ data: Data) {
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        #if targetEnvironment(simulator)
        if status != errSecSuccess {
            try? FileManager.default.createDirectory(at: simulatorFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: simulatorFile, options: .atomic)
        }
        #else
        _ = status
        #endif
    }

    #if targetEnvironment(simulator)
    /// Where the key is kept in a simulator whose keychain refuses the app.
    private static var simulatorFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("device-key")
    }
    #endif
}
