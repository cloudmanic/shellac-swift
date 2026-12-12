//
// GitHistoryViews.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The small label of a branch or tag that points at a commit.
struct GitRefChip: View {
    @Environment(\.theme) private var theme
    /// The name as git writes it: `HEAD -> main`, `origin/main`, `tag: v1`.
    let ref: String

    var body: some View {
        let sizes = GitSizes(theme)
        let look = look
        HStack(spacing: 3) {
            Image(systemName: look.symbol).font(.system(size: sizes.detail - 3, weight: .bold))
            Text(look.name).font(.system(size: sizes.detail - 1, weight: .semibold)).lineLimit(1).truncationMode(.middle)
        }
        .foregroundStyle(look.color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(look.color.opacity(0.15), in: Capsule())
        .frame(maxWidth: 150, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(ref)
    }

    /// The chip's words, symbol and color: the branch that is checked out, a tag, a
    /// branch on a server, or another local branch.
    private var look: (name: String, symbol: String, color: SwiftUI.Color) {
        let ansi = theme.terminal.ansi
        if ref.hasPrefix("HEAD -> ") { return (String(ref.dropFirst(8)), "arrow.triangle.branch", SwiftUI.Color(theme.interface.accent)) }
        if ref.hasPrefix("tag: ") { return (String(ref.dropFirst(5)), "tag.fill", SwiftUI.Color(theme.status.blocked)) }
        if ref.contains("/") { return (ref, "cloud.fill", ansi.count > 5 ? SwiftUI.Color(ansi[5]) : SwiftUI.Color(theme.interface.textSecondary)) }
        return (ref, "arrow.triangle.branch", SwiftUI.Color(theme.status.done))
    }
}

/// One commit in the history: who made it, its first line, when, and its short id.
struct GitCommitRow: View {
    @Environment(\.theme) private var theme
    let commit: GitCommit
    /// True when the commit is here and not on the server.
    let unpushed: Bool
    let action: () -> Void

    var body: some View {
        let sizes = GitSizes(theme)
        HStack(alignment: .top, spacing: 9) {
            GitAvatar(name: commit.author, size: GitSizes.touch ? 32 : 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(commit.subject)
                    .font(.system(size: sizes.text, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    Text(commit.author).lineLimit(1)
                    Text("·")
                    Text(commit.date.formatted(.relative(presentation: .named))).lineLimit(1).layoutPriority(1)
                }
                .font(.system(size: sizes.detail))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                if !commit.refs.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(commit.refs.filter { !$0.hasSuffix("/HEAD") }.prefix(3), id: \.self) { GitRefChip(ref: $0) }
                    }
                    .padding(.top, 1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Text(commit.short)
                    .font(.system(size: sizes.detail, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                if unpushed {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: sizes.text))
                        .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                        .help("Not on the server yet")
                        .accessibilityLabel("Not on the server yet")
                }
            }
        }
        .padding(.horizontal, sizes.inset + 2)
        .padding(.vertical, GitSizes.touch ? 10 : 7)
        .modifier(GitRowBackground())
        .onTapGesture(perform: action)
        .contextMenu {
            Button("Copy Commit ID", systemImage: "number") { GitClipboard.copy(commit.hash) }
            Button("Copy Message", systemImage: "doc.on.doc") { GitClipboard.copy(commit.body.isEmpty ? commit.subject : commit.subject + "\n\n" + commit.body) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// The commits of the branch, newest first. Older ones are read as the person reaches them.
struct GitHistoryView: View {
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if !git.commits.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(git.commits) { commit in
                            GitCommitRow(commit: commit, unpushed: git.snapshot?.remote != nil && git.unpushed.contains(commit.hash)) {
                                git.open(.commit(commit.hash))
                            }
                        }
                        if git.moreCommits {
                            ProgressView().controlSize(.small).padding(14)
                                .onAppear { Task { await git.loadLog() } }
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else if git.logLoaded {
                ScrollView {
                    GitNote(symbol: "clock", title: "No Commits Yet", detail: "The first commit of this checkout will show here.").padding(.top, 24)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(git.machineID ?? "")|\(git.folder ?? "")") {
            if !git.logLoaded { await git.loadLog(reset: true) }
        }
    }
}

/// One commit in full: its whole message, who made it and when, its id, and the files it changed.
struct GitCommitView: View {
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme
    let hash: String
    @State private var copied = false

    var body: some View {
        let sizes = GitSizes(theme)
        ScrollView {
            if let commit = git.commit(hash) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(commit.subject)
                            .font(.system(size: sizes.text + 3, weight: .semibold))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if !commit.body.isEmpty {
                            Text(commit.body)
                                .font(.system(size: sizes.text))
                                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        person(commit)
                        identity(commit)
                        let refs = commit.refs.filter { !$0.hasSuffix("/HEAD") }
                        if !refs.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 4) { ForEach(refs, id: \.self) { GitRefChip(ref: $0) } }
                            }
                        }
                    }
                    .padding(.horizontal, sizes.inset + 2)
                    .padding(.vertical, 12)
                    Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1).padding(.bottom, 6)
                    if let files = git.commitFiles[hash] {
                        if files.isEmpty {
                            GitNote(symbol: "doc", title: "No Files Changed", detail: "This commit holds no change to a file.")
                        } else {
                            GitFilesSummary(changes: files) { EmptyView() }
                            ForEach(files) { file in
                                GitChangeRow(change: file) { git.open(.commitFile(hash: hash, path: file.path)) }
                            }
                        }
                    } else {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(20)
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .task(id: hash) { await git.loadFiles(of: hash) }
    }

    /// Who made the commit, and when.
    private func person(_ commit: GitCommit) -> some View {
        let sizes = GitSizes(theme)
        return HStack(spacing: 9) {
            GitAvatar(name: commit.author, size: GitSizes.touch ? 34 : 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(commit.author)
                    .font(.system(size: sizes.text, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .lineLimit(1)
                Text(commit.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: sizes.detail))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if git.snapshot?.remote != nil, git.unpushed.contains(commit.hash) {
                Label("Not pushed", systemImage: "arrow.up.circle.fill")
                    .font(.system(size: sizes.detail, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The commit's id. A click copies all of it.
    private func identity(_ commit: GitCommit) -> some View {
        let sizes = GitSizes(theme)
        return Button {
            GitClipboard.copy(commit.hash)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "number").foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                Text(commit.hash)
                    .font(.system(size: sizes.detail, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(SwiftUI.Color(copied ? theme.status.done : theme.interface.textTertiary))
            }
            .font(.system(size: sizes.detail, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: sizes.control + 8)
            .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy the Commit ID")
        .accessibilityLabel("Commit ID \(commit.short). Copy.")
    }
}
