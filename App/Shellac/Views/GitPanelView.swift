//
// GitPanelView.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The switch at the top of the panel on the right: the files, the changes, and the history.
/// It spans the panel, and each view is a button of the same width, so the three read as
/// choices. The view in front is raised and has a colored symbol.
struct PanelSwitch: View {
    @Environment(\.theme) private var theme
    let mode: AppModel.PanelMode
    /// How many files differ from the last commit.
    let changes: Int
    let pick: (AppModel.PanelMode) -> Void

    var body: some View {
        // Every view shows its name when the panel is wide enough. In a narrow panel only
        // the one in front does, so the switch still fits.
        ViewThatFits(in: .horizontal) {
            track(allNamed: true)
            track(allNamed: false)
        }
    }

    /// The rounded track that holds the three buttons.
    private func track(allNamed: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 3)
        return HStack(spacing: 3) {
            segment(.files, symbol: "folder", title: "Files", help: "Files  \(Shortcuts.files.label)", allNamed: allNamed)
            segment(.changes, symbol: "plus.forwardslash.minus", title: "Changes", help: "Changes  \(Shortcuts.changes.label)", allNamed: allNamed)
            segment(.history, symbol: "clock.arrow.circlepath", title: "History", help: "History  \(Shortcuts.history.label)", allNamed: allNamed)
        }
        .padding(3)
        .background(SwiftUI.Color(theme.interface.hover), in: shape)
        .overlay(shape.strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
    }

    /// One button of the switch.
    private func segment(_ target: AppModel.PanelMode, symbol: String, title: String, help: String, allNamed: Bool) -> some View {
        PanelSegment(
            symbol: symbol, title: title, help: help, on: mode == target, named: allNamed || mode == target,
            badge: target == .changes ? changes : 0
        ) { pick(target) }
    }
}

/// One button of the panel switch. The one in front is raised. The others light up under the
/// pointer, so they show that they can be clicked.
private struct PanelSegment: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let title: String
    let help: String
    let on: Bool
    /// True to show the title beside the symbol.
    let named: Bool
    /// The count shown on the button, or 0 for none.
    let badge: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius)
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(on ? theme.interface.accent : hovering ? theme.interface.textPrimary : theme.interface.textSecondary))
                if named {
                    Text(title)
                        .font(.system(size: theme.metrics.uiFontSize - 1, weight: on ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
                if badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(SwiftUI.Color(theme.interface.accentText))
                        .padding(.horizontal, 4)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(SwiftUI.Color(theme.interface.accent), in: Capsule())
                }
            }
            .foregroundStyle(SwiftUI.Color(on || hovering ? theme.interface.textPrimary : theme.interface.textSecondary))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(
                shape
                    .fill(SwiftUI.Color(theme.interface.elevated))
                    .shadow(color: .black.opacity(on ? 0.18 : 0), radius: 1.5, y: 0.5)
                    .opacity(on ? 1 : hovering ? 0.6 : 0)
            )
            .overlay(shape.strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5).opacity(on ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help(help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// What is open from one of the git lists: a file's diff, or a commit. It shows in the
/// panel, or over the panes when made large.
struct GitDetailView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme

    var body: some View {
        if let route = git.route.last {
            VStack(spacing: 0) {
                bar(route)
                Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                switch route {
                case .commit(let hash):
                    GitCommitView(git: git, hash: hash)
                case .change, .commitFile:
                    GitDiffView(git: git, route: route, codeSize: max(model.settings.terminalFontSize - 1, 9))
                }
            }
            .background(SwiftUI.Color(theme.interface.content))
            // Escape goes one step back: from large to the panel, then toward the lists.
            .background {
                Button("") { if git.large { git.large = false } else { git.back() } }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The file a route shows, from the changes list or from its commit.
    private func file(_ route: GitRoute) -> GitChange? {
        switch route {
        case .change(let path): return git.change(path)
        case .commitFile(let hash, let path): return git.commitFiles[hash]?.first { $0.path == path }
        case .commit: return nil
        }
    }

    /// The line over the diff or the commit: back, what it is, and the buttons that step
    /// through the files and make the view large.
    private func bar(_ route: GitRoute) -> some View {
        let file = file(route)
        return HStack(spacing: 6) {
            IconButton(symbol: "chevron.left", help: "Back  esc") { git.back() }
            if let file {
                GitBadge(kind: file.kind)
                Text(file.name)
                    .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Text(file.folder)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            } else if case .commit(let hash) = route {
                Text("Commit")
                    .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                Text(git.commit(hash)?.short ?? "")
                    .font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
            Spacer(minLength: 6)
            if let file {
                GitCounts(additions: file.additions, deletions: file.deletions, binary: file.binary)
                IconButton(symbol: "chevron.up", help: "Previous File") { git.step(-1) }
                    .disabled(!git.canStep(-1))
                    .opacity(git.canStep(-1) ? 1 : 0.35)
                IconButton(symbol: "chevron.down", help: "Next File") { git.step(1) }
                    .disabled(!git.canStep(1))
                    .opacity(git.canStep(1) ? 1 : 0.35)
            }
            IconButton(
                symbol: git.large ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                help: git.large ? "Back to the Panel  esc" : "Make It Large"
            ) { git.large.toggle() }
        }
        .padding(.horizontal, 6)
        .frame(height: theme.metrics.tabBarHeight)
        .background(SwiftUI.Color(theme.interface.window))
        .help(file?.path ?? "")
    }
}
