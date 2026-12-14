//
// LayoutModel.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// The label keys that tie a Core terminal to a place in the layout. The pane label is the
/// binding; the space and tab labels let other tools filter terminals without reading the layout.
public enum LayoutLabels {
    public static let space = "shellac.space"
    public static let tab = "shellac.tab"
    public static let pane = "shellac.pane"
}

/// The name of the Core document that holds a machine's layout.
public let layoutDocumentName = "shellac"

/// Makes short unique ids for spaces, tabs, panes and splits.
public enum LayoutID {
    /// A new 10-character id. Short ids keep labels and the document small.
    public static func make() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)).lowercased()
    }
}

/// Which way a split divides its area.
public enum SplitAxis: String, Codable, Sendable {
    /// Children sit side by side.
    case horizontal
    /// Children are stacked top to bottom.
    case vertical
}

/// One leaf of a tab: a place a terminal or a web page is shown. The terminal is found by its
/// pane label, so a pane with no matching terminal is simply empty.
public struct Pane: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// True when the pane shows the chat view and not the terminal. It is part of the layout,
    /// so the pane opens the same way on every device.
    public var chat: Bool?
    /// The web page the pane shows. A pane with a page is a browser and has no terminal.
    public var web: BrowserPage?

    /// Creates a pane with a fresh id: a terminal pane, or a browser when it has a page.
    public init(id: String = LayoutID.make(), web: BrowserPage? = nil) {
        self.id = id
        self.web = web
    }
}

/// A divider between two or more children. `fractions` are the children's shares and sum to 1.
public struct Split: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var axis: SplitAxis
    public var children: [PaneNode]
    public var fractions: [Double]

    /// Creates a split with equal shares.
    public init(id: String = LayoutID.make(), axis: SplitAxis, children: [PaneNode]) {
        self.id = id
        self.axis = axis
        self.children = children
        self.fractions = Array(repeating: 1.0 / Double(max(children.count, 1)), count: children.count)
    }

    /// Resets shares to equal when they no longer match the children, which happens after an
    /// edit from an older client or a hand-edited document.
    mutating func normalize() {
        if fractions.count != children.count || fractions.contains(where: { $0 <= 0 }) {
            fractions = Array(repeating: 1.0 / Double(max(children.count, 1)), count: children.count)
            return
        }
        let total = fractions.reduce(0, +)
        if abs(total - 1) > 0.001 { fractions = fractions.map { $0 / total } }
    }
}

/// The tree of panes inside one tab.
public indirect enum PaneNode: Codable, Equatable, Sendable {
    case pane(Pane)
    case split(Split)

    private enum CodingKeys: String, CodingKey { case pane, split }

    /// Decodes either `{"pane": ...}` or `{"split": ...}`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let p = try c.decodeIfPresent(Pane.self, forKey: .pane) {
            self = .pane(p)
        } else {
            var s = try c.decode(Split.self, forKey: .split)
            s.normalize()
            self = .split(s)
        }
    }

    /// Encodes as `{"pane": ...}` or `{"split": ...}`.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .pane(let p): try c.encode(p, forKey: .pane)
        case .split(let s): try c.encode(s, forKey: .split)
        }
    }

    /// Every pane id in the tree, in reading order.
    public var paneIDs: [String] {
        switch self {
        case .pane(let p): return [p.id]
        case .split(let s): return s.children.flatMap(\.paneIDs)
        }
    }

    /// Every pane in the tree, in reading order.
    public var panes: [Pane] {
        switch self {
        case .pane(let p): return [p]
        case .split(let s): return s.children.flatMap(\.panes)
        }
    }

    /// The panes that show a terminal, which are the ones whose closing ends something.
    public var terminalPaneIDs: [String] { panes.filter { $0.web == nil }.map(\.id) }

    /// Finds a pane in the tree.
    public func pane(_ id: String) -> Pane? {
        switch self {
        case .pane(let p): return p.id == id ? p : nil
        case .split(let s): return s.children.lazy.compactMap { $0.pane(id) }.first
        }
    }

    /// Returns the tree with one pane set to show the chat view, or the terminal.
    public func settingChat(pane id: String, to on: Bool) -> PaneNode {
        switch self {
        case .pane(var p):
            guard p.id == id else { return self }
            p.chat = on ? true : nil
            return .pane(p)
        case .split(var s):
            s.children = s.children.map { $0.settingChat(pane: id, to: on) }
            return .split(s)
        }
    }

    /// Returns the tree with one pane changed.
    public func updatingPane(_ id: String, _ change: (inout Pane) -> Void) -> PaneNode {
        switch self {
        case .pane(var p):
            guard p.id == id else { return self }
            change(&p)
            return .pane(p)
        case .split(var s):
            s.children = s.children.map { $0.updatingPane(id, change) }
            return .split(s)
        }
    }

    /// True when the tree contains the pane.
    public func contains(pane id: String) -> Bool { paneIDs.contains(id) }

    /// Returns the tree with `target` divided in two, the new pane placed after it (or before).
    /// When the target already sits in a split of the same axis the new pane joins that split,
    /// so repeated splits make even columns instead of an ever-deeper tree.
    public func splitting(pane target: String, axis: SplitAxis, newPane: Pane, before: Bool = false) -> PaneNode {
        switch self {
        case .pane(let p):
            guard p.id == target else { return self }
            let pair: [PaneNode] = before ? [.pane(newPane), self] : [self, .pane(newPane)]
            return .split(Split(axis: axis, children: pair))
        case .split(var s):
            if s.axis == axis, let i = s.children.firstIndex(where: { if case .pane(let p) = $0 { return p.id == target } else { return false } }) {
                // The target gives half of its own share to the new pane.
                let share = s.fractions[i] / 2
                s.fractions[i] = share
                s.children.insert(.pane(newPane), at: before ? i : i + 1)
                s.fractions.insert(share, at: before ? i : i + 1)
                return .split(s)
            }
            s.children = s.children.map { $0.splitting(pane: target, axis: axis, newPane: newPane, before: before) }
            return .split(s)
        }
    }

    /// Returns the tree without `target`, or nil when the tree was only that pane. A split
    /// left with one child is replaced by that child.
    public func removing(pane target: String) -> PaneNode? {
        switch self {
        case .pane(let p):
            return p.id == target ? nil : self
        case .split(var s):
            var children: [PaneNode] = []
            var fractions: [Double] = []
            for (i, child) in s.children.enumerated() {
                if let kept = child.removing(pane: target) {
                    children.append(kept)
                    fractions.append(i < s.fractions.count ? s.fractions[i] : 1)
                }
            }
            if children.isEmpty { return nil }
            if children.count == 1 { return children[0] }
            let total = fractions.reduce(0, +)
            s.children = children
            s.fractions = fractions.map { $0 / total }
            return .split(s)
        }
    }

    /// Returns the tree with one split's shares replaced, after a divider drag.
    public func settingFractions(split id: String, to fractions: [Double]) -> PaneNode {
        guard case .split(var s) = self else { return self }
        if s.id == id, fractions.count == s.children.count {
            s.fractions = fractions
            s.normalize()
            return .split(s)
        }
        s.children = s.children.map { $0.settingFractions(split: id, to: fractions) }
        return .split(s)
    }
}

/// One tab of a space: a name and a tree of panes.
public struct Tab: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var root: PaneNode
    /// True once a person named the tab. Until then a browser tab takes its page's title.
    public var renamed: Bool?

    /// Creates a tab holding a single pane.
    public init(id: String = LayoutID.make(), name: String, root: PaneNode = .pane(Pane())) {
        self.id = id
        self.name = name
        self.root = root
    }

    /// Creates a tab that holds one browser pane.
    public static func browser(url: String = "") -> Tab {
        Tab(name: WebAddress.host(of: url) ?? "Browser", root: .pane(Pane(web: BrowserPage(url: url))))
    }
}

/// What makes a space a git worktree.
public struct WorktreeInfo: Codable, Equatable, Sendable {
    /// The main checkout the worktree belongs to.
    public var repoRoot: String
    public var branch: String
    /// Where the worktree's files are, on the machine.
    public var path: String

    /// Describes a worktree.
    public init(repoRoot: String, branch: String, path: String) {
        self.repoRoot = repoRoot
        self.branch = branch
        self.path = path
    }
}

/// A space: one piece of work on one machine, usually one repository folder.
public struct Space: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// The project the space is shown under. Spaces on different machines with the same
    /// project name are shown together.
    public var project: String
    /// The folder new terminals in this space start in.
    public var cwd: String
    /// The space this one is a worktree of, when it is one.
    public var parentID: String?
    public var worktree: WorktreeInfo?
    public var tabs: [Tab]
    public var createdMs: Double
    /// Where the person put the space among its neighbors. Nil until it is moved.
    public var order: Double?

    /// What spaces are sorted by: the person's own order, or else the time it was made.
    /// Both are one kind of number, so spaces from different machines sort together.
    public var sortKey: Double { order ?? createdMs }

    /// Creates a space with one tab holding one pane.
    public init(id: String = LayoutID.make(), name: String, project: String, cwd: String, parentID: String? = nil, worktree: WorktreeInfo? = nil) {
        self.id = id
        self.name = name
        self.project = project
        self.cwd = cwd
        self.parentID = parentID
        self.worktree = worktree
        self.tabs = [Tab(name: "Tab 1")]
        self.createdMs = Date().timeIntervalSince1970 * 1000
    }

    /// Every pane id in every tab.
    public var paneIDs: [String] { tabs.flatMap { $0.root.paneIDs } }
}

/// Everything saved in one machine's layout document.
public struct LayoutDocument: Codable, Equatable, Sendable {
    /// The format version, so a later format can be told apart.
    public var v: Int
    public var spaces: [Space]

    /// Creates an empty layout.
    public init(spaces: [Space] = []) {
        self.v = 1
        self.spaces = spaces
    }

    /// Finds a space by id.
    public func space(_ id: String) -> Space? { spaces.first { $0.id == id } }

    /// Changes one space in place; does nothing when the space is gone, which can happen
    /// when another client deleted it a moment ago.
    public mutating func updateSpace(_ id: String, _ change: (inout Space) -> Void) {
        guard let i = spaces.firstIndex(where: { $0.id == id }) else { return }
        change(&spaces[i])
    }

    /// Changes one tab in place.
    public mutating func updateTab(space spaceID: String, tab tabID: String, _ change: (inout Tab) -> Void) {
        updateSpace(spaceID) { space in
            guard let i = space.tabs.firstIndex(where: { $0.id == tabID }) else { return }
            change(&space.tabs[i])
        }
    }

    /// The space and tab that hold a pane.
    public func location(ofPane paneID: String) -> (space: Space, tab: Tab)? {
        for space in spaces {
            for tab in space.tabs where tab.root.contains(pane: paneID) { return (space, tab) }
        }
        return nil
    }

    /// True when a pane is set to show the chat view.
    public func isChat(pane paneID: String) -> Bool {
        location(ofPane: paneID)?.tab.root.pane(paneID)?.chat == true
    }

    /// Sets a pane to show the chat view, or the terminal.
    public mutating func setChat(pane paneID: String, to on: Bool) {
        guard let found = location(ofPane: paneID) else { return }
        updateTab(space: found.space.id, tab: found.tab.id) { $0.root = $0.root.settingChat(pane: paneID, to: on) }
    }

    /// Every pane id anywhere in the layout.
    public var allPaneIDs: Set<String> { Set(spaces.flatMap(\.paneIDs)) }

    /// The web page a pane shows, or nil when the pane is a terminal.
    public func web(pane paneID: String) -> BrowserPage? {
        location(ofPane: paneID)?.tab.root.pane(paneID)?.web
    }

    /// Changes the web page of a browser pane. A terminal pane is left alone.
    public mutating func updateWeb(pane paneID: String, _ change: (inout BrowserPage) -> Void) {
        guard let found = location(ofPane: paneID) else { return }
        updateTab(space: found.space.id, tab: found.tab.id) { tab in
            tab.root = tab.root.updatingPane(paneID) { pane in
                guard var page = pane.web else { return }
                change(&page)
                pane.web = page
            }
        }
    }

    /// Names a tab after the page in its first pane, unless a person has named the tab.
    /// Long titles are cut, because a tab has little room.
    public mutating func nameTab(fromPage paneID: String, title: String) {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let found = location(ofPane: paneID),
              found.tab.renamed != true, found.tab.root.paneIDs.first == paneID else { return }
        let name = text.count > 40 ? String(text.prefix(39)) + "…" : text
        guard found.tab.name != name else { return }
        updateTab(space: found.space.id, tab: found.tab.id) { $0.name = name }
    }
}
