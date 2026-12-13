//
// ChatTools.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The fill behind a tool row while the pointer is over it or a finger is on it. At rest
/// a row has no box at all, so a long piece of work stays quiet.
struct ToolRowStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    var hovering: Bool

    /// The row with its fill, which shows only under the pointer or a finger.
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background {
            RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius, style: .continuous)
                .fill(configuration.isPressed ? theme.wash(0.08, 0.06) : theme.wash(0.045, 0.035))
                .opacity(configuration.isPressed || hovering ? 1 : 0)
        }
    }
}

/// A tool the agent used: one quiet line that opens to show the input and what came back.
struct ToolRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let call: ToolCall
    @State private var open = ChatTesting.openTools
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if hasBody { withAnimation(.smooth(duration: 0.24)) { open.toggle() } }
            } label: {
                HStack(spacing: 0) {
                    RailMark { mark }
                    Text(call.name)
                        .font(.system(size: chat.u(0.93), weight: .medium))
                        .foregroundStyle(SwiftUI.Color(call.failed ? theme.status.error : theme.interface.textSecondary))
                        .lineLimit(1)
                        .frame(minWidth: chat.u(3.4), alignment: .leading)
                        .padding(.trailing, chat.u(0.5))
                    Text(call.summary)
                        .font(summaryIsProse ? .system(size: chat.u(0.93)) : .system(size: chat.codeSize, design: .monospaced))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if hasBody {
                        Image(systemName: "chevron.right")
                            .font(.system(size: chat.u(0.6), weight: .semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                            // A Mac shows the arrow when the pointer is over the row.
                            .opacity(!chat.mac || hovering || open ? 1 : 0)
                            .padding(.trailing, chat.u(0.5))
                    }
                }
                .frame(minHeight: chat.mac ? 24 : 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(ToolRowStyle(hovering: hovering && hasBody))
            .onHover { hovering = $0 }
            .accessibilityLabel("\(call.name), \(call.summary)\(call.failed ? ", failed" : "")")
            if open {
                ToolDetail(call: call)
                    .padding(.leading, chat.gutter)
                    .padding(.top, chat.u(0.3))
                    .padding(.bottom, chat.u(0.6))
                    .transition(.opacity)
            }
        }
    }

    /// The mark in the strip: a spinner while the tool runs, a warning when it failed, and
    /// else a picture for the kind of tool.
    @ViewBuilder private var mark: some View {
        if !call.finished {
            ProgressView().controlSize(chat.mac ? .mini : .small).tint(SwiftUI.Color(theme.interface.textSecondary))
        } else if call.failed {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: chat.u(0.8)))
                .foregroundStyle(SwiftUI.Color(theme.status.error))
        } else {
            Image(systemName: Self.icon(for: call.name))
                .font(.system(size: chat.u(0.8), weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
        }
    }

    /// True when there is more to show than the one line.
    private var hasBody: Bool {
        !call.detail.isEmpty || !(call.removed ?? "").isEmpty || !(call.added ?? "").isEmpty || !(call.result ?? "").isEmpty || !call.images.isEmpty || call.picturesLeftOut > 0
    }

    /// True when the summary is a sentence and not a path, a pattern or a command. A
    /// sentence reads better in the text font.
    private var summaryIsProse: Bool {
        switch call.name {
        case "Agent", "WebSearch", "Plan": return true
        case "Bash": return !call.detail.hasPrefix(call.summary.replacingOccurrences(of: "…", with: ""))
        default: return false
        }
    }

    /// A picture for the kind of tool.
    static func icon(for name: String) -> String {
        switch name {
        case "Bash": return "terminal"
        case "Read": return "doc.text"
        case "Write": return "doc.badge.plus"
        case "Edit": return "pencil"
        case "Grep", "Glob": return "magnifyingglass"
        case "Agent": return "person.2"
        case "WebFetch", "WebSearch": return "globe"
        case "Plan": return "checklist"
        default: return "wrench.and.screwdriver"
        }
    }
}

/// A run of tools as one line that says what the run did, such as "Read 4 files, ran 2
/// commands". It opens to show each tool. While a tool runs, the line shows that tool.
struct ToolGroup: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let calls: [ToolCall]
    @State private var open = ChatTesting.openTools
    @State private var hovering = false

    var body: some View {
        let live = calls.last.flatMap { $0.finished ? nil : $0 }
        let failed = ToolSummary.failures(in: calls)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.smooth(duration: 0.24)) { open.toggle() }
            } label: {
                HStack(spacing: 0) {
                    RailMark {
                        if live != nil {
                            ProgressView().controlSize(chat.mac ? .mini : .small).tint(SwiftUI.Color(theme.interface.textSecondary))
                        } else {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: chat.u(0.8), weight: .medium))
                                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                        }
                    }
                    Group {
                        if let live {
                            Text(live.name).fontWeight(.medium) + Text("  " + live.summary)
                        } else {
                            Text(ToolSummary.sentence(for: calls))
                                + Text(failed > 0 ? " · \(failed) failed" : "").foregroundColor(SwiftUI.Color(theme.status.error))
                        }
                    }
                    .font(.system(size: chat.u(0.93)))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(chat.compact ? 2 : 1)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    if live != nil {
                        Text("\(calls.count - 1) done")
                            .font(.system(size: chat.smallSize))
                            .monospacedDigit()
                            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                            .padding(.trailing, chat.u(0.5))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: chat.u(0.6), weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                        .opacity(!chat.mac || hovering || open ? 1 : 0)
                        .padding(.trailing, chat.u(0.5))
                }
                .frame(minHeight: chat.mac ? 24 : 36)
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.2), value: live == nil)
            }
            .buttonStyle(ToolRowStyle(hovering: hovering))
            .onHover { hovering = $0 }
            .accessibilityLabel(live.map { "\($0.name), \($0.summary), \(calls.count - 1) done" } ?? ToolSummary.sentence(for: calls) + (failed > 0 ? ", \(failed) failed" : ""))
            .accessibilityHint("Shows the steps")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(calls, id: \.id) { ToolRow(call: $0) }
                }
                .transition(.opacity)
            }
        }
    }
}

/// What a tool was given and what it gave back, shown when its row is open.
struct ToolDetail: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    @Environment(\.toolPictures) private var fetchPictures
    let call: ToolCall
    /// The tool's pictures, fetched when this row opened.
    @State private var fetched: [ChatImage] = []
    @State private var fetching = false

    var body: some View {
        VStack(alignment: .leading, spacing: chat.u(0.5)) {
            if call.name == "Plan" {
                plan
            } else if !call.detail.isEmpty {
                CodePanel(text: call.detail, title: inputTitle, language: call.name == "Bash" ? "bash" : nil, maxLines: 12)
            }
            if let removed = call.removed, let added = call.added, !(removed.isEmpty && added.isEmpty) {
                DiffPanel(removed: removed, added: added)
            } else if let added = call.added, !added.isEmpty {
                CodePanel(text: added, title: "New file", language: FileBrowser.language(forFile: call.summary), maxLines: 12)
            }
            // An edit that worked only says so, and the row already shows that.
            if let result = call.result, !result.isEmpty, call.failed || !(call.name == "Edit" || call.name == "Write") {
                CodePanel(text: result, title: call.failed ? "Error" : "Output", maxLines: 12, tint: call.failed ? theme.status.error : nil)
            }
            ForEach(call.images.isEmpty ? fetched : call.images, id: \.id) { picture in
                if let image = ChatPicture.decoded(picture) { ChatPicture(image: image) }
            }
            if fetching {
                HStack(spacing: chat.u(0.4)) {
                    ProgressView().controlSize(.small).tint(SwiftUI.Color(theme.interface.textSecondary))
                    Text("Loading picture…")
                }
                .font(.system(size: chat.smallSize))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
        }
        .task { await loadPictures() }
    }

    /// Fetches the pictures that the read of the conversation left out.
    private func loadPictures() async {
        guard call.images.isEmpty, call.picturesLeftOut > 0, fetched.isEmpty, let fetchPictures else { return }
        fetching = true
        fetched = await fetchPictures(call.id)
        fetching = false
    }

    /// The header of the input, in the word that fits the tool.
    private var inputTitle: String {
        switch call.name {
        case "Bash": return "Command"
        case "Agent", "WebFetch": return "Prompt"
        default: return "Input"
        }
    }

    /// The steps of the agent's plan, each with a mark for done, in work, or not started.
    private var plan: some View {
        VStack(alignment: .leading, spacing: chat.u(0.35)) {
            ForEach(Array(call.detail.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                let state = line.first
                HStack(alignment: .top, spacing: 0) {
                    Image(systemName: state == "✓" ? "checkmark.circle.fill" : state == "▸" ? "circle.lefthalf.filled" : "circle")
                        .font(.system(size: chat.u(0.9)))
                        .foregroundStyle(SwiftUI.Color(state == "○" ? theme.interface.textTertiary : theme.interface.accent))
                        .frame(width: chat.u(1.45), height: chat.lineHeight, alignment: .leading)
                    Text(line.dropFirst().trimmingCharacters(in: .whitespaces))
                        .font(.system(size: chat.b))
                        .foregroundStyle(SwiftUI.Color(state == "✓" ? theme.interface.textSecondary : theme.interface.textPrimary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The lines an edit took out and the lines it put in, as one panel. Each line has a mark
/// and a thin color across its whole row, so the change reads at a glance.
struct DiffPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let removed: String
    let added: String
    @State private var open = false
    @State private var width: CGFloat = 0

    /// The most lines shown before the rest is folded away.
    private let maxLines = 16

    var body: some View {
        let lines = Self.lines(removed: removed, added: added)
        let folded = !open && lines.count > maxLines + 3
        VStack(alignment: .leading, spacing: 0) {
            Text("Changes")
                .font(.system(size: chat.u(0.78), weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .frame(height: chat.u(1.8))
                .padding(.leading, chat.u(0.9))
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array((folded ? Array(lines.prefix(maxLines)) : lines).enumerated()), id: \.offset) { _, line in
                        HStack(spacing: 0) {
                            Text(line.added ? "+" : "−")
                                .foregroundStyle(SwiftUI.Color(line.added ? theme.status.done : theme.status.error))
                                .frame(width: chat.u(1.3), alignment: .leading)
                            Text(line.text.isEmpty ? " " : line.text).foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        }
                        .padding(.horizontal, chat.u(0.9))
                        .padding(.vertical, 1.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SwiftUI.Color(line.added ? theme.status.done : theme.status.error).opacity(theme.isDark ? 0.14 : 0.10))
                    }
                }
                .font(.system(size: chat.codeSize, design: .monospaced))
                .textSelection(.enabled)
                // The color of a short line still goes across the whole panel.
                .frame(minWidth: width, alignment: .leading)
            }
            if lines.count > maxLines + 3 {
                Button(open ? "Show less" : "Show all \(lines.count) lines") { withAnimation(.smooth(duration: 0.24)) { open.toggle() } }
                    .buttonStyle(.plain)
                    .font(.system(size: chat.smallSize))
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                    .padding(.horizontal, chat.u(0.9))
                    .padding(.vertical, chat.u(0.5))
            } else {
                SwiftUI.Color.clear.frame(height: chat.u(0.5))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.wash(0.055, 0.035), in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(SwiftUI.Color(theme.interface.divider), lineWidth: 0.5))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// The panel's outline, the same as a code block's.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 2, style: .continuous) }

    /// The removed lines, then the added lines.
    static func lines(removed: String, added: String) -> [(added: Bool, text: String)] {
        let out = removed.isEmpty ? [] : removed.split(separator: "\n", omittingEmptySubsequences: false).map { (added: false, text: String($0)) }
        let into = added.isEmpty ? [] : added.split(separator: "\n", omittingEmptySubsequences: false).map { (added: true, text: String($0)) }
        return out + into
    }
}
