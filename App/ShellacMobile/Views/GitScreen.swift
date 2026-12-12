//
// GitScreen.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The sheet with a space's git checkout: its branch, its changes and its history, with a
/// file's diff and a commit one step in.
struct GitScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var git: GitPanel
    let ref: SpaceRef

    var body: some View {
        let space = model.space(ref)
        NavigationStack(path: $git.route) {
            VStack(spacing: 0) {
                if git.isRepo {
                    GitBranchBar(git: git)
                    GitBanners(git: git)
                    Picker("View", selection: $git.tab) {
                        Text(changesTitle).tag(GitPanel.Tab.changes)
                        Text("History").tag(GitPanel.Tab.history)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                    if git.tab == .changes { GitChangesView(git: git) } else { GitHistoryView(git: git) }
                } else if git.loaded {
                    ContentUnavailableView("No Git Here", systemImage: "arrow.triangle.branch", description: Text("This space's folder is not in a git checkout."))
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(SwiftUI.Color(theme.interface.content))
            .navigationTitle(space?.name ?? "Git")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: GitRoute.self) { route in
                destination(route)
            }
        }
        .modifier(PageSized())
        // The git views stay on the space's own folder, whatever folder its terminals are in.
        .task(id: "\(ref.machineID)|\(space?.cwd ?? "")") {
            guard let folder = space?.cwd, !folder.isEmpty else { return }
            // Files change while agents work, so the checkout is read again and again.
            while !Task.isCancelled {
                git.point(session: model.session(ref.machineID), machineID: ref.machineID, folder: folder)
                await git.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// The name of the changes view, with the number of changed files.
    private var changesTitle: String {
        let count = git.snapshot?.changes.count ?? 0
        return count > 0 ? "Changes  \(count)" : "Changes"
    }

    /// The file a route shows, from the changes list or from its commit.
    private func file(_ route: GitRoute) -> GitChange? {
        switch route {
        case .change(let path): return git.change(path)
        case .commitFile(let hash, let path): return git.commitFiles[hash]?.first { $0.path == path }
        case .commit: return nil
        }
    }

    /// The screen one step in from a list: a commit, or the diff of a file.
    @ViewBuilder private func destination(_ route: GitRoute) -> some View {
        switch route {
        case .commit(let hash):
            GitCommitView(git: git, hash: hash)
                .background(SwiftUI.Color(theme.interface.content))
                .navigationTitle("Commit")
                .navigationBarTitleDisplayMode(.inline)
        case .change, .commitFile:
            let file = file(route)
            GitDiffView(git: git, route: route, codeSize: 12)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 6) {
                            if let file { GitBadge(kind: file.kind) }
                            Text(file?.name ?? "")
                                .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
                                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { git.step(-1) } label: { Image(systemName: "chevron.up") }
                            .disabled(!git.canStep(-1))
                            .accessibilityLabel("Previous File")
                        Button { git.step(1) } label: { Image(systemName: "chevron.down") }
                            .disabled(!git.canStep(1))
                            .accessibilityLabel("Next File")
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let file { footer(file) }
                }
        }
    }

    /// The line under a diff: the file's folder and how many lines changed.
    private func footer(_ file: GitChange) -> some View {
        HStack(spacing: 8) {
            Text(file.folder.isEmpty ? file.kind.title : file.folder)
                .font(.system(size: theme.metrics.uiFontSize - 3))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            GitCounts(additions: file.additions, deletions: file.deletions, binary: file.binary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.bar)
    }
}

/// The button that opens a space's git sheet.
struct GitButton: View {
    @EnvironmentObject private var model: MobileModel
    let ref: SpaceRef

    var body: some View {
        Button { model.sheet = .git(ref) } label: { Image(systemName: "arrow.triangle.branch") }
            .accessibilityLabel("Changes and History")
    }
}

/// Gives a sheet the size of a page where the system has that size, so a diff gets room on an iPad.
private struct PageSized: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.presentationSizing(.page) } else { content }
    }
}
