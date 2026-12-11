//
// LinkManager.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrKit

/// Keeps every machine's Herdr Core aware of the other machines, so an agent on one can
/// reach a terminal on another with no app in the middle. It tests `ssh` between each
/// pair, links the pairs that work, and says which pairs do not.
@MainActor
final class LinkManager: ObservableObject {
    /// How one machine stands toward another.
    enum State: Equatable {
        case linked
        /// `ssh` or Core said no; the text is their last line.
        case failed(String)
        /// `ssh` reached a machine, but not the one meant. The text is its host name.
        case wrongMachine(String)
        /// The first machine is not connected to the app, so it could not be asked.
        case unknown
    }

    /// One direction between two machines.
    struct Link: Identifiable, Equatable {
        var from: MachineConfig
        var to: MachineConfig
        /// What `from` gives `ssh` to reach `to`.
        var address: String
        var state: State
        var id: String { from.id + ">" + to.id }
    }

    @Published private(set) var links: [Link] = []
    @Published private(set) var checking = false
    private var pending: Task<Void, Never>?
    private var again = false

    /// This Mac's short host name, which is how other machines most often know it.
    static let localHost = (ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "mac").lowercased()

    /// How the other machines know a machine: its name in their lists and its address.
    static func peer(for machine: MachineConfig) -> LinkPeer {
        let address = machine.linkAddress.flatMap { $0.isEmpty ? nil : $0 } ?? machine.sshHost ?? localHost
        return LinkPeer(name: machine.isLocal ? localHost : MachineLinks.name(for: machine.name), address: address, session: machine.session)
    }

    /// Checks soon. Calls that come close together, as when the app starts and each
    /// machine connects, make one check.
    func schedule(_ model: AppModel) {
        pending?.cancel()
        pending = Task { [weak self, weak model] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, let model else { return }
            await self.sync(machines: model.machines, sessions: model.sessions)
        }
    }

    /// Tests every pair and brings each connected machine's list in line.
    func sync(machines: [MachineConfig], sessions: [String: MachineSession]) async {
        // A check that is asked for during a check runs after it, with the newest machines.
        guard !checking else { again = true; return }
        checking = true
        defer { checking = false }
        let connected = machines.filter { sessions[$0.id]?.phase == .connected }
        var probes: [String: LinkProbe] = [:]
        await withTaskGroup(of: (String, LinkProbe?).self) { group in
            for machine in connected {
                guard let session = sessions[machine.id] else { continue }
                let peers = machines.filter { $0.id != machine.id }.map(Self.peer(for:))
                group.addTask { @MainActor in
                    // First what the machine knows, then tries for only the peers in doubt.
                    guard let first = try? await session.exec(line: MachineLinks.probeScript(peers: [], session: machine.session), timeout: 20) else { return (machine.id, nil) }
                    var probe = MachineLinks.parseProbe(first.stdoutText)
                    let untested = MachineLinks.untested(probe: probe, peers: peers)
                    for peer in peers where !untested.contains(peer) { probe.tries[peer.name] = .init(code: 0, text: "") }
                    if !untested.isEmpty, let second = try? await session.exec(line: MachineLinks.probeScript(peers: untested, session: machine.session), timeout: Double(MachineLinks.tryLimit + 15)) {
                        probe.tries.merge(MachineLinks.parseProbe(second.stdoutText).tries) { _, new in new }
                    }
                    return (machine.id, probe)
                }
            }
            for await (id, probe) in group { probes[id] = probe }
        }
        var next: [Link] = []
        for from in machines {
            let others = machines.filter { $0.id != from.id }
            guard let probe = probes[from.id], let session = sessions[from.id] else {
                next += others.map { Link(from: from, to: $0, address: Self.peer(for: $0).address, state: .unknown) }
                continue
            }
            var states: [String: State] = [:]
            var reachable: Set<String> = []
            for to in others {
                let peer = Self.peer(for: to)
                guard let attempt = probe.tries[peer.name] else { states[to.id] = .failed("No answer."); continue }
                if attempt.code == MachineLinks.stoppedCode {
                    states[to.id] = .failed("No answer in \(MachineLinks.tryLimit) seconds.")
                } else if attempt.code != 0 {
                    states[to.id] = .failed(attempt.text)
                } else if let host = probes[to.id]?.host, !host.isEmpty, !attempt.text.isEmpty, host != attempt.text {
                    // The same short name can point at another computer from this machine.
                    states[to.id] = .wrongMachine(attempt.text)
                } else {
                    states[to.id] = .linked
                    reachable.insert(peer.name)
                }
            }
            let plan = MachineLinks.plan(probe: probe, peers: others.map(Self.peer(for:)), reachable: reachable)
            if !plan.remove.isEmpty || !plan.add.isEmpty {
                let script = MachineLinks.applyScript(remove: plan.remove, add: plan.add, session: from.session)
                let failed = (try? await session.exec(line: script, timeout: 90)).map { MachineLinks.parseApply($0.stdoutText) }
                for to in others where plan.add.contains(where: { $0.name == Self.peer(for: to).name }) {
                    if let failed, let reason = failed[Self.peer(for: to).name] { states[to.id] = .failed(reason) }
                    if failed == nil { states[to.id] = .failed("Herdr Core did not answer.") }
                }
            }
            next += others.map { Link(from: from, to: $0, address: Self.peer(for: $0).address, state: states[$0.id] ?? .unknown) }
        }
        if next != links { links = next }
        if again {
            again = false
            checking = false
            await sync(machines: machines, sessions: sessions)
        }
    }

    /// Takes the names Herdr Plus added out of a machine's list, for a machine that is
    /// being removed from the app.
    func unlink(_ machine: MachineConfig, session: MachineSession) async {
        guard session.phase == .connected,
              let result = try? await session.exec(line: MachineLinks.probeScript(peers: [], session: machine.session), timeout: 15) else { return }
        let owned = MachineLinks.parseProbe(result.stdoutText).owned
        guard !owned.isEmpty else { return }
        _ = try? await session.exec(line: MachineLinks.applyScript(remove: owned, add: [], session: machine.session), timeout: 30)
    }
}
