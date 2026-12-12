//
// MachineSync.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// One machine as the person's devices share it.
public struct SyncedMachine: Codable, Equatable, Sendable {
    public var machine: MachineConfig
    /// When this entry last changed, in seconds since 1970. The newest change wins.
    public var changed: Double
    /// True when the machine was removed. The entry stays, so the removal reaches every device.
    public var removed: Bool

    /// Describes an entry.
    public init(machine: MachineConfig, changed: Double, removed: Bool = false) {
        self.machine = machine
        self.changed = changed
        self.removed = removed
    }
}

/// The machine list that the person's devices share, by machine id.
public struct MachineCloud: Codable, Equatable, Sendable {
    public var records: [String: SyncedMachine]

    /// An empty list, or one with the given entries.
    public init(records: [String: SyncedMachine] = [:]) { self.records = records }
}

/// Brings one device's machine list and the shared list in line.
public enum MachineSync {
    /// Merges a device's machines with the shared list.
    ///
    /// - `local`: the machines the device has now.
    /// - `ledger`: the shared list as this device last left it. A difference between it and
    ///   `local` is a change the person made on this device.
    /// - `cloud`: the shared list as the other devices left it.
    /// - `isSelf`: true for an entry that points at this device. It stays shared and is not
    ///   put in the device's own list, which already has the device as "This Mac".
    ///
    /// Returns the device's new list and the new shared list. A machine that is only on this
    /// Mac, the Mac itself, is never shared.
    public static func merge(
        local: [MachineConfig], ledger: MachineCloud, cloud: MachineCloud, now: Double,
        isSelf: (MachineConfig) -> Bool = { _ in false }
    ) -> (machines: [MachineConfig], cloud: MachineCloud) {
        var mine = ledger
        let shared = local.filter { !$0.isLocal }
        // What the person changed here since the last merge: new machines, edits and removals.
        for machine in shared where mine.records[machine.id]?.machine != machine || mine.records[machine.id]?.removed == true {
            mine.records[machine.id] = SyncedMachine(machine: machine, changed: now)
        }
        let present = Set(shared.map(\.id))
        for (id, record) in mine.records where !record.removed && !present.contains(id) && !isSelf(record.machine) {
            mine.records[id] = SyncedMachine(machine: record.machine, changed: now, removed: true)
        }
        // The newest change of each machine wins.
        var merged = mine
        for (id, theirs) in cloud.records {
            if let ours = merged.records[id], ours.changed >= theirs.changed { continue }
            merged.records[id] = theirs
        }
        // Two devices can each have added the same machine. One entry is kept, the same one
        // on every device, and the other is removed everywhere.
        // An entry that carries the machine's real address goes first, because a device
        // without the typed name in its SSH settings can still reach that one.
        var seen = Set<String>()
        let ordered = merged.records.filter { !$0.value.removed }.sorted {
            let first = $0.value.machine.hostName != nil, second = $1.value.machine.hostName != nil
            return first != second ? first : $0.key < $1.key
        }
        for (id, record) in ordered {
            let keys = [record.machine.identityKey, record.machine.typedKey].compactMap { $0 }
            if keys.contains(where: seen.contains) {
                merged.records[id] = SyncedMachine(machine: record.machine, changed: now, removed: true)
            } else {
                seen.formUnion(keys)
            }
        }
        // The device's list keeps its order; machines from other devices go to the end.
        var machines: [MachineConfig] = []
        var placed = Set<String>()
        for machine in local {
            if machine.isLocal { machines.append(machine); continue }
            guard let record = merged.records[machine.id], !record.removed, !isSelf(record.machine) else { continue }
            machines.append(record.machine)
            placed.insert(machine.id)
        }
        for (id, record) in merged.records.sorted(by: { $0.value.machine.name.lowercased() < $1.value.machine.name.lowercased() })
        where !record.removed && !placed.contains(id) && !isSelf(record.machine) {
            machines.append(record.machine)
        }
        return (machines, merged)
    }
}
