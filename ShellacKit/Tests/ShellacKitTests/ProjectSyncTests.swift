//
// ProjectSyncTests.swift
// Shellac
//
// Created on 2026-12-15.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacConfig
import XCTest

/// Checks how a device's project lists and the shared lists are brought in line.
final class ProjectSyncTests: XCTestCase {
    /// The first device to share sends its lists.
    func testFirstDeviceSendsItsLists() {
        let result = ProjectSync.merge(order: ["A", "B"], empty: ["B"], ledger: nil, cloud: nil, now: 10)
        XCTAssertEqual(result, SharedProjects(order: ["A", "B"], empty: ["B"], changed: 10))
    }

    /// A device that shares for the first time takes the order set on another device, and
    /// keeps its own projects after it.
    func testNewDeviceJoinsTheSharedOrder() {
        let cloud = SharedProjects(order: ["C", "A"], empty: ["C"], changed: 5)
        let result = ProjectSync.merge(order: ["A", "D"], empty: ["D"], ledger: nil, cloud: cloud, now: 10)
        XCTAssertEqual(result, SharedProjects(order: ["C", "A", "D"], empty: ["C", "D"], changed: 10))
    }

    /// A new device with nothing of its own takes the shared lists as they are.
    func testEmptyNewDeviceTakesTheSharedLists() {
        let cloud = SharedProjects(order: ["C", "A"], empty: [], changed: 5)
        XCTAssertEqual(ProjectSync.merge(order: [], empty: [], ledger: nil, cloud: cloud, now: 10), cloud)
    }

    /// A move made on another device arrives here when this device changed nothing.
    func testChangeFromAnotherDeviceArrives() {
        let ledger = SharedProjects(order: ["A", "B"], empty: [], changed: 5)
        let cloud = SharedProjects(order: ["B", "A"], empty: [], changed: 8)
        XCTAssertEqual(ProjectSync.merge(order: ["A", "B"], empty: [], ledger: ledger, cloud: cloud, now: 10), cloud)
    }

    /// A move made here is sent, over an older copy from another device.
    func testChangeMadeHereIsSent() {
        let ledger = SharedProjects(order: ["A", "B"], empty: [], changed: 5)
        let cloud = SharedProjects(order: ["A", "B", "C"], empty: ["C"], changed: 8)
        let result = ProjectSync.merge(order: ["B", "A"], empty: [], ledger: ledger, cloud: cloud, now: 10)
        XCTAssertEqual(result, SharedProjects(order: ["B", "A"], empty: [], changed: 10))
    }

    /// Nothing changes when the lists are already the same everywhere.
    func testNothingChangesWhenInStep() {
        let shared = SharedProjects(order: ["A", "B"], empty: ["B"], changed: 5)
        XCTAssertEqual(ProjectSync.merge(order: ["A", "B"], empty: ["B"], ledger: shared, cloud: shared, now: 10), shared)
    }
}
