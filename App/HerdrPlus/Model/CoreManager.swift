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
        /// True when Core on a Mac can already read the folders macOS guards.
        var hasDiskAccess = false
    }

    /// The newest version Herdr has published. Nil until the first check has an answer.
    @Published private(set) var latest: String?
    /// What is being done to a machine right now, in words to show: "Installing…".
    @Published private(set) var working: [String: String] = [:]
    /// Why the last install or update of a machine failed.
    @Published private(set) var failures: [String: String] = [:]
    @Published private(set) var facts: [String: Facts] = [:]

    private var checkedAt: Date?
    private var attempted: Set<String> = []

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

    /// Installs Core on a machine that turned out to have none. It does so once per run of
    /// the app for each machine, so an install that fails is not tried again and again.
    func installIfMissing(_ machine: MachineConfig, session: MachineSession) {
        guard !attempted.contains(machine.id) else { return }
        attempted.insert(machine.id)
        Task { await install(machine, session: session, updating: false) }
    }

    /// Learns if a connected machine is a Mac, where its Core is, and if that Core has Full
    /// Disk Access. A Mac that has no access yet is asked again each time, so the note
    /// about it goes away once the person has given the access.
    func learn(_ machineID: String, session: MachineSession) async {
        if let known = facts[machineID], !known.isMac || known.hasDiskAccess { return }
        guard session.phase == .connected else { return }
        // Only a program with Full Disk Access can list this folder, and macOS does not
        // ask the person anything when it says no. Every Mac has the folder.
        let line = "uname -s; PATH=\"$HOME/.local/bin:$PATH\" command -v herdr-core || command -v hc || echo; ls '/Library/Application Support/com.apple.TCC' >/dev/null 2>&1 && echo HPFDA"
        guard let result = try? await session.exec(line: line, timeout: 10) else { return }
        let lines = result.stdoutText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let system = lines.first, !system.isEmpty else { return }
        let next = Facts(isMac: system == "Darwin", corePath: lines.count > 1 ? lines[1] : "", hasDiskAccess: lines.contains("HPFDA"))
        if facts[machineID] != next { facts[machineID] = next }
    }

    /// Restarts Core on a machine and connects again. macOS gives new access only to a
    /// program that starts after the access was given.
    func restart(_ machine: MachineConfig, session: MachineSession?) async {
        guard working[machine.id] == nil else { return }
        working[machine.id] = "Restarting Herdr Core…"
        failures[machine.id] = nil
        do {
            try await CoreInstaller.restart(on: machine.sshHost.map { .ssh(host: $0) } ?? .local, session: machine.session)
            try? await Task.sleep(for: .seconds(1))
            session?.forceReconnect()
        } catch {
            failures[machine.id] = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        working[machine.id] = nil
    }

    /// Opens the Full Disk Access list on a Mac's own screen.
    func openDiskAccessSetting(session: MachineSession?) {
        Task { _ = try? await session?.exec(line: "open 'x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles'", timeout: 10) }
    }
}
