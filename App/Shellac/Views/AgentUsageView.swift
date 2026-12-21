//
// AgentUsageView.swift
// Shellac
//
// Created on 2026-12-20.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The Agent Usage page. It fills the right side of the window in place of a space, the way
/// Settings does: one card for each Claude account on the person's machines, with how much
/// of each plan limit is used next to how much of its time has gone by.
struct AgentUsageView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var usage: AgentUsageStore
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
            ScrollView {
                // The pace marks and reset times move with the clock.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    AgentUsageContent(usage: usage, now: context.date)
                        .frame(maxWidth: 920)
                        .padding(24)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
        .task {
            usage.showSaved()
            while !Task.isCancelled {
                await usage.refresh()
                try? await Task.sleep(for: AgentUsageStore.shownInterval)
            }
        }
    }

    /// The title, when the numbers were read, and the buttons.
    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent Usage")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                Group {
                    if usage.checking {
                        Text("Checking your machines…")
                    } else if let last = usage.lastCheck {
                        Text("Updated ") + Text(last, style: .relative) + Text(" ago")
                    } else {
                        Text("Your Claude accounts, from every machine")
                    }
                }
                .font(.caption)
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            Spacer()
            if usage.checking { ProgressView().controlSize(.small) }
            Button { Task { await usage.refresh() } } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(usage.checking)
            .help("Ask every machine again")
            Button("Done") { model.closeUsage() }
                .keyboardShortcut(.cancelAction)
                .help("Back to the space  ⎋")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
