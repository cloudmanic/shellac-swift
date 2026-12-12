//
// GitDiffView.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// What changed in one file, line by line: added lines in green, removed lines in red.
struct GitDiffView: View {
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme
    let route: GitRoute
    /// The size of the code's type.
    let codeSize: Double
    @State private var diff: GitDiff?
    @State private var failed = false

    var body: some View {
        Group {
            if let diff {
                if diff.binary {
                    placeholder(symbol: "doc.zipper", title: "Binary File", detail: "This file is not text, so there are no lines to show.")
                } else if diff.lines.isEmpty {
                    placeholder(symbol: "doc", title: "No Lines Changed", detail: "The file is empty, or only its settings changed.")
                } else {
                    lines(diff)
                }
            } else if failed {
                placeholder(symbol: "exclamationmark.triangle", title: "Could Not Read the Changes", detail: "The machine did not answer. They are read again when it does.")
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(SwiftUI.Color(theme.terminal.background))
        .task(id: route) {
            diff = nil
            failed = false
            while !Task.isCancelled {
                let next = await git.diff(for: route)
                if Task.isCancelled { return }
                if let next {
                    if next != diff { diff = next }
                    failed = false
                } else if diff == nil {
                    failed = true
                }
                // A commit never changes. A file in the checkout changes while agents work on it.
                guard case .change = route else { return }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// The lines of the diff. Long lines wrap, so a narrow panel never scrolls sideways.
    private func lines(_ diff: GitDiff) -> some View {
        let digits = String(diff.lines.compactMap(\.number).max() ?? 0).count
        let gutter = Double(max(digits, 2)) * codeSize * 0.62 + 12
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(diff.lines) { line in
                    GitDiffRow(line: line, first: line.id == 0, gutter: gutter, codeSize: codeSize)
                }
                if diff.truncated {
                    Text("This diff is long. Only its first \(GitDiff.lineLimit.formatted()) lines are shown.")
                        .font(.system(size: codeSize))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                        .padding(12)
                }
            }
            .padding(.bottom, 8)
        }
    }

    /// A quiet message where there are no lines to show.
    private func placeholder(symbol: String, title: String, detail: String) -> some View {
        GitNote(symbol: symbol, title: title, detail: detail).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One line of a diff.
private struct GitDiffRow: View {
    @Environment(\.theme) private var theme
    let line: DiffLine
    /// True for the line at the top, which needs no gap over it.
    let first: Bool
    let gutter: Double
    let codeSize: Double

    var body: some View {
        switch line.kind {
        case .hunk:
            // The lines between two parts of a diff are left out, and this strip stands for them.
            HStack(spacing: 6) {
                Image(systemName: "ellipsis").font(.system(size: codeSize - 2, weight: .bold))
                Text(line.text).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: codeSize - 1, design: .monospaced))
            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            .padding(.horizontal, 10)
            .padding(.vertical, line.text.isEmpty ? 2 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SwiftUI.Color(theme.interface.hover))
            .padding(.top, first ? 0 : 6)
            .opacity(first && line.text.isEmpty ? 0 : 1)
            .frame(height: first && line.text.isEmpty ? 4 : nil)
        case .note:
            Text(line.text)
                .font(.system(size: codeSize - 1).italic())
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                .padding(.leading, gutter + codeSize + 8)
                .padding(.vertical, 2)
        case .context, .added, .removed:
            let color: SwiftUI.Color? = line.kind == .added ? theme.gitAdded : line.kind == .removed ? theme.gitRemoved : nil
            HStack(alignment: .top, spacing: 0) {
                Text(line.number.map(String.init) ?? "")
                    .foregroundStyle(color?.opacity(0.9) ?? SwiftUI.Color(theme.interface.textTertiary))
                    .frame(width: gutter, alignment: .trailing)
                Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                    .foregroundStyle(color ?? .clear)
                    .frame(width: codeSize + 4)
                Text(text(color))
                    .foregroundStyle(SwiftUI.Color(theme.terminal.foreground))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 8)
            }
            .font(.system(size: codeSize, design: .monospaced))
            .padding(.vertical, 1.5)
            .background(color?.opacity(0.13) ?? .clear)
            .contextMenu {
                Button("Copy Line", systemImage: "doc.on.doc") { GitClipboard.copy(line.text) }
            }
        }
    }

    /// The line's text, with the part that was edited in a stronger shade of the line's color.
    private func text(_ color: SwiftUI.Color?) -> AttributedString {
        var styled = AttributedString(line.text.isEmpty ? " " : line.text)
        guard let color, let changed = line.changed, changed.upperBound <= line.text.count else { return styled }
        let from = styled.index(styled.startIndex, offsetByCharacters: changed.lowerBound)
        let to = styled.index(styled.startIndex, offsetByCharacters: changed.upperBound)
        styled[from..<to].backgroundColor = color.opacity(0.3)
        return styled
    }
}
