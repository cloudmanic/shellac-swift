//
// AgentUsageScreen.swift
// Shellac
//
// Created on 2026-12-21.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The Agent Usage page as a sheet: how much of each Claude account's plan limits is used,
/// read from every machine. A pull down reads the numbers again.
struct AgentUsageScreen: View {
    @ObservedObject var usage: AgentUsageStore
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        let compact = width == .compact
        NavigationStack {
            ScrollView {
                // The pace marks and reset times move with the clock.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 16) {
                        status
                        AgentUsageContent(usage: usage, now: context.date, compact: compact)
                    }
                    .frame(maxWidth: 920)
                    .padding(compact ? 16 : 24)
                    .frame(maxWidth: .infinity)
                }
            }
            .refreshable { await usage.refresh() }
            .background(SwiftUI.Color(theme.interface.content))
            .navigationTitle("Agent Usage")
            .navigationBarTitleDisplayMode(.inline)
            .connectionBar()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if usage.checking {
                        ProgressView()
                    } else {
                        Button { Task { await usage.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Refresh")
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task {
            usage.showSaved()
            while !Task.isCancelled {
                await usage.refresh()
                try? await Task.sleep(for: AgentUsageStore.shownInterval)
            }
        }
    }

    /// When the numbers were read.
    private var status: some View {
        Group {
            if usage.checking {
                Text("Checking your machines…")
            } else if let last = usage.lastCheck {
                Text("Updated ") + Text(last, style: .relative) + Text(" ago")
            } else {
                Text("Your Claude accounts, from every machine")
            }
        }
        .font(.system(size: theme.metrics.uiFontSize - 3))
        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
    }
}
