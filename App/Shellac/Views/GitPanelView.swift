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
/// The view that is in front shows its name. The others show only their symbol, so the
/// switch fits a narrow panel.
struct PanelSwitch: View {
    @Environment(\.theme) private var theme
    let mode: AppModel.PanelMode
    /// How many files differ from the last commit.
    let changes: Int
    let pick: (AppModel.PanelMode) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment(.files, symbol: "folder", title: "Files", help: "Files  \(Shortcuts.files.label)")
            segment(.changes, symbol: "plus.forwardslash.minus", title: "Changes", help: "Changes  \(Shortcuts.changes.label)")
            segment(.history, symbol: "clock.arrow.circlepath", title: "History", help: "History  \(Shortcuts.history.label)")
        }
        .padding(2)
        .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 2))
    }

    /// One part of the switch.
    private func segment(_ target: AppModel.PanelMode, symbol: String, title: String, help: String) -> some View {
        let on = mode == target
        return Button { pick(target) } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                if on { Text(title).font(.system(size: theme.metrics.uiFontSize - 1, weight: .semibold)).lineLimit(1).fixedSize() }
                if target == .changes, changes > 0 {
                    Text(changes > 99 ? "99+" : "\(changes)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(SwiftUI.Color(theme.interface.accentText))
                        .padding(.horizontal, 4)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(SwiftUI.Color(theme.interface.accent), in: Capsule())
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .foregroundStyle(SwiftUI.Color(on ? theme.interface.textPrimary : theme.interface.textSecondary))
            .background(
                RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius)
                    .fill(SwiftUI.Color(theme.interface.elevated))
                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                    .opacity(on ? 1 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
