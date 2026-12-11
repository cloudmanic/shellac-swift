//
// FilePanel.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import HerdrKit
import SwiftUI

/// What the file panel shows: the tree of the focused terminal's folder, the search
/// results, and the file that is open.
@MainActor
final class FilePanel: ObservableObject {
    /// One line of the tree.
    struct Row: Identifiable, Equatable {
        var id: String { path }
        var path: String
        var name: String
        var isDirectory: Bool
        var depth: Int
        var isExpanded: Bool
    }

    /// What the viewer has for the open file.
    enum Content {
        case loading
        case text(NSAttributedString, shownLines: Int, totalLines: Int)
        case picture(NSImage)
        case failed(String)
    }

    /// The file in the viewer.
    struct OpenFile {
        var path: String
        var content: Content
        /// Counts up each time another file is put in the viewer, so the view knows when
        /// to go back to the top.
        var serial: Int

        var name: String { (path as NSString).lastPathComponent }
    }

    @Published private(set) var machineID: String?
    @Published private(set) var root: String?
    @Published private(set) var rows: [Row] = []
    @Published private(set) var loaded = false
    @Published private(set) var rootMissing = false
    @Published var query = "" { didSet { if query != oldValue { queryChanged() } } }
    @Published private(set) var results: [String] = []
    @Published var selectedResult = 0
    @Published private(set) var indexing = false
    @Published private(set) var open: OpenFile?
    /// True while the open file covers the panes.
    @Published var fullScreen = false
    /// Counts up when the search box must take the keyboard.
    @Published private(set) var focusRequests = 0
    /// True while the search box has the keyboard, so other key handlers leave its keys alone.
    var searchHasKeyboard = false

    private weak var session: MachineSession?
    private var listings: [String: [FileEntry]] = [:]
    private var expanded: Set<String> = []
    private var index: [String] = []
    private var indexedAt: Date?
    private var indexKey = ""
    private var serial = 0
    private var style = CodeStyle(theme: .dark, fontName: "SF Mono", fontSize: 13)
    /// The open folders and the open file of each folder the panel has shown, so a return
    /// to a terminal finds the panel as it was left.
    private var remembered: [String: (expanded: Set<String>, open: String?)] = [:]

    private var key: String { "\(machineID ?? "")|\(root ?? "")" }

    /// Points the panel at a folder on a machine. While a file covers the panes the panel
    /// stays where it is, because the person cannot see what changed under it.
    func point(session: MachineSession?, machineID: String, root: String) {
        guard !fullScreen || open == nil else { return }
        let next = "\(machineID)|\(root)"
        self.session = session
        guard next != key else { return }
        remembered[key] = (expanded, open?.path)
        self.machineID = machineID
        self.root = root
        let saved = remembered[next]
        expanded = saved?.expanded ?? []
        listings = [:]
        rows = []
        loaded = false
        rootMissing = false
        query = ""
        open = nil
        if let path = saved?.open { openFile(path) }
    }

    /// The look of code, from the theme and the person's terminal font. An open file is
    /// read again when the look changes.
    func setStyle(_ next: CodeStyle) {
        guard next != style else { return }
        style = next
        if let path = open?.path { openFile(path) }
    }

    /// A path from the panel's folder, for showing. A path outside the folder stays whole.
    func relative(_ path: String) -> String {
        guard let root, path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { return path }
        return String(path.dropFirst(root.hasSuffix("/") ? root.count : root.count + 1))
    }

    /// Joins a folder and a name into one path.
    private func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    /// Reads the panel's folder and every open folder again. One round trip covers them all.
    func reload() async {
        guard let session, let root, session.phase == .connected else { return }
        let asked = key
        let folders = [root] + expanded.sorted()
        guard let found = try? await FileBrowser.list(folders: folders, session: session), asked == key else { return }
        var next: [String: [FileEntry]] = [:]
        for (folder, entries) in found {
            if let entries { next[folder] = entries } else { expanded.remove(folder) }
        }
        rootMissing = next[root] == nil
        loaded = true
        if next != listings {
            listings = next
            rebuild()
        }
    }

    /// Opens or closes a folder in the tree.
    func toggle(_ folder: String) {
        if expanded.remove(folder) == nil {
            expanded.insert(folder)
            if listings[folder] == nil { Task { await reload() } }
        }
        rebuild()
    }

    /// Flattens the open folders into the lines the tree draws.
    private func rebuild() {
        var next: [Row] = []
        /// Adds one folder's entries, and under each open folder its own.
        func walk(_ folder: String, depth: Int) {
            for entry in listings[folder] ?? [] {
                let path = join(folder, entry.name)
                let isOpen = entry.isDirectory && expanded.contains(path)
                next.append(Row(path: path, name: entry.name, isDirectory: entry.isDirectory, depth: depth, isExpanded: isOpen))
                if isOpen { walk(path, depth: depth + 1) }
            }
        }
        if let root { walk(root, depth: 0) }
        if next != rows { rows = next }
    }

    // MARK: - Search

    /// Gives the search box the keyboard.
    func focusSearch() { focusRequests += 1 }

    /// Finds the files that fit the new text. The list of files is read from the machine
    /// when a search starts, and again when it is more than half a minute old.
    private func queryChanged() {
        selectedResult = 0
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { results = []; return }
        results = FileBrowser.search(query, in: index)
        let stale = indexKey != key || indexedAt.map { Date().timeIntervalSince($0) > 30 } ?? true
        guard stale, !indexing, let session, let root else { return }
        indexing = true
        let asked = key
        Task {
            let found = try? await FileBrowser.index(folder: root, session: session)
            indexing = false
            guard asked == key, let found else { return }
            index = found
            indexKey = asked
            indexedAt = Date()
            results = FileBrowser.search(query, in: index)
        }
    }

    /// Moves the marked search result up or down.
    func moveResult(_ by: Int) {
        guard !results.isEmpty else { return }
        selectedResult = min(max(selectedResult + by, 0), results.count - 1)
    }

    /// Opens the marked search result.
    func openMarkedResult() {
        guard results.indices.contains(selectedResult), let root else { return }
        openFile(join(root, results[selectedResult]))
    }

    /// Opens a search result by its path from the panel's folder.
    func openResult(_ relativePath: String) {
        guard let root else { return }
        openFile(join(root, relativePath))
    }

    // MARK: - The open file

    /// Puts a file in the viewer. The text shows at once and its colors follow, because
    /// coloring a long file takes a moment.
    func openFile(_ path: String) {
        guard let session else { return }
        serial += 1
        let mine = serial
        open = OpenFile(path: path, content: .loading, serial: mine)
        let name = (path as NSString).lastPathComponent
        let style = style
        Task {
            /// Shows a result unless another file was opened in the meantime.
            @MainActor func show(_ content: Content) { if open?.serial == mine { open?.content = content } }
            do {
                if FileBrowser.isPicture(name) {
                    let data = try await FileBrowser.readBytes(path: path, session: session)
                    guard let image = NSImage(data: data) else { throw FileError("This picture could not be shown.") }
                    show(.picture(image))
                    return
                }
                let file = try await FileBrowser.read(path: path, session: session)
                let shown = file.text.isEmpty ? 0 : file.text.split(separator: "\n", omittingEmptySubsequences: false).count - (file.text.hasSuffix("\n") ? 1 : 0)
                show(.text(CodeHighlighter.plain(file.text, style: style), shownLines: shown, totalLines: max(file.totalLines, shown)))
                guard let language = FileBrowser.language(forFile: name),
                      let colored = await CodeHighlighter.shared.highlight(file.text, language: language, style: style) else { return }
                show(.text(colored, shownLines: shown, totalLines: max(file.totalLines, shown)))
            } catch {
                show(.failed((error as? LocalizedError)?.errorDescription ?? "This file could not be read."))
            }
        }
    }

    /// Closes the viewer and goes back to the tree.
    func closeFile() {
        open = nil
        fullScreen = false
    }
}
