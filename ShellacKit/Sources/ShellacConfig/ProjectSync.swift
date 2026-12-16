//
// ProjectSync.swift
// Shellac
//
// Created on 2026-12-15.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// The project lists that the person's devices share. Spaces are kept on the machines, so
/// every device already sees them; only the order of the projects and the projects with no
/// spaces yet have nowhere else to live. Which projects are folded stays with each device.
public struct SharedProjects: Codable, Equatable, Sendable {
    public var order: [String]
    public var empty: [String]
    /// When the lists last changed, in seconds since 1970. The newest change wins.
    public var changed: Double

    /// Describes the lists.
    public init(order: [String] = [], empty: [String] = [], changed: Double = 0) {
        self.order = order
        self.empty = empty
        self.changed = changed
    }

    /// True when both hold the same lists, whenever they changed.
    public func sameLists(as other: SharedProjects) -> Bool {
        order == other.order && empty == other.empty
    }
}

/// Brings one device's project lists and the shared lists in line.
public enum ProjectSync {
    /// Merges a device's lists with the shared ones, and returns what the device and the
    /// shared copy should both hold.
    ///
    /// - `order`, `empty`: the lists the device has now.
    /// - `ledger`: the shared lists as this device last left them, or nil when it has never
    ///   shared. A difference between them and the device's lists is a change made here.
    /// - `cloud`: the shared lists as the other devices left them, or nil when none has.
    public static func merge(order: [String], empty: [String], ledger: SharedProjects?, cloud: SharedProjects?, now: Double) -> SharedProjects {
        let local = SharedProjects(order: order, empty: empty, changed: now)
        let mine = ledger.map { local.sameLists(as: $0) ? $0 : local } ?? local
        guard let cloud else { return mine }
        guard ledger != nil else {
            // A device that shares for the first time must not replace the order the person
            // set on another device, so the shared lists go first and its own extras after.
            var joined = cloud
            joined.order += order.filter { !cloud.order.contains($0) }
            joined.empty += empty.filter { !cloud.empty.contains($0) }
            if !joined.sameLists(as: cloud) { joined.changed = now }
            return joined
        }
        return cloud.changed > mine.changed ? cloud : mine
    }
}
