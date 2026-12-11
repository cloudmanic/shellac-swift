//
// CoreManager.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrKit

/// Looks after Herdr Core on each machine: installs it where it is missing, knows the
/// newest version, and updates a machine when the person asks.
@MainActor
final class CoreManager: ObservableObject {
    /// What the app learned about a connected machine.
    struct Facts: Equatable {
        var isMac: Bool
        /// Where Core's program is on the machine.
        var corePath: String
    }

    /// The newest version Herdr has published. Nil until the first check has an answer.
    @Published private(set) var latest: String?
    /// What is being done to a machine right now, in words to show: "Installing…".
    @Published private(set) var working: [String: String] = [:]
    /// Why the last install or update of a machine failed.
    @Published private(set) var failures: [String: String] = [:]
    @Published private(set) var facts: [String: Facts] = [:]

    private var checkedAt: Date?

    /// Asks Herdr which version is the newest, at most once in six hours.
    func checkLatest() async {
        if let fixed = ProcessInfo.processInfo.environment["HERDR_PLUS_CORE_LATEST"] { latest = fixed; return }
        if let checkedAt, Date().timeIntervalSince(checkedAt) < 6 * 3600 { return }
        checkedAt = Date()
        var request = URLRequest(url: CoreInstaller.latestURL)
        request.timeoutInterval = 15
        guard let (data, _) = try? await URLSession.shared.data(for: request), let version = CoreInstaller.parseLatest(data) else { return }
        latest = version
    }

    /// True when a machine's Core is older than the newest one.
    func isOutdated(_ session: MachineSession?) -> Bool {
        guard let latest, let session, session.phase == .connected, let version = session.hello?.version else { return false }
        return CoreInstaller.isOlder(version, than: latest)
    }

    /// Installs Core on a machine, or updates it, and connects again when that is done.
    func install(_ machine: MachineConfig, session: MachineSession?, updating: Bool) async {
        guard working[machine.id] == nil else { return }
        working[machine.id] = updating ? "Updating Herdr Core…" : "Installing Herdr Core…"
        failures[machine.id] = nil
        do {
            _ = try await CoreInstaller.install(on: machine.sshHost.map { .ssh(host: $0) } ?? .local)
            // An update restarts Core. A short wait lets it come up before the app asks again.
            if updating { try? await Task.sleep(for: .seconds(1)) }
            session?.forceReconnect()
        } catch {
            failures[machine.id] = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        working[machine.id] = nil
    }

    /// Installs Core on a machine that was just added, if the first connection finds none.
    func installIfMissing(_ machine: MachineConfig, session: MachineSession) {
        Task {
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                if session.phase == .connected { return }
                if case .waiting(.coreMissing, _) = session.phase {
                    await install(machine, session: session, updating: false)
                    return
                }
                if case .waiting(.needsLogin, _) = session.phase { return }
            }
        }
    }

    /// Learns if a connected machine is a Mac and where its Core is. It is asked once per machine.
    func learn(_ machineID: String, session: MachineSession) async {
        guard facts[machineID] == nil, session.phase == .connected else { return }
        let line = "uname -s; PATH=\"$HOME/.local/bin:$PATH\" command -v herdr-core || command -v hc"
        guard let result = try? await session.exec(line: line, timeout: 10) else { return }
        let lines = result.stdoutText.split(separator: "\n").map(String.init)
        guard let system = lines.first else { return }
        facts[machineID] = Facts(isMac: system == "Darwin", corePath: lines.count > 1 ? lines[1] : "")
    }

    /// Opens the Full Disk Access list on a Mac's own screen.
    func openDiskAccessSetting(session: MachineSession?) {
        Task { _ = try? await session?.exec(line: "open 'x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles'", timeout: 10) }
    }
}
