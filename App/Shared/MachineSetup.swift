//
// MachineSetup.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrKit

/// How the one-time work to let the app's key into a machine stands, in words to show.
struct MachineSetup: Equatable {
    /// What is done so far, one sentence per step.
    var done: [String] = []
    /// What is being done right now.
    var now: String?
    /// True when the app cannot get in by itself and the person's password is the way on.
    var needsPassword = false
    /// Why the last try did not work.
    var error: String?

    /// Notes a finished step and what comes next.
    mutating func finish(_ steps: String..., next: String? = nil) {
        done += steps.filter { !done.contains($0) }
        now = next
        needsPassword = false
        error = nil
    }

    /// What the app tells the person before it adds its key to a machine.
    static func explanation(for name: String) -> String {
        "Herdr Plus has its own SSH key. The key is kept in your iCloud Keychain, so your Mac, iPhone and iPad all use the same one. "
            + "Herdr Plus adds this key to \(name) one time. After that, every one of your devices connects to \(name) with it."
    }

    /// Says in plain words why a machine could not be reached or signed in to.
    static func words(for failure: ConnectFailure, machine: MachineConfig, signedInWithPassword: Bool = false) -> String {
        switch failure {
        case .needsLogin(let text):
            if text.lowercased().contains("host key") { return "\(machine.name) shows a different identity than the last time." }
            return signedInWithPassword ? "\(machine.name) did not accept that password." : "\(machine.name) does not know the Herdr Plus key yet."
        case .coreMissing:
            return "Herdr Core is not installed on \(machine.name)."
        case .unreachable:
            return "This device cannot reach \(machine.endpoint?.host ?? machine.sshHost ?? machine.name). Check the address, and that both are on the same network or VPN."
        case .other(let text):
            // The app's SSH code and the machine's SSH server share no way to set up a safe line.
            if text.contains("keyExchangeNegotiationFailure") {
                return "The SSH server of \(machine.name) is of a kind Herdr Plus cannot talk to. It can be too old."
            }
            return text
        }
    }
}
