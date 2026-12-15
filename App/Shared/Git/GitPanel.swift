//
// GitPanel.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// A place inside the git panel that is opened from one of its lists.
enum GitRoute: Hashable {
    /// What changed in a file since the last commit.
    case change(String)
    /// One commit of the history.
    case commit(String)
    /// What a commit changed in one file.
    case commitFile(hash: String, path: String)
}

/// The git state of a space's checkout: its changed files, its history, and the actions
/// on it. The Mac panel and the phone screen both draw from this.
@MainActor
final class GitPanel: ObservableObject {
    /// The two lists of the panel.
    enum Tab: String { case changes, history }

    @Published private(set) var machineID: String?
    @Published private(set) var folder: String?
    /// The checkout as last read. Nil before the first read, and when the folder is in no checkout.
    @Published private(set) var snapshot: GitSnapshot?
    @Published private(set) var loaded = false
    /// The list in front where one screen holds both. The Mac keeps its own choice with its panel.
    @Published var tab: Tab = .changes
    @Published var message = ""
    /// The changed files the person left out of the next commit.
    @Published private(set) var excluded: Set<String> = []
    /// What git said when an action failed.
    @Published var failure: String?
    /// A short word on an action that went well. It goes away by itself.
    @Published private(set) var note: String?
    @Published private(set) var commits: [GitCommit] = []
    @Published private(set) var unpushed: Set<String> = []
    @Published private(set) var moreCommits = false
    @Published private(set) var loadingLog = false
    @Published private(set) var logLoaded = false
    /// What is open on top of the lists, the last one in front.
    @Published var route: [GitRoute] = []
    /// True while what is open covers the panes, on the Mac.
    @Published var large = false
    @Published private(set) var branches: [String] = []
    /// The files of the commits that were opened, by commit id.
    @Published private(set) var commitFiles: [String: [GitChange]] = [:]
    /// The action that runs now, and the checkout it runs in.
    @Published private var busy: (key: String, label: String)?
    /// True while the message box has the keyboard, so other key handlers leave its keys alone.
    var messageHasKeyboard = false

    private weak var session: MachineSession?
    /// The message typed for each checkout, so a visit to another space does not lose it.
    private var drafts: [String: String] = [:]
    private var commitDiffs: [String: GitDiff] = [:]
    /// Every commit that was read, by id. An open commit stays readable when the history
    /// goes back to its first page.
    private var seenCommits: [String: GitCommit] = [:]
    private var noteSerial = 0
    private var logSerial = 0

    private var key: String { "\(machineID ?? "")|\(folder ?? "")" }

    /// The checkout to ask, or nil while the machine is away.
    private var repo: GitRepo? {
        guard let session, let folder, session.phase == .connected else { return nil }
        return GitRepo(session: session, folder: folder)
    }

    /// True when the folder is in a git checkout.
    var isRepo: Bool { snapshot != nil }

    /// The name of the action that runs now in this checkout, such as "Pushing…".
    var working: String? { busy?.key == key ? busy?.label : nil }

    /// Points the panel at a space's folder on a machine.
    func point(session: MachineSession?, machineID: String, folder: String) {
        self.session = session
        let next = "\(machineID)|\(folder)"
        guard next != key else { return }
        drafts[key] = message
        self.machineID = machineID
        self.folder = folder
        snapshot = nil
        loaded = false
        message = drafts[next] ?? ""
        excluded = []
        failure = nil
        note = nil
        commits = []
        unpushed = []
        moreCommits = false
        logLoaded = false
        route = []
        large = false
        branches = []
        commitFiles = [:]
        commitDiffs = [:]
        seenCommits = [:]
    }

    /// Reads the checkout again. Files change while agents work, so this runs again and again.
    func refresh() async {
        guard let repo else { return }
        let asked = key
        guard let answer = await repo.snapshot(), asked == key else { return }
        loaded = true
        let before = snapshot
        if answer != snapshot { snapshot = answer }
        guard let now = answer else { route = []; return }
        let paths = Set(now.changes.map(\.path))
        if !excluded.isSubset(of: paths) { excluded.formIntersection(paths) }
        // A file that is no longer changed has no diff to show.
        if case .change(let path)? = route.last, !paths.contains(path) { back() }
        // A new last commit, or a push, changes what the history shows.
        if logLoaded, before?.head != now.head || before?.ahead != now.ahead || before?.upstream != now.upstream {
            await loadLog(reset: true)
        }
    }

    // MARK: - Changes

    /// The changed files that go into the next commit.
    var included: [GitChange] { snapshot?.changes.filter { !excluded.contains($0.path) } ?? [] }

    /// True when there is a message, a file to commit, and no action in the way.
    var canCommit: Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !included.isEmpty && working == nil
    }

    /// Puts a file into the next commit, or takes it out.
    func toggle(_ path: String) {
        if excluded.remove(path) == nil { excluded.insert(path) }
    }

    /// Puts every file into the next commit, or takes every file out.
    func includeAll(_ on: Bool) {
        excluded = on ? [] : Set(snapshot?.changes.map(\.path) ?? [])
    }

    /// The changed file at a path.
    func change(_ path: String) -> GitChange? { snapshot?.changes.first { $0.path == path } }

    // MARK: - History

    /// Reads the next page of the history, or the first page again.
    func loadLog(reset: Bool = false) async {
        guard let repo, reset || !loadingLog else { return }
        logSerial += 1
        let mine = logSerial
        let asked = key
        loadingLog = true
        let page = await repo.log(skip: reset ? 0 : commits.count)
        guard mine == logSerial, asked == key else { return }
        loadingLog = false
        guard let page else { return }
        logLoaded = true
        let known = Set(commits.map(\.hash))
        commits = reset ? page.commits : commits + page.commits.filter { !known.contains($0.hash) }
        for commit in page.commits { seenCommits[commit.hash] = commit }
        unpushed = page.unpushed
        moreCommits = page.more
    }

    /// The commit with an id, if its page of the history was read.
    func commit(_ hash: String) -> GitCommit? { seenCommits[hash] }

    /// Reads the files a commit changed. A commit never changes, so they are read once.
    func loadFiles(of hash: String) async {
        guard commitFiles[hash] == nil, let repo else { return }
        let asked = key
        guard let files = await repo.files(of: hash), asked == key else { return }
        commitFiles[hash] = files
    }

    /// The lines of the diff a route shows. Nil when it could not be read.
    func diff(for route: GitRoute) async -> GitDiff? {
        guard let repo else { return nil }
        switch route {
        case .change(let path):
            guard let change = change(path) else { return nil }
            return await repo.diff(of: change)
        case .commitFile(let hash, let path):
            let name = "\(hash)|\(path)"
            if let known = commitDiffs[name] { return known }
            let asked = key
            guard let diff = await repo.diff(of: path, in: hash) else { return nil }
            if asked == key { commitDiffs[name] = diff }
            return diff
        case .commit:
            return nil
        }
    }

    // MARK: - Moving around

    /// Opens a diff or a commit on top of the lists.
    func open(_ place: GitRoute) { route.append(place) }

    /// Goes one step back toward the lists.
    func back() {
        if !route.isEmpty { route.removeLast() }
        if route.isEmpty { large = false }
    }

    /// The files beside the open one: the other changed files, or the other files of its commit.
    private var siblings: (places: [GitRoute], at: Int)? {
        guard let top = route.last else { return nil }
        let places: [GitRoute]
        switch top {
        case .change: places = (snapshot?.changes ?? []).map { .change($0.path) }
        case .commitFile(let hash, _): places = (commitFiles[hash] ?? []).map { .commitFile(hash: hash, path: $0.path) }
        case .commit: return nil
        }
        guard let at = places.firstIndex(of: top) else { return nil }
        return (places, at)
    }

    /// True when there is a file before or after the open one.
    func canStep(_ by: Int) -> Bool {
        guard let siblings else { return false }
        return siblings.places.indices.contains(siblings.at + by)
    }

    /// Shows the file before or after the open one, so a person can read all the changes in a row.
    func step(_ by: Int) {
        guard let siblings, siblings.places.indices.contains(siblings.at + by) else { return }
        route[route.count - 1] = siblings.places[siblings.at + by]
    }

    // MARK: - Actions

    /// Shows a short word on what went well, and takes it away after a moment.
    private func show(note text: String) {
        noteSerial += 1
        let mine = noteSerial
        note = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if mine == noteSerial { note = nil }
        }
    }

    /// Runs one action on the checkout. Only one runs at a time, because git locks the
    /// checkout while it works. The lists are read again when it ends. `finished` hears true
    /// only when the action went well and the panel still shows the same checkout.
    private func run(_ label: String, done: @escaping (GitOutcome) -> String?, finished: (@MainActor (Bool) -> Void)? = nil, _ body: @escaping @MainActor (GitRepo) async -> GitOutcome) {
        guard busy == nil, let repo else { return }
        let asked = key
        busy = (asked, label)
        failure = nil
        note = nil
        Task {
            let stoppedBefore = snapshot?.operation != nil
            let outcome = await body(repo)
            busy = nil
            await refresh()
            if asked == key {
                if outcome.succeeded {
                    if let text = done(outcome) { show(note: text) }
                } else if stoppedBefore || snapshot?.operation == nil {
                    // A rebase or merge that this action left stopped has its own banner, which says what to do.
                    failure = outcome.message.replacingOccurrences(of: "\r", with: "\n")
                }
            }
            finished?(outcome.succeeded && asked == key)
            if logLoaded { await loadLog(reset: true) }
            await loadBranches()
        }
    }

    /// Commits the files that are included, with the typed message. With `thenPush` the
    /// commit goes to the server at once.
    func commit(thenPush: Bool = false) {
        guard canCommit else { return }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let paths = excluded.isEmpty ? nil : included.map(\.path)
        let asked = key
        run(thenPush ? "Committing and pushing…" : "Committing…", done: { _ in thenPush ? "Committed and pushed" : "Committed" }) { [weak self] repo in
            let made = await repo.commit(message: text, paths: paths)
            guard made.succeeded else { return made }
            // The message is used up, so the box is emptied even when the push that follows fails.
            if let self, asked == self.key { self.message = "" } else { self?.drafts[asked] = "" }
            return thenPush ? await repo.push() : made
        }
    }

    /// Sends the branch's commits to the server.
    func push() {
        run("Pushing…", done: { _ in "Pushed" }) { await $0.push() }
    }

    /// Brings the server's commits into the branch.
    func pull(rebase: Bool = false) {
        run("Pulling…", done: { $0.message.contains("up to date") ? "Already up to date" : "Pulled" }) { await $0.pull(rebase: rebase) }
    }

    /// Brings the server's commits in with a rebase, then sends this branch's commits up. A
    /// branch the server does not have yet is only pushed, because there is nothing to pull.
    /// The label in the branch bar names each step as it runs. `finished` hears whether it went well.
    func sync(finished: (@MainActor (Bool) -> Void)? = nil) {
        // A successful outcome's message is the note shown when it ends.
        run("Pulling…", done: { $0.message }, finished: finished) { [weak self] repo in
            guard let state = await repo.snapshot() else {
                return GitOutcome(succeeded: false, message: "This machine is not connected.")
            }
            guard let state else { return GitOutcome(succeeded: false, message: "This folder is not in a git checkout.") }
            var pulled = false
            if state.upstream != nil {
                let pull = await repo.pull(rebase: true)
                guard pull.succeeded else { return pull }
                pulled = !Self.saysUpToDate(pull.message)
            }
            self?.relabel("Pushing…")
            let push = await repo.push()
            guard push.succeeded else { return push }
            let pushed = !Self.saysUpToDate(push.message)
            let note = pulled && pushed ? "Pulled and pushed" : pulled ? "Pulled" : pushed ? "Pushed" : "Already up to date"
            return GitOutcome(succeeded: true, message: note)
        }
    }

    /// True when git said there was nothing to move. Pull writes "up to date" and push writes "up-to-date".
    private static func saysUpToDate(_ message: String) -> Bool {
        message.contains("up to date") || message.contains("up-to-date")
    }

    /// Changes the name of the action that runs now, for an action made of more than one step.
    private func relabel(_ label: String) {
        guard let current = busy else { return }
        busy = (current.key, label)
    }

    /// Asks the server what is new.
    func fetch() {
        run("Fetching…", done: { _ in "Fetched" }) { await $0.fetch() }
    }

    /// Moves the branch's commits onto another branch.
    func rebase(onto branch: String) {
        run("Rebasing…", done: { _ in "Rebased onto \(branch)" }) { await $0.rebase(onto: branch) }
    }

    /// Goes on with a rebase that stopped on a conflict.
    func continueRebase() {
        run("Continuing…", done: { _ in "Rebase finished" }) { await $0.continueRebase() }
    }

    /// Gives up the rebase or merge that is stopped.
    func abortOperation() {
        guard let operation = snapshot?.operation else { return }
        run("Aborting…", done: { _ in "Put back as it was" }) { await $0.abort(operation) }
    }

    /// Reads the branches a rebase can go onto.
    func loadBranches() async {
        guard let repo, let current = snapshot?.branch else { return }
        let asked = key
        let found = await repo.branches(current: current)
        if asked == key, found != branches { branches = found }
    }
}
