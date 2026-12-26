//
// SkillManager.swift
// Shellac
//
// Created on 2026-12-26.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// Looks after the Shellac skill on each machine: knows which version is there, and installs
/// or updates it. It changes nothing on a machine until the person says yes.
@MainActor
final class SkillManager: ObservableObject {
    /// The skill this app carries. Nil only when the app was built without it.
    let skill = Bundle.main.resourceURL.flatMap { AgentSkill(folder: $0.appendingPathComponent("skills/shellac")) }

    /// How the skill stands on each machine that was asked, by machine id.
    @Published private(set) var states: [String: AgentSkill.State] = [:]
    /// The machines that get the skill right now.
    @Published private(set) var working: Set<String> = []
    /// Why the last install on a machine failed.
    @Published private(set) var failures: [String: String] = [:]
    /// The machines in the question on screen, or empty when there is no question.
    @Published private(set) var asking: [String] = []

    /// The connection to a machine, given by the app.
    var session: (String) -> MachineSession? = { _ in nil }
    /// The skill version the person said no to on a machine, given by the app.
    var declined: (String) -> String? = { _ in nil }
    /// Keeps the skill version the person says no to on a machine.
    var decline: (String, String) -> Void = { _, _ in }

    private var question: Task<Void, Never>?

    /// The home folder the skill goes in on a machine, when a test must not use the real one.
    private var home: String? {
        #if DEBUG
        return ProcessInfo.processInfo.environment["SHELLAC_SKILL_HOME"]
        #else
        return nil
        #endif
    }

    /// Asks a machine which version it has, each time it connects.
    func check(_ machineID: String) async {
        guard let skill, let session = session(machineID), session.phase == .connected,
              let state = try? await skill.check(on: session, home: home) else { return }
        if states[machineID] != state { states[machineID] = state }
        askSoon()
    }

    /// The machines to ask about: the skill is missing or old there, and the person did not
    /// say no to this version.
    private var candidates: [String] {
        guard let skill else { return [] }
        return states.filter { id, state in
            state.needsInstall && !working.contains(id) && failures[id] == nil && declined(id) != skill.version && session(id) != nil
        }.keys.sorted()
    }

    /// Asks after a moment, so that machines that connect together make one question.
    private func askSoon() {
        guard question == nil, asking.isEmpty, !candidates.isEmpty else { return }
        question = Task {
            try? await Task.sleep(for: .seconds(4))
            question = nil
            if asking.isEmpty { asking = candidates }
        }
    }

    /// Takes the person's answer to the question on screen.
    func answer(yes: Bool) {
        let machines = asking
        asking = []
        for id in machines {
            if yes { Task { await install(id) } } else if let skill { decline(id, skill.version) }
        }
        // A machine can have connected while the question was on screen.
        if !yes { askSoon() }
    }

    /// Puts the app's copy of the skill on a machine.
    func install(_ machineID: String) async {
        guard let skill, !working.contains(machineID), let session = session(machineID) else { return }
        working.insert(machineID)
        failures[machineID] = nil
        do {
            states[machineID] = try await skill.install(on: session, home: home)
        } catch {
            failures[machineID] = (error as? RPCError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        working.remove(machineID)
        askSoon()
    }

    /// Forgets a machine that was removed.
    func forget(_ machineID: String) {
        states[machineID] = nil
        failures[machineID] = nil
        asking.removeAll { $0 == machineID }
    }
}

/// Asks the person if the skill may go on the machines that lack it or have an old one.
struct SkillQuestion: ViewModifier {
    @ObservedObject var skills: SkillManager
    /// The name of a machine.
    let name: (String) -> String?
    /// False while something else is over the main screen, which an alert cannot go over.
    var free = true

    func body(content: Content) -> some View {
        let names = skills.asking.compactMap(name).formatted(.list(type: .and))
        let isNew = skills.asking.contains { skills.states[$0] == .missing }
        content.alert(isNew ? "Install the Shellac skill on \(names)?" : "Update the Shellac skill on \(names)?",
                      isPresented: Binding(get: { free && !skills.asking.isEmpty }, set: { _ in })) {
            Button(isNew ? "Install" : "Update") { skills.answer(yes: true) }
            Button("Not Now", role: .cancel) { skills.answer(yes: false) }
        } message: {
            Text("With the skill, Claude Code can show you answer buttons, such as Merge, or Yes and No. Shellac adds the folder ~/.claude/skills/shellac, and the file ~/.claude/rules/shellac.md, a short text that Claude Code reads in every session. You can also do this later in Settings, under Machines.")
        }
    }
}

/// How the skill stands on one machine, with a button to install or update it.
struct SkillStatusRow: View {
    @Environment(\.theme) private var theme
    @ObservedObject var skills: SkillManager
    let machineID: String

    var body: some View {
        // A machine that has no Claude Code has no use for the skill, so nothing shows.
        if let state = skills.states[machineID], let words = words(for: state) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(words).foregroundStyle(.secondary)
                    Spacer()
                    if skills.working.contains(machineID) {
                        ProgressView().controlSize(.small)
                    } else if state.needsInstall {
                        Button(state == .missing ? "Install" : "Update") { Task { await skills.install(machineID) } }
                            .help("Adds ~/.claude/skills/shellac and ~/.claude/rules/shellac.md to the machine.")
                    }
                }
                if let failure = skills.failures[machineID] {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(SwiftUI.Color(theme.status.error))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// A state in one line, or nil for a machine that has no Claude Code.
    private func words(for state: AgentSkill.State) -> String? {
        switch state {
        case .current(let version): return "Shellac skill \(version) is up to date."
        case .outdated(let version): return "Shellac skill \(version). Version \(skills.skill?.version ?? "") is ready."
        case .missing: return "The Shellac skill is not installed."
        case .noAgent: return nil
        }
    }
}
