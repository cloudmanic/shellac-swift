//
// GitViews.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// A small round button of the branch bar: an arrow, and a count when there is one.
struct GitPill: View {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    let symbol: String
    var label: String?
    /// True to fill the button with the accent color, when it has work to do.
    var strong = false
    let help: String
    let action: () -> Void

    var body: some View {
        let sizes = GitSizes(theme)
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: sizes.detail, weight: .bold))
                if let label { Text(label).font(.system(size: sizes.detail, weight: .semibold).monospacedDigit()) }
            }
            .padding(.horizontal, label == nil ? 0 : sizes.control * 0.36)
            .frame(minWidth: sizes.control, minHeight: sizes.control)
            .foregroundStyle(SwiftUI.Color(strong ? theme.interface.accentText : theme.interface.textSecondary))
            .background(SwiftUI.Color(strong ? theme.interface.accent : theme.interface.hover), in: Capsule())
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // A narrow panel shortens the branch name beside the pill, never the pill's word.
        .fixedSize()
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Gives a menu the look of a plain symbol, with no arrow beside it.
private struct QuietMenu: ViewModifier {
    /// The Mac draws a menu as a boxed button unless it is told not to.
    func body(content: Content) -> some View {
        #if os(macOS)
        content.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        #else
        content.menuIndicator(.hidden)
        #endif
    }
}

/// The line at the top of the git panel: the branch, how far it is from the server, and
/// the buttons that pull and push.
struct GitBranchBar: View {
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme
    @State private var rebaseTarget: String?

    var body: some View {
        if let snapshot = git.snapshot {
            let sizes = GitSizes(theme)
            HStack(spacing: 8) {
                Image(systemName: snapshot.detached && snapshot.rebasing == nil ? "smallcircle.filled.circle" : "arrow.triangle.branch")
                    .font(.system(size: sizes.text, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                VStack(alignment: .leading, spacing: 1) {
                    Text(snapshot.rebasing ?? snapshot.branch)
                        .font(.system(size: sizes.text, weight: .semibold))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail(snapshot))
                        .font(.system(size: sizes.detail))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                        .lineLimit(1)
                }
                // A few letters of the branch stay in view however narrow the panel is.
                .frame(minWidth: 44, alignment: .leading)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                if let working = git.working {
                    ProgressView().controlSize(.small)
                    Text(working)
                        .font(.system(size: sizes.detail))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        .lineLimit(1)
                } else if snapshot.operation == nil {
                    // A stopped rebase or merge must end first, so its banner holds the only actions.
                    if snapshot.remote != nil {
                        GitPill(symbol: "arrow.down", label: snapshot.behind > 0 ? "\(snapshot.behind)" : nil, strong: snapshot.behind > 0, help: "Pull") { git.pull() }
                            .disabled(snapshot.upstream == nil)
                        // The push button drops its word when the panel is too narrow for it.
                        ViewThatFits(in: .horizontal) {
                            pushPill(snapshot, named: true)
                            pushPill(snapshot, named: false)
                        }
                        .layoutPriority(1)
                    }
                    more(snapshot)
                }
            }
            .padding(.horizontal, sizes.inset + 2)
            .padding(.vertical, GitSizes.touch ? 10 : 7)
            .task(id: snapshot.head) { await git.loadBranches() }
            .confirmationDialog(
                "Rebase \(snapshot.branch) onto \(rebaseTarget ?? "")?",
                isPresented: Binding(get: { rebaseTarget != nil }, set: { if !$0 { rebaseTarget = nil } }), titleVisibility: .visible
            ) {
                Button("Rebase") { if let rebaseTarget { git.rebase(onto: rebaseTarget) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The commits of this branch are made again on top of \(rebaseTarget ?? ""). Work that is not committed is kept.")
            }
        }
    }

    /// The button that pushes the branch. It shows "Publish" for a branch the server does not
    /// have yet, or the count of commits to push.
    private func pushPill(_ snapshot: GitSnapshot, named: Bool) -> some View {
        let label = snapshot.upstream == nil ? "Publish" : snapshot.ahead > 0 ? "\(snapshot.ahead)" : nil
        return GitPill(
            symbol: "arrow.up", label: named ? label : nil,
            strong: snapshot.upstream == nil || snapshot.ahead > 0, help: snapshot.upstream == nil ? "Push This Branch to the Server" : "Push"
        ) { git.push() }
            .disabled(snapshot.upstream != nil && snapshot.ahead == 0)
    }

    /// One short line on where the branch stands.
    private func detail(_ snapshot: GitSnapshot) -> String {
        if snapshot.operation == .rebase { return "Rebase stopped" }
        if snapshot.operation == .merge { return "Merge not finished" }
        if snapshot.detached { return "No branch is checked out" }
        guard snapshot.remote != nil else { return "No server" }
        guard let upstream = snapshot.upstream else { return "Not pushed yet" }
        var parts: [String] = []
        if snapshot.ahead > 0 { parts.append("\(snapshot.ahead) to push") }
        if snapshot.behind > 0 { parts.append("\(snapshot.behind) to pull") }
        return parts.isEmpty ? "Up to date with \(upstream)" : parts.joined(separator: " · ")
    }

    /// The actions that are used less often than pull and push.
    private func more(_ snapshot: GitSnapshot) -> some View {
        let sizes = GitSizes(theme)
        return Menu {
            Button("Fetch", systemImage: "arrow.triangle.2.circlepath") { git.fetch() }
                .disabled(snapshot.remote == nil)
            Button("Pull with Rebase", systemImage: "arrow.down.to.line") { git.pull(rebase: true) }
                .disabled(snapshot.upstream == nil)
            Menu("Rebase onto", systemImage: "arrow.triangle.pull") {
                ForEach(git.branches, id: \.self) { branch in
                    Button(branch) { rebaseTarget = branch }
                }
            }
            .disabled(git.branches.isEmpty || snapshot.detached || snapshot.operation != nil)
            Divider()
            Button("Copy Branch Name", systemImage: "doc.on.doc") { GitClipboard.copy(snapshot.branch) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: sizes.detail, weight: .bold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .frame(width: sizes.control, height: sizes.control)
                .background(SwiftUI.Color(theme.interface.hover), in: Circle())
                .contentShape(Circle())
        }
        .modifier(QuietMenu())
        .help("More Git Actions")
        .accessibilityLabel("More Git Actions")
    }
}

/// The messages under the branch bar: a step git stopped in, what went wrong, and what went well.
struct GitBanners: View {
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme
    @State private var confirmAbort = false

    var body: some View {
        let sizes = GitSizes(theme)
        VStack(spacing: 6) {
            if let operation = git.snapshot?.operation {
                banner(symbol: "exclamationmark.triangle.fill", color: SwiftUI.Color(theme.status.blocked)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(operation == .rebase
                            ? "The rebase stopped on a conflict. Fix the files marked !, then continue."
                            : "The merge is not finished. Fix the files marked !, then commit.")
                            .font(.system(size: sizes.detail))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            if operation == .rebase {
                                Button("Continue") { git.continueRebase() }.buttonStyle(.borderedProminent)
                            }
                            Button("Abort") { confirmAbort = true }
                        }
                        .controlSize(.small)
                        .disabled(git.working != nil)
                    }
                }
            }
            if let failure = git.failure {
                banner(symbol: "xmark.octagon.fill", color: SwiftUI.Color(theme.status.error)) {
                    Text(failure)
                        .font(.system(size: sizes.detail, design: .monospaced))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        .lineLimit(8)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { git.failure = nil } label: {
                        Image(systemName: "xmark").font(.system(size: sizes.detail - 1, weight: .bold))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                            .frame(width: sizes.control, height: sizes.control)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
            }
            if let note = git.note {
                banner(symbol: "checkmark.circle.fill", color: SwiftUI.Color(theme.status.done)) {
                    Text(note)
                        .font(.system(size: sizes.detail, weight: .medium))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, sizes.inset)
        .padding(.bottom, git.snapshot?.operation != nil || git.failure != nil || git.note != nil ? 8 : 0)
        .animation(.easeOut(duration: 0.2), value: git.note)
        .animation(.easeOut(duration: 0.2), value: git.failure)
        .confirmationDialog(
            git.snapshot?.operation == .merge ? "Abort the merge?" : "Abort the rebase?",
            isPresented: $confirmAbort, titleVisibility: .visible
        ) {
            Button("Abort", role: .destructive) { git.abortOperation() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The branch goes back to how it was before. Fixes you made to the conflicts are lost.")
        }
    }

    /// One tinted box with a symbol in its color.
    private func banner(symbol: String, color: SwiftUI.Color, @ViewBuilder content: () -> some View) -> some View {
        let sizes = GitSizes(theme)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: sizes.text))
                .foregroundStyle(color)
                .padding(.top, 1)
            content()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 2))
    }
}

/// One changed file in a list: its kind, its name and folder, and its line counts.
struct GitChangeRow: View {
    @Environment(\.theme) private var theme
    let change: GitChange
    /// Nil for a list with no choice of files. Else true when the file goes into the commit.
    var included: Bool?
    var toggle: () -> Void = {}
    let action: () -> Void

    var body: some View {
        let sizes = GitSizes(theme)
        HStack(spacing: 8) {
            if let included {
                Button(action: toggle) {
                    Image(systemName: included ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: sizes.text + 2))
                        .foregroundStyle(SwiftUI.Color(included ? theme.interface.accent : theme.interface.textTertiary))
                        .frame(width: sizes.text + 8, height: sizes.row)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(included ? "In the commit" : "Left out of the commit")
            }
            GitBadge(kind: change.kind)
            name
            Spacer(minLength: 4)
            GitCounts(additions: change.additions, deletions: change.deletions, binary: change.binary)
            if GitSizes.touch {
                Image(systemName: "chevron.right")
                    .font(.system(size: sizes.detail, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
        }
        .padding(.horizontal, sizes.inset + 2)
        .frame(minHeight: sizes.row)
        .modifier(GitRowBackground())
        .onTapGesture(perform: action)
        .contextMenu {
            Button("Copy Path", systemImage: "doc.on.doc") { GitClipboard.copy(change.path) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// The file's name, with its folder beside it where rows are short and under it where they are tall.
    @ViewBuilder private var name: some View {
        let sizes = GitSizes(theme)
        let title = Text(change.name)
            .font(.system(size: sizes.text))
            .strikethrough(change.kind == .deleted)
            .foregroundStyle(SwiftUI.Color(change.kind == .deleted || included == false ? theme.interface.textSecondary : theme.interface.textPrimary))
            .lineLimit(1)
            .truncationMode(.middle)
        let folder = Text(change.folder)
            .font(.system(size: sizes.detail))
            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            .lineLimit(1)
            .truncationMode(.head)
        if GitSizes.touch {
            VStack(alignment: .leading, spacing: 1) {
                title
                if !change.folder.isEmpty { folder }
            }
        } else {
            HStack(spacing: 6) {
                title.layoutPriority(1)
                if !change.folder.isEmpty { folder }
            }
        }
    }
}

/// The line over a list of files: how many there are, and the lines added and removed in all.
struct GitFilesSummary<Leading: View>: View {
    @Environment(\.theme) private var theme
    let changes: [GitChange]
    @ViewBuilder var leading: Leading

    var body: some View {
        let sizes = GitSizes(theme)
        let additions = changes.reduce(0) { $0 + $1.additions }
        let deletions = changes.reduce(0) { $0 + $1.deletions }
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                leading
                Text(changes.count == 1 ? "1 changed file" : "\(changes.count) changed files")
                    .font(.system(size: sizes.detail, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(1)
                Spacer(minLength: 4)
                GitCounts(additions: additions, deletions: deletions)
            }
            GitShareBar(additions: additions, deletions: deletions)
        }
        .padding(.horizontal, sizes.inset + 2)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

/// The files that differ from the last commit, and the box that commits them.
struct GitChangesView: View {
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme

    var body: some View {
        let sizes = GitSizes(theme)
        if let snapshot = git.snapshot, !snapshot.changes.isEmpty {
            VStack(spacing: 0) {
                GitFilesSummary(changes: snapshot.changes) {
                    Button { git.includeAll(!git.excluded.isEmpty) } label: {
                        Image(systemName: git.excluded.isEmpty ? "checkmark.circle.fill" : git.included.isEmpty ? "circle" : "minus.circle.fill")
                            .font(.system(size: sizes.text + 2))
                            .foregroundStyle(SwiftUI.Color(git.included.isEmpty ? theme.interface.textTertiary : theme.interface.accent))
                            .frame(width: sizes.text + 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(git.excluded.isEmpty ? "Leave Every File Out" : "Put Every File In")
                    .accessibilityLabel(git.excluded.isEmpty ? "Leave Every File Out" : "Put Every File In")
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(snapshot.changes) { change in
                            GitChangeRow(change: change, included: !git.excluded.contains(change.path), toggle: { git.toggle(change.path) }) {
                                git.open(.change(change.path))
                            }
                        }
                        if snapshot.truncated {
                            Text("Only the first \(GitScripts.changeLimit.formatted()) changed files are shown.")
                                .font(.system(size: sizes.detail))
                                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                                .padding(12)
                        }
                    }
                    .padding(.bottom, 6)
                }
                // A stopped rebase makes its commits itself when it continues.
                if git.snapshot?.operation != .rebase {
                    Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                    GitCommitBox(git: git)
                }
            }
        } else if git.loaded, let snapshot = git.snapshot {
            ScrollView {
                VStack(spacing: 4) {
                    GitNote(
                        symbol: "checkmark.circle", title: "No Changes",
                        detail: snapshot.ahead > 0 ? "Everything here is committed, and not all of it is on the server." : "Everything in this space is committed."
                    )
                    if snapshot.ahead > 0, snapshot.upstream != nil {
                        Button(snapshot.ahead == 1 ? "Push 1 Commit" : "Push \(snapshot.ahead) Commits") { git.push() }
                            .buttonStyle(.borderedProminent)
                            .disabled(git.working != nil)
                    }
                }
                .padding(.top, 24)
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The message box and the button that commits the files that are in.
struct GitCommitBox: View {
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme
    @FocusState private var typing: Bool

    var body: some View {
        let sizes = GitSizes(theme)
        let radius = theme.metrics.smallCornerRadius + 2
        // A button that cannot be used yet is drawn quiet, so the accent color always means "ready".
        let ink = SwiftUI.Color(git.canCommit ? theme.interface.accentText : theme.interface.textTertiary)
        let fill = SwiftUI.Color(git.canCommit ? theme.interface.accent : theme.interface.hover)
        VStack(spacing: 8) {
            TextField("Message", text: $git.message, axis: .vertical)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .font(.system(size: sizes.text))
                .focused($typing)
                .padding(.horizontal, 10)
                .padding(.vertical, GitSizes.touch ? 10 : 7)
                .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(SwiftUI.Color(theme.interface.focusRing).opacity(typing ? 0.7 : 0), lineWidth: 1.5))
                .onKeyPress(keys: [.return]) { press in
                    // Return alone makes a new line in the message. With Command it commits.
                    guard press.modifiers.contains(.command) else { return .ignored }
                    git.commit()
                    return .handled
                }
            HStack(spacing: 1) {
                Button { git.commit() } label: {
                    Text(title)
                        .font(.system(size: sizes.text, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: sizes.control + 6)
                        .foregroundStyle(ink)
                        .background(fill, in: UnevenRoundedRectangle(
                            topLeadingRadius: radius, bottomLeadingRadius: radius,
                            bottomTrailingRadius: canPush ? 2 : radius, topTrailingRadius: canPush ? 2 : radius
                        ))
                }
                .buttonStyle(.plain)
                .help("Commit  ⌘↩")
                if canPush {
                    Menu {
                        Button("Commit and Push", systemImage: "arrow.up") { git.commit(thenPush: true) }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: sizes.detail - 1, weight: .bold))
                            .frame(width: sizes.control + 8, height: sizes.control + 6)
                            .foregroundStyle(ink)
                            .background(fill, in: UnevenRoundedRectangle(
                                topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: radius, topTrailingRadius: radius
                            ))
                            .contentShape(Rectangle())
                    }
                    .modifier(QuietMenu())
                    .accessibilityLabel("More Ways to Commit")
                }
            }
            .disabled(!git.canCommit)
        }
        .padding(sizes.inset)
        .onChange(of: typing) { _, on in git.messageHasKeyboard = on }
        .onDisappear { git.messageHasKeyboard = false }
    }

    /// True when a commit can go on to the server in the same step.
    private var canPush: Bool { git.snapshot?.remote != nil }

    /// The button's words: how many of the files go in.
    private var title: String {
        let all = git.snapshot?.changes.count ?? 0
        let some = git.included.count
        if some == 0 { return "Commit" }
        if some < all { return "Commit \(some) of \(all) Files" }
        return some == 1 ? "Commit 1 File" : "Commit \(some) Files"
    }
}
