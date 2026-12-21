//
// MainBranchUpdate.swift
// Shellac
//
// Created on 2026-12-21.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacKit

/// Where one checkout is in a run that brings every main branch level with the server.
enum MainUpdateProgress: Equatable {
    case waiting
    case working
    case finished(MainUpdateResult)

    /// True until the checkout has its result.
    var isBusy: Bool {
        if case .finished = self { return false }
        return true
    }
}

/// The line at the top of the sidebar that says how the last run went.
struct MainUpdateNote: Equatable {
    var text: String
    /// True when a space had a conflict or could not update, so the person should look.
    var problem: Bool

    /// Sums up the result of each space and names the machines that were not connected.
    init(results: [MainUpdateResult], offline: [String]) {
        let moved = results.filter { if case .updated(let pulled, let pushed) = $0 { return pulled + pushed > 0 }; return false }.count
        let conflicts = results.filter { $0 == .conflict }.count
        let failed = results.filter { if case .failed = $0 { return true }; return false }.count
        let skipped = results.filter { if case .skipped = $0 { return true }; return false }.count
        var parts: [String] = []
        if results.isEmpty {
            parts.append("No space is on main or master.")
        } else if moved == 0, conflicts == 0, failed == 0, skipped == 0 {
            parts.append(results.count == 1 ? "The main branch is up to date." : "All \(results.count) main branches are up to date.")
        } else if moved > 0 {
            parts.append("Updated \(Self.spaces(moved)).")
        }
        if conflicts > 0 { parts.append("\(Self.spaces(conflicts)) had a conflict and \(conflicts == 1 ? "was" : "were") left as \(conflicts == 1 ? "it was" : "they were").") }
        if failed > 0 { parts.append("\(Self.spaces(failed)) could not update.") }
        if skipped > 0 { parts.append("\(Self.spaces(skipped)) skipped.") }
        if !offline.isEmpty { parts.append("\(offline.joined(separator: ", ")) \(offline.count == 1 ? "is" : "are") not connected.") }
        text = parts.joined(separator: " ")
        problem = conflicts + failed > 0
    }

    /// "1 space" or "3 spaces".
    private static func spaces(_ count: Int) -> String { count == 1 ? "1 space" : "\(count) spaces" }
}

extension AppModel {
    /// The key of a space's checkout in `git` and `mainUpdates`: its machine and folder.
    private func checkoutKey(machineID: String, folder: String) -> String { "\(machineID)|\(folder)" }

    /// Where a space's checkout is in the current or last run, or nil when it is not part of one.
    func mainUpdate(_ ref: SpaceRef) -> MainUpdateProgress? {
        guard let space = space(ref) else { return nil }
        return mainUpdates[checkoutKey(machineID: ref.machineID, folder: space.cwd)]
    }

    /// Brings every space that is on main or master level with the server, on every
    /// connected machine. Other branches are left alone, and a checkout whose commits clash
    /// with the server's is put back as it was.
    ///
    /// Machines run side by side. The checkouts of one machine go one at a time, so two
    /// spaces in the same checkout never run git there together.
    func updateAllMainBranches() {
        guard !updatingMain else { return }
        updatingMain = true
        mainUpdates = [:]
        mainUpdateNote = nil
        Task {
            // The branch each space is on is read fresh, so a branch changed a moment ago counts.
            await refreshGit()
            var offline: [String] = []
            var plan: [(machineID: String, session: MachineSession, folders: [String])] = []
            for machine in machines {
                let folders = Set((stores[machine.id]?.document.spaces ?? []).map(\.cwd).filter { !$0.isEmpty })
                guard !folders.isEmpty else { continue }
                guard let session = sessions[machine.id], session.phase == .connected else {
                    offline.append(machine.name)
                    continue
                }
                let mains = folders.filter { folder in
                    git[checkoutKey(machineID: machine.id, folder: folder)].map { MainUpdate.branches.contains($0.branch) } ?? false
                }.sorted()
                if !mains.isEmpty { plan.append((machine.id, session, mains)) }
            }
            for item in plan {
                for folder in item.folders { mainUpdates[checkoutKey(machineID: item.machineID, folder: folder)] = .waiting }
            }
            let runs = plan.map { item in
                Task { @MainActor in
                    for folder in item.folders {
                        let key = self.checkoutKey(machineID: item.machineID, folder: folder)
                        self.mainUpdates[key] = .working
                        self.mainUpdates[key] = .finished(await GitRepo(session: item.session, folder: folder).updateMain())
                    }
                }
            }
            for run in runs { await run.value }
            await refreshGit()
            finishMainUpdate(offline: offline)
        }
    }

    /// Shows how the run went. A run with no problem clears itself after a short while; a
    /// run with a problem stays until the person closes it.
    private func finishMainUpdate(offline: [String]) {
        // Each space counts once, even when two spaces share a checkout, to match the sidebar.
        let results: [MainUpdateResult] = machines.flatMap { machine in
            (stores[machine.id]?.document.spaces ?? []).compactMap { space in
                if case .finished(let result)? = mainUpdates[checkoutKey(machineID: machine.id, folder: space.cwd)] { return result }
                return nil
            }
        }
        let note = MainUpdateNote(results: results, offline: offline)
        mainUpdateNote = note
        updatingMain = false
        guard !note.problem else { return }
        Task {
            try? await Task.sleep(for: .seconds(6))
            if mainUpdateNote == note, !updatingMain { closeMainUpdateNote() }
        }
    }

    /// Hides the note and the marks the last run left on the sidebar rows.
    func closeMainUpdateNote() {
        guard !updatingMain else { return }
        mainUpdateNote = nil
        mainUpdates = [:]
    }
}
