//
// License.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import CryptoKit
import Foundation
import Security
import SwiftUI

/// Where the person stands with the one-time purchase.
enum LicenseStatus: Equatable {
    case licensed(email: String)
    case trial(daysLeft: Int)
    case expired
}

/// Checks license keys and tracks the trial. A key is a signed note saying who bought the
/// app; it is checked on this Mac with a public key, so no server is involved.
@MainActor
final class LicenseManager: ObservableObject {
    static let shared = LicenseManager()

    /// The public half of the signing key. Only the holder of the private half can make a
    /// key this accepts.
    static let publicKey = "y5O762/u7GqUhrYht3/gKhiok6s7fdYQ8EmOqH9bS2U="
    static let trialDays = 14

    @Published private(set) var status: LicenseStatus = .trial(daysLeft: trialDays)

    private let keychainService = "com.cloudmanic.herdrplus.license"
    private let firstRunKey = "firstRunDate"

    /// Where a person buys a license.
    static let buyURL = URL(string: "https://herdrplus.com/buy")!

    /// Works out the status from a saved key, or from how long the trial has run.
    func start() {
        if let saved = readKeychain(), let email = Self.verify(saved) {
            status = .licensed(email: email)
            return
        }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: firstRunKey) == nil { defaults.set(Date(), forKey: firstRunKey) }
        let first = defaults.object(forKey: firstRunKey) as? Date ?? Date()
        let used = Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 0
        let left = Self.trialDays - used
        status = left > 0 ? .trial(daysLeft: left) : .expired
    }

    /// Accepts a key the person typed. Returns false when the key is not genuine.
    func activate(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let email = Self.verify(trimmed) else { return false }
        writeKeychain(trimmed)
        status = .licensed(email: email)
        return true
    }

    /// Removes the saved key, for moving a license to another Mac.
    func deactivate() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService] as CFDictionary)
        start()
    }

    /// Checks a key's signature and returns the buyer's email when it is genuine.
    static func verify(_ key: String, publicKey: String = LicenseManager.publicKey) -> String? {
        let parts = key.split(separator: ".").map(String.init)
        guard parts.count == 3, parts[0] == "HP1",
              let body = decodeBase64URL(parts[1]), let signature = decodeBase64URL(parts[2]),
              let keyData = Data(base64Encoded: publicKey),
              let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              verifier.isValidSignature(signature, for: body),
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              json["product"] as? String == "herdr-plus",
              let email = json["email"] as? String else { return nil }
        return email
    }

    /// Decodes the URL-safe base64 used inside keys.
    private static func decodeBase64URL(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    /// Reads the saved key from the Keychain.
    private func readKeychain() -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService,
            kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key in the Keychain, replacing any earlier one.
    private func writeKeychain(_ key: String) {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService] as CFDictionary)
        let add: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: keychainService,
            kSecAttrAccount: "license", kSecValueData: Data(key.utf8),
        ]
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// The License tab of Settings.
struct LicenseSettings: View {
    @EnvironmentObject private var license: LicenseManager
    @State private var key = ""
    @State private var rejected = false

    var body: some View {
        Form {
            Section("Status") {
                switch license.status {
                case .licensed(let email):
                    LabeledContent("Licensed to", value: email)
                    Button("Remove License from This Mac") { license.deactivate() }
                case .trial(let days):
                    LabeledContent("Trial", value: days == 1 ? "1 day left" : "\(days) days left")
                case .expired:
                    Label("The trial has ended.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            if case .licensed = license.status {} else {
                Section {
                    LabeledContent("License key") {
                        TextField("", text: $key, prompt: Text("HP1.…"), axis: .vertical).labelsHidden()
                            .font(.system(.body, design: .monospaced))
                            .lineLimit(3, reservesSpace: true)
                    }
                    HStack {
                        Button("Activate") { rejected = !license.activate(key) }
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                        Button("Buy a License…") { NSWorkspace.shared.open(LicenseManager.buyURL) }
                    }
                    if rejected {
                        Text("That key is not valid. Check that all of it was copied.").foregroundStyle(.red).font(.callout)
                    }
                } header: {
                    Text("Enter a License")
                } footer: {
                    Text("Herdr Plus is a one-time purchase. The key is checked on this Mac; nothing is sent anywhere.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// A quiet reminder at the bottom of the sidebar once the trial is over.
struct TrialBanner: View {
    @EnvironmentObject private var license: LicenseManager
    @Environment(\.theme) private var theme
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if license.status == .expired {
            Button {
                openSettings()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal")
                    Text("Trial ended — enter a license")
                    Spacer()
                }
                .font(.system(size: theme.metrics.uiFontSize - 1.5, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.status.blocked))
                .padding(.horizontal, 16)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
