//
// ProjectTree.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// Points at one space on one machine. Space ids are only unique per machine, so both parts
/// are needed everywhere a space is named.
public struct SpaceRef: Hashable, Codable, Sendable {
    public var machineID: String
    public var spaceID: String

    /// Names a space on a machine.
    public init(machineID: String, spaceID: String) {
        self.machineID = machineID
        self.spaceID = spaceID
    }
}

/// A space as the sidebar shows it, with its worktrees nested under it.
public struct SpaceEntry: Identifiable, Equatable, Sendable {
    public var ref: SpaceRef
    public var space: Space
    public var machineName: String
    public var worktrees: [SpaceEntry]

    public var id: SpaceRef { ref }
}

/// A project as the sidebar shows it: a name and the spaces under it, from every machine.
public struct ProjectEntry: Identifiable, Equatable, Sendable {
    public var name: String
    public var spaces: [SpaceEntry]

    public var id: String { name }
}

/// Builds the sidebar's tree from every machine's layout.
public enum ProjectTree {
    /// The name shown for spaces whose project name is empty.
    public static let unnamedProject = "No Project"

    /// Groups spaces by project name across machines. `order` is the person's own project
    /// order; projects not in it follow alphabetically. `extraProjects` are projects that
    /// exist only on this device because they have no spaces yet.
    public static func build(
        machines: [(id: String, name: String, spaces: [Space])],
        order: [String],
        extraProjects: [String] = []
    ) -> [ProjectEntry] {
        var byProject: [String: [SpaceEntry]] = [:]
        for machine in machines {
            let ids = Set(machine.spaces.map(\.id))
            // A worktree whose parent space was deleted is shown as a normal space.
            let roots = machine.spaces.filter { $0.parentID == nil || !ids.contains($0.parentID!) }
            for root in roots {
                let children = machine.spaces
                    .filter { $0.parentID == root.id }
                    .sorted { $0.sortKey < $1.sortKey }
                    .map { SpaceEntry(ref: SpaceRef(machineID: machine.id, spaceID: $0.id), space: $0, machineName: machine.name, worktrees: []) }
                let entry = SpaceEntry(ref: SpaceRef(machineID: machine.id, spaceID: root.id), space: root, machineName: machine.name, worktrees: children)
                let key = root.project.isEmpty ? unnamedProject : root.project
                byProject[key, default: []].append(entry)
            }
        }
        for name in extraProjects where byProject[name] == nil { byProject[name] = [] }

        // A name that is in the saved order two times must still show one time.
        var seen = Set<String>()
        let known = order.filter { byProject[$0] != nil && seen.insert($0).inserted }
        let rest = byProject.keys.filter { !known.contains($0) }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return (known + rest).map { name in
            ProjectEntry(name: name, spaces: byProject[name]!.sorted { $0.space.sortKey < $1.space.sortKey })
        }
    }

    /// The part of the tree whose names hold `query`, ignoring case. A project whose name
    /// matches keeps all its spaces. A space whose name matches keeps all its worktrees; a
    /// space that does not match stays only to hold the worktrees that do.
    public static func filter(_ projects: [ProjectEntry], query: String) -> [ProjectEntry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return projects }
        func matches(_ name: String) -> Bool { name.localizedCaseInsensitiveContains(query) }
        return projects.compactMap { project in
            if matches(project.name) { return project }
            let spaces = project.spaces.compactMap { entry -> SpaceEntry? in
                if matches(entry.space.name) { return entry }
                var kept = entry
                kept.worktrees = entry.worktrees.filter { matches($0.space.name) }
                return kept.worktrees.isEmpty ? nil : kept
            }
            return spaces.isEmpty ? nil : ProjectEntry(name: project.name, spaces: spaces)
        }
    }
}

/// The numbers behind the person's own order in the sidebar.
public enum SidebarOrder {
    /// The room left between two neighbors, so later moves fit between them.
    static let step = 1000.0

    /// The sort keys to change so that `id` sits beside `target` among its neighbors.
    /// `siblings` are the other items in their current order, without `id`. A nil target
    /// puts it first. Most moves change one key; when two neighbors have no room between
    /// them, every neighbor gets a new key.
    public static func keys(placing id: String, among siblings: [(id: String, key: Double)], beside target: String?, after: Bool) -> [String: Double] {
        var index = 0
        if let target, let found = siblings.firstIndex(where: { $0.id == target }) { index = found + (after ? 1 : 0) }
        let before = index > 0 ? siblings[index - 1].key : nil
        let next = index < siblings.count ? siblings[index].key : nil
        switch (before, next) {
        case (nil, nil): return [:]
        case (let before?, nil): return [id: before + step]
        case (nil, let next?): return [id: next - step]
        case (let before?, let next?):
            let middle = (before + next) / 2
            if before < middle, middle < next { return [id: middle] }
            var ids = siblings.map(\.id)
            ids.insert(id, at: index)
            let first = siblings[0].key
            return Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, first + Double($0) * step) })
        }
    }

    /// The project order with one project moved beside another.
    public static func projects(_ order: [String], moving name: String, beside target: String, after: Bool) -> [String] {
        guard name != target, order.contains(name), order.contains(target) else { return order }
        var next = order.filter { $0 != name }
        let index = (next.firstIndex(of: target) ?? next.count - 1) + (after ? 1 : 0)
        next.insert(name, at: index)
        return next
    }
}
