//
// AgentsScreen.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// Every agent on every machine, with the ones that wait for the person first. A tap goes to
/// the agent's pane.
struct AgentsScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let agents = model.agents
        let waiting = agents.filter(\.needsYou)
        let others = agents.filter { !$0.needsYou }
        NavigationStack {
            List {
                if agents.isEmpty {
                    Text("No agents are running.")
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        .listRowBackground(SwiftUI.Color.clear)
                }
                if !waiting.isEmpty {
                    Section("Needs You") { ForEach(waiting) { row($0) } }
                }
                if !others.isEmpty {
                    Section(waiting.isEmpty ? "Agents" : "Others") { ForEach(others) { row($0) } }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(SwiftUI.Color(theme.interface.sidebar))
            .navigationTitle("Agents")
            .connectionBar()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    /// One agent: its state, what it works on, and where it is.
    private func row(_ agent: AgentEntry) -> some View {
        Button { model.reveal(machineID: agent.machineID, address: agent.terminal.address) } label: {
            HStack(spacing: 12) {
                StatusDot(state: agent.state, unseen: agent.unseen, size: 9).frame(width: 16)
                VStack(alignment: .leading, spacing: 3) {
                    Text(agent.terminal.displayName)
                        .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        .lineLimit(1)
                    Text("\(agent.location) · \(agent.machineName)")
                        .font(.system(size: theme.metrics.uiFontSize - 3))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(agent.state == .done && agent.unseen ? "Finished" : agent.state.title)
                    .font(.system(size: theme.metrics.uiFontSize - 3, weight: .medium))
                    .foregroundStyle(theme.color(for: agent.state))
            }
            .padding(.vertical, 3)
        }
        .listRowBackground(agent.needsYou ? theme.color(for: agent.state).opacity(0.12) : SwiftUI.Color(theme.interface.elevated))
        // An agent in no space has no pane to go to.
        .disabled(agent.location == "Unsorted")
    }
}
