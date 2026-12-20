//
// AgentUsageStore.swift
// Shellac
//
// Created on 2026-12-20.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacKit

/// Every Claude account signed in on the person's machines, and how much of each plan limit
/// it has used. Machines signed in to the same account share one set of limits, so they
/// make one account here, and Anthropic is asked once for each account.
@MainActor
final class AgentUsageStore: ObservableObject {
    /// One Claude account and its limits.
    struct Account: Identifiable, Equatable {
        var info: UsageAccount
        /// The names of the machines signed in to it, in the order of the machine list.
        var machines: [String]
        /// The newest numbers, which can be from an earlier check.
        var report: UsageReport?
        /// When `report` was read.
        var checkedAt: Date?
        /// Why the numbers are old or missing, in words to show.
        var note: String?
        var id: String { info.id }
    }

    /// A machine that has no account to show, and why.
    struct Gap: Identifiable, Equatable {
        var machine: String
        var reason: String
        var id: String { machine }
    }

    /// One reading, kept for the chart.
    struct Point: Codable, Equatable, Identifiable {
        var date: Date
        var session: Double?
        var weekly: Double?
        var model: Double?
        var id: Date { date }
    }

    @Published private(set) var accounts: [Account] = []
    @Published private(set) var gaps: [Gap] = []
    @Published private(set) var checking = false
    /// When the last check ended; nil before the first one of this run.
    @Published private(set) var lastCheck: Date?
    /// The readings of each account, oldest first, by account id.
    @Published private(set) var history: [String: [Point]] = [:]

    /// The machines and their connections, given by the app.
    var source: (() -> ([MachineConfig], [String: MachineSession]))?

    /// How often the numbers are read while the page shows, and while it does not. The
    /// readings in between are what draw the chart.
    static let shownInterval: Duration = .seconds(120)
    static let hiddenInterval: Duration = .seconds(600)

    /// What is kept between runs, so the page has numbers before its first check.
    private struct Saved: Codable {
        var accounts: [String: SavedAccount] = [:]
        /// The account each machine was signed in to at its last check, by machine id.
        var machines: [String: String] = [:]
        var history: [String: [Point]] = [:]
    }

    private struct SavedAccount: Codable {
        var info: UsageAccount
        var report: UsageReport? = nil
        var checkedAt: Date? = nil
        /// The plan's name from Anthropic's profile, kept for the checks where it does not answer.
        var profilePlan: String? = nil
    }

    private var saved = Saved()
    private let file: URL
    private var loop: Task<Void, Never>?
    /// Readings are kept a little more than one week, the longest limit.
    private static let keep: TimeInterval = 8 * 86400
    /// A reading this close to the one before it takes its place, so the file stays small.
    private static let spacing: TimeInterval = 240

    /// Loads what the last run kept.
    init(cache: URL) {
        file = cache.appendingPathComponent("agent-usage.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file), let loaded = try? decoder.decode(Saved.self, from: data) {
            saved = loaded
            history = loaded.history
        }
    }

    /// Reads the numbers now and then for as long as the app runs. The first read waits a
    /// little, so the machines have time to connect.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.hiddenInterval)
            }
        }
    }

    /// Shows what the last run kept, until a check has newer numbers.
    func showSaved() {
        guard lastCheck == nil, let pair = source?() else { return }
        let (machines, sessions) = pair
        build(machines: machines, sessions: sessions, found: [:], answers: [:], checked: false, now: Date())
    }

    /// Reads whose Claude sign-in is on each connected machine, then asks Anthropic once for
    /// each account, through the machine whose sign-in lasts longest. A sign-in never leaves
    /// its machine.
    func refresh() async {
        guard !checking, let pair = source?() else { return }
        let (machines, sessions) = pair
        checking = true
        defer { checking = false }
        let now = Date()

        var found: [String: UsageProbe] = [:]
        await withTaskGroup(of: (String, UsageProbe?).self) { group in
            for machine in machines {
                guard let session = sessions[machine.id], session.phase == .connected else { continue }
                group.addTask { @MainActor in
                    let result = try? await session.exec(line: AgentUsage.script(ask: false), timeout: 20)
                    return (machine.id, result.map { AgentUsage.parse($0.stdoutText) })
                }
            }
            for await (id, probe) in group { if let probe { found[id] = probe } }
        }

        var byAccount: [String: [String]] = [:]
        for (id, probe) in found where probe.state != .signedOut {
            if let account = probe.account { byAccount[account.id, default: []].append(id) }
        }
        var answers: [String: (probe: UsageProbe, machine: String)] = [:]
        await withTaskGroup(of: (String, String, UsageProbe?).self) { group in
            for (account, ids) in byAccount {
                let usable = ids.filter { found[$0]?.isUsable(at: now) == true }
                guard let best = usable.max(by: { (found[$0]?.expiresAt ?? .distantPast) < (found[$1]?.expiresAt ?? .distantPast) }),
                      let session = sessions[best] else { continue }
                group.addTask { @MainActor in
                    let result = try? await session.exec(line: AgentUsage.script(ask: true), timeout: 40)
                    return (account, best, result.map { AgentUsage.parse($0.stdoutText) })
                }
            }
            for await (account, machine, probe) in group { if let probe { answers[account] = (probe, machine) } }
        }

        build(machines: machines, sessions: sessions, found: found, answers: answers, checked: true, now: now)
        lastCheck = Date()
        save()
    }

    /// Joins what the machines said with what was kept, and makes the lists the page shows.
    private func build(machines: [MachineConfig], sessions: [String: MachineSession], found: [String: UsageProbe],
                       answers: [String: (probe: UsageProbe, machine: String)], checked: Bool, now: Date) {
        let names = Dictionary(machines.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for (id, probe) in found {
            if probe.state == .signedOut || probe.account == nil {
                saved.machines[id] = nil
            } else if let account = probe.account {
                saved.machines[id] = account.id
                if saved.accounts[account.id] == nil { saved.accounts[account.id] = SavedAccount(info: account) }
            }
        }
        saved.machines = saved.machines.filter { names[$0.key] != nil }

        var notes: [String: String] = [:]
        for (accountID, answer) in answers {
            var entry = saved.accounts[accountID] ?? SavedAccount(info: answer.probe.account ?? UsageAccount(id: accountID))
            if let plan = answer.probe.profilePlan { entry.profilePlan = plan }
            if var info = answer.probe.account {
                info.plan = entry.profilePlan ?? info.plan
                entry.info = info
            }
            let machine = names[answer.machine] ?? "The machine"
            switch answer.probe.state {
            case .ok(let report):
                entry.report = report
                entry.checkedAt = now
                record(report, for: accountID, at: now)
            case .refused(429, _):
                notes[accountID] = "Anthropic asked Shellac to wait before it asks again."
            case .refused(401, _), .refused(403, _), .expired:
                notes[accountID] = "Anthropic did not take the Claude sign-in on \(machine). Run Claude there once to renew it."
            case .refused(let status, let message):
                notes[accountID] = "Anthropic said no (\(status))" + (message.isEmpty ? "." : ": \(message)")
            case .unreachable(let reason):
                notes[accountID] = "\(machine) could not reach Anthropic. \(reason)"
            case .found, .signedOut:
                break
            }
            saved.accounts[accountID] = entry
        }

        var members: [String: [String]] = [:]
        var order: [String] = []
        var gaps: [Gap] = []
        for machine in machines {
            if let accountID = saved.machines[machine.id] {
                if members[accountID] == nil { order.append(accountID) }
                members[accountID, default: []].append(machine.id)
            } else if checked {
                if sessions[machine.id]?.phase != .connected {
                    gaps.append(Gap(machine: machine.name, reason: "Not connected"))
                } else if found[machine.id] == nil {
                    gaps.append(Gap(machine: machine.name, reason: "Did not answer"))
                } else {
                    gaps.append(Gap(machine: machine.name, reason: "No Claude sign-in"))
                }
            }
        }

        var list: [Account] = []
        for accountID in order {
            guard let entry = saved.accounts[accountID], let ids = members[accountID] else { continue }
            let machineNames = ids.compactMap { names[$0] }
            var note = notes[accountID]
            if checked, answers[accountID] == nil {
                let connected = ids.filter { sessions[$0]?.phase == .connected }.compactMap { names[$0] }
                note = connected.isEmpty
                    ? "\(Self.list(machineNames)) \(machineNames.count == 1 ? "is" : "are") not connected."
                    : "The Claude sign-in on \(Self.list(connected)) is out of date. It renews the next time Claude runs there."
            }
            list.append(Account(info: entry.info, machines: machineNames, report: entry.report, checkedAt: entry.checkedAt, note: note))
        }
        if checked {
            saved.accounts = saved.accounts.filter { members[$0.key] != nil }
            saved.history = saved.history.filter { members[$0.key] != nil }
            history = saved.history
        }
        if list != accounts { accounts = list }
        if gaps != self.gaps { self.gaps = gaps }
    }

    /// Keeps one reading for the chart.
    private func record(_ report: UsageReport, for account: String, at now: Date) {
        var points = saved.history[account] ?? []
        points.removeAll { now.timeIntervalSince($0.date) > Self.keep }
        if let last = points.last, now.timeIntervalSince(last.date) < Self.spacing { points.removeLast() }
        points.append(Point(date: now, session: report.limit(.session)?.percent, weekly: report.limit(.weekly)?.percent,
                            model: report.limit(.weeklyModel)?.percent))
        saved.history[account] = points
    }

    /// Writes what is kept to the cache folder.
    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// Names joined for a sentence: "A", "A and B", "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}
