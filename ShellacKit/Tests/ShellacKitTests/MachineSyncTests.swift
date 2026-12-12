//
// MachineSyncTests.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacConfig
import ShellacTransport
import XCTest

/// Checks how a device's machine list and the shared list are brought in line.
final class MachineSyncTests: XCTestCase {
    /// A machine with a real address and account.
    private func machine(_ id: String, _ name: String, host: String, user: String = "sam") -> MachineConfig {
        var machine = MachineConfig(id: id, name: name, sshHost: host)
        machine.user = user
        return machine
    }

    private let thisMac = MachineConfig(id: "local", name: "This Mac", sshHost: nil)

    /// A machine added on one device is shared, and the Mac itself is not.
    func testNewMachineIsShared() {
        let studio = machine("a", "Studio", host: "studio.local")
        let result = MachineSync.merge(local: [thisMac, studio], ledger: MachineCloud(), cloud: MachineCloud(), now: 10)
        XCTAssertEqual(result.machines, [thisMac, studio])
        XCTAssertEqual(result.cloud.records, ["a": SyncedMachine(machine: studio, changed: 10)])
    }

    /// A machine another device added shows up here, after the ones this device has.
    func testMachineFromAnotherDeviceArrives() {
        let studio = machine("a", "Studio", host: "studio.local")
        let cloud = MachineCloud(records: ["a": SyncedMachine(machine: studio, changed: 5)])
        let result = MachineSync.merge(local: [thisMac], ledger: MachineCloud(), cloud: cloud, now: 10)
        XCTAssertEqual(result.machines, [thisMac, studio])
        XCTAssertEqual(result.cloud, cloud)
    }

    /// A machine removed here is removed for every device, and stays removed.
    func testRemovalIsShared() {
        let studio = machine("a", "Studio", host: "studio.local")
        let before = MachineCloud(records: ["a": SyncedMachine(machine: studio, changed: 5)])
        let result = MachineSync.merge(local: [thisMac], ledger: before, cloud: before, now: 10)
        XCTAssertEqual(result.machines, [thisMac])
        XCTAssertEqual(result.cloud.records["a"], SyncedMachine(machine: studio, changed: 10, removed: true))
        // A device that still has the machine drops it when the removal arrives.
        let other = MachineSync.merge(local: [studio], ledger: before, cloud: result.cloud, now: 12)
        XCTAssertEqual(other.machines, [])
        XCTAssertEqual(other.cloud, result.cloud)
    }

    /// The newest change of a machine wins, whichever device made it.
    func testNewestChangeWins() {
        let old = machine("a", "Studio", host: "studio.local")
        var renamed = old
        renamed.name = "Studio Mac"
        let ledger = MachineCloud(records: ["a": SyncedMachine(machine: old, changed: 5)])
        let cloud = MachineCloud(records: ["a": SyncedMachine(machine: renamed, changed: 8)])
        XCTAssertEqual(MachineSync.merge(local: [old], ledger: ledger, cloud: cloud, now: 10).machines, [renamed])
        // A change made here after that one is kept.
        var mine = old
        mine.name = "Desk"
        let result = MachineSync.merge(local: [mine], ledger: ledger, cloud: cloud, now: 10)
        XCTAssertEqual(result.machines, [mine])
        XCTAssertEqual(result.cloud.records["a"]?.changed, 10)
    }

    /// The same machine added on two devices becomes one entry, the same one on both.
    func testSameMachineFromTwoDevicesIsOne() {
        let here = machine("b", "Studio", host: "Studio.local")
        let there = machine("a", "studio", host: "studio.local")
        let cloud = MachineCloud(records: ["a": SyncedMachine(machine: there, changed: 5)])
        let result = MachineSync.merge(local: [here], ledger: MachineCloud(), cloud: cloud, now: 10)
        XCTAssertEqual(result.machines, [there])
        XCTAssertEqual(result.cloud.records["b"]?.removed, true)
        XCTAssertEqual(result.cloud.records["a"]?.removed, false)
    }

    /// An entry that points at this Mac stays shared and is not listed here a second time.
    func testEntryForThisMacIsNotListed() {
        let me = machine("a", "Rager", host: "rager")
        let cloud = MachineCloud(records: ["a": SyncedMachine(machine: me, changed: 5)])
        let first = MachineSync.merge(local: [thisMac], ledger: MachineCloud(), cloud: cloud, now: 10) { $0.id == "a" }
        XCTAssertEqual(first.machines, [thisMac])
        XCTAssertEqual(first.cloud, cloud)
        // The next merge does not take the missing entry for a removal.
        let second = MachineSync.merge(local: first.machines, ledger: first.cloud, cloud: cloud, now: 20) { $0.id == "a" }
        XCTAssertEqual(second.cloud, cloud)
    }

    /// The address the app signs in at comes from the real address when there is one.
    func testEndpoint() {
        var alias = MachineConfig(name: "Box", sshHost: "box")
        XCTAssertNil(alias.endpoint)
        alias.user = "sam"
        alias.hostName = "box.example.com"
        alias.port = 2222
        XCTAssertEqual(alias.endpoint?.host, "box.example.com")
        XCTAssertEqual(alias.endpoint?.port, 2222)
        let typed = MachineConfig(name: "Box", sshHost: "kim@10.0.0.4")
        XCTAssertEqual(typed.endpoint?.user, "kim")
        XCTAssertEqual(typed.endpoint?.host, "10.0.0.4")
        XCTAssertNil(thisMac.endpoint)
    }

    /// The settings `ssh -G` prints are read, and a jump host is noticed.
    func testResolvedHost() {
        let plain = ResolvedHost.parse("host box\nuser sam\nhostname box.example.com\nport 2222\nproxyjump none\n")
        XCTAssertEqual(plain, ResolvedHost(hostName: "box.example.com", user: "sam", port: 2222, needsSystemSSH: false))
        let jump = ResolvedHost.parse("user sam\nhostname inner\nport 22\nproxyjump gate.example.com\n")
        XCTAssertEqual(jump?.needsSystemSSH, true)
        XCTAssertNil(ResolvedHost.parse("usage: ssh"))
    }

    /// Two Macs that typed the same name for one machine, and reach it at two addresses,
    /// end with one entry: the one that carries the real address.
    func testSameTypedNameAtTwoAddressesIsOne() {
        var byNumber = MachineConfig(id: "b", name: "Autumn", sshHost: "autumn")
        byNumber.user = "spicer"
        byNumber.hostName = "100.91.89.27"
        var byName = MachineConfig(id: "a", name: "Autumn", sshHost: "autumn")
        byName.user = "spicer"
        let cloud = MachineCloud(records: ["b": SyncedMachine(machine: byNumber, changed: 10)])
        let result = MachineSync.merge(local: [byName], ledger: MachineCloud(), cloud: cloud, now: 20)
        XCTAssertEqual(result.machines.map(\.id), ["b"])
        XCTAssertEqual(result.cloud.records["a"]?.removed, true)
        XCTAssertEqual(result.cloud.records["b"]?.removed, false)
    }
}
