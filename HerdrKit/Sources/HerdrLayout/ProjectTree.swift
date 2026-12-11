//
// ProjectTree.swift
// Herdr Plus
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
                    .sorted { $0.createdMs < $1.createdMs }
                    .map { SpaceEntry(ref: SpaceRef(machineID: machine.id, spaceID: $0.id), space: $0, machineName: machine.name, worktrees: []) }
                let entry = SpaceEntry(ref: SpaceRef(machineID: machine.id, spaceID: root.id), space: root, machineName: machine.name, worktrees: children)
                let key = root.project.isEmpty ? unnamedProject : root.project
                byProject[key, default: []].append(entry)
            }
        }
        for name in extraProjects where byProject[name] == nil { byProject[name] = [] }

        let known = order.filter { byProject[$0] != nil }
        let rest = byProject.keys.filter { !known.contains($0) }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return (known + rest).map { name in
            ProjectEntry(name: name, spaces: byProject[name]!.sorted { $0.space.createdMs < $1.space.createdMs })
        }
    }
}
