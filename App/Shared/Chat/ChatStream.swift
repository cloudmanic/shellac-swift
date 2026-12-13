//
// ChatStream.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The conversation: every row, kept at the bottom as new ones arrive. The Mac and the
/// phone show the same stream; only the message box under it differs.
struct ChatStream: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let items: [ChatItem]
    /// Messages the person sent that the agent's conversation does not show yet.
    let pending: [PendingMessage]
    let loading: Bool
    let working: Bool

    /// The oldest row on show, after the person asked for earlier rows. Nil shows the newest rows.
    @State private var oldest: String?

    /// How many rows the list starts with, and how many more each request for earlier rows
    /// adds. Every row on show is built at once, so the count is kept small.
    private static let page = 60

    var body: some View {
        let all = ChatEntry.rows(from: items)
        let start = oldest.flatMap { id in all.firstIndex { $0.id == id } } ?? max(0, all.count - Self.page)
        let rows = Array(all[start...])
        ScrollViewReader { proxy in
            ScrollView {
                // Not a lazy stack: a lazy stack that is held at its bottom shows a long
                // conversation as an empty list until the person scrolls.
                VStack(alignment: .leading, spacing: 0) {
                    if loading {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the conversation…") }
                            .font(.system(size: chat.b))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    } else if rows.isEmpty && pending.isEmpty {
                        Text("No messages yet. Type below to start.")
                            .font(.system(size: chat.b))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    }
                    if start > 0, let first = rows.first {
                        earlier { 
                            oldest = all[max(0, start - Self.page)].id
                            // The row the person was at stays where it is; the earlier rows go above it.
                            DispatchQueue.main.async { proxy.scrollTo(first.id, anchor: .top) }
                        }
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        ChatEntryRow(entry: row)
                            .padding(.top, chat.gap(after: index > 0 ? Self.kind(rows[index - 1]) : nil, before: Self.kind(row)))
                    }
                    ForEach(Array(pending.enumerated()), id: \.element.id) { index, message in
                        waiting(message)
                            .padding(.top, chat.gap(after: index > 0 ? .person : rows.last.map(Self.kind), before: .person))
                    }
                    if working {
                        WorkingLine(since: Self.asked(all, waiting: !pending.isEmpty))
                            .padding(.top, chat.gap(after: pending.isEmpty ? rows.last.map(Self.kind) : .person, before: .working))
                    }
                    // The room under the last row, which is also the place to scroll to.
                    SwiftUI.Color.clear.frame(height: chat.u(1.7)).id(Self.end)
                }
                .frame(maxWidth: chat.column, alignment: .leading)
                .padding(.horizontal, chat.margin)
                .padding(.top, chat.u(1.2))
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: pending.count) { old, new in
                // A message the person just sent is always brought into view.
                if new > old { withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(Self.end, anchor: .bottom) } }
            }
        }
        .overlay(alignment: .bottom) {
            // Rows fade out over the message box and are not cut in half by its edge.
            LinearGradient(colors: [SwiftUI.Color(theme.interface.content).opacity(0), SwiftUI.Color(theme.interface.content)], startPoint: .top, endPoint: .bottom)
                .frame(height: chat.u(1.5))
                .allowsHitTesting(false)
        }
        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
    }

    /// The button above the oldest row on show, which brings the rows before it.
    private func earlier(_ show: @escaping () -> Void) -> some View {
        Button(action: show) {
            Label("Show earlier messages", systemImage: "arrow.up")
                .font(.system(size: chat.smallSize, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The name of the place under the last row.
    private static let end = "end"

    /// A message on its way to the agent: faded until the agent's conversation shows it.
    private func waiting(_ message: PendingMessage) -> some View {
        VStack(alignment: .trailing, spacing: chat.u(0.3)) {
            ForEach(message.attachments) { attachment in
                ChatPicture(image: attachment.image).opacity(message.error == nil ? 0.55 : 1)
            }
            if !message.text.isEmpty { UserBubble(text: message.text).opacity(message.error == nil ? 0.55 : 1) }
            if let error = message.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: chat.smallSize))
                    .foregroundStyle(SwiftUI.Color(theme.status.error))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// The kind of a row, for the room around it.
    private static func kind(_ row: ChatEntry) -> ChatMetrics.Row {
        switch row.kind {
        case .user: return .person
        case .image: return .picture
        case .command: return .command
        case .assistant: return .words
        case .tools: return .tools
        case .turnEnd: return .turnEnd
        }
    }

    /// When the person asked for the work the agent does now. Nil when the agent started
    /// by itself after its last turn ended, because then no row says when.
    private static func asked(_ rows: [ChatEntry], waiting: Bool) -> Date? {
        if waiting { return nil }
        for row in rows.reversed() {
            switch row.kind {
            case .turnEnd: return nil
            case .user, .image, .command: return row.time
            case .assistant, .tools: continue
            }
        }
        return nil
    }
}

/// The round button at the end of the message box. It sends when there is something to
/// send. While the agent works and the box is empty, it stops the agent.
struct SendButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let ready: Bool
    let working: Bool
    let send: () -> Void
    let stop: () -> Void

    var body: some View {
        let stops = working && !ready
        let size: CGFloat = chat.mac ? 26 : 32
        Button(action: stops ? stop : send) {
            ZStack {
                Circle().fill(stops ? SwiftUI.Color(theme.interface.textPrimary) : ready ? SwiftUI.Color(theme.interface.accent) : theme.wash(0.10, 0.08))
                Image(systemName: stops ? "stop.fill" : "arrow.up")
                    .font(.system(size: chat.u(stops ? 0.6 : 0.85), weight: .bold))
                    .foregroundStyle(SwiftUI.Color(stops ? theme.interface.content : ready ? theme.interface.accentText : theme.interface.textTertiary))
            }
            .frame(width: size, height: size)
            // A finger needs more room than the circle shows.
            .frame(width: chat.mac ? size : 44, height: chat.mac ? size : 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!ready && !working)
        .animation(.smooth(duration: 0.2), value: stops)
        .animation(.smooth(duration: 0.2), value: ready)
        .help(stops ? "Stop" : "Send")
        .accessibilityLabel(stops ? "Stop" : "Send")
    }
}

/// A small ring that fills as the agent's context fills.
struct ContextRing: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let percent: Int

    var body: some View {
        ZStack {
            Circle().stroke(theme.wash(0.14, 0.12), lineWidth: 1.6)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                .stroke(SwiftUI.Color(percent >= 95 ? theme.status.error : percent >= 80 ? theme.status.blocked : theme.interface.textSecondary), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.4), value: percent)
        }
        .frame(width: chat.u(0.85), height: chat.u(0.85))
        .accessibilityHidden(true)
    }
}

/// The line under the message box. At the left, what the person can change: the model and
/// the effort. At the right, what is only shown: the git branch and how full the context is.
struct ChatFooter<Trailing: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let status: AgentStatus
    /// Sends a slash command to the agent.
    let run: (String) -> Void
    /// A control after the facts, such as the phone's button that hides the keyboard.
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: chat.u(1.1)) {
            if let name = status.modelName {
                Menu {
                    ForEach(["fable", "opus", "sonnet", "haiku", "default"], id: \.self) { choice in
                        Button { run("/model \(choice)") } label: {
                            let title = choice.prefix(1).uppercased() + choice.dropFirst()
                            if name.lowercased().hasPrefix(choice) { Label(title, systemImage: "checkmark") } else { Text(title) }
                        }
                    }
                } label: {
                    label(name, symbol: "cpu", menu: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Change the model")
            }
            if let effort = status.effort {
                Menu {
                    ForEach(AgentStatus.efforts, id: \.self) { level in
                        Button { run("/effort \(level)") } label: {
                            if level == effort { Label(level, systemImage: "checkmark") } else { Text(level) }
                        }
                    }
                } label: {
                    label(chat.compact ? effort : "\(effort) effort", symbol: "gauge.with.dots.needle.50percent", menu: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Change the effort")
            }
            Spacer(minLength: 0)
            if let branch = status.branch {
                label(branch, symbol: "arrow.triangle.branch", menu: false)
                    .frame(maxWidth: chat.u(10), alignment: .trailing)
                    .help("The git branch the agent works on")
                    .accessibilityLabel("Branch \(branch)")
            }
            if let percent = status.contextPercent {
                HStack(spacing: chat.u(0.35)) {
                    ContextRing(percent: percent)
                    Text(chat.compact ? "\(percent)%" : "\(percent)% context").monospacedDigit().lineLimit(1)
                }
                .fixedSize()
                .help(status.contextTokens.map { "\($0.formatted()) of \(status.contextWindow.formatted()) tokens" } ?? "")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Context \(percent) percent full")
            }
            trailing
        }
        .font(.system(size: chat.smallSize))
        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        .tint(SwiftUI.Color(theme.interface.textSecondary))
        .frame(minHeight: chat.mac ? 22 : 30)
    }

    /// One entry of the line. An entry that opens a menu gets the small double arrow of a
    /// pop-up button.
    private func label(_ text: String, symbol: String, menu: Bool) -> some View {
        HStack(spacing: chat.u(0.3)) {
            Image(systemName: symbol)
                .font(.system(size: chat.u(0.75)))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Text(text).lineLimit(1).truncationMode(.middle)
            if menu {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: chat.u(0.55), weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
        }
        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        .contentShape(Rectangle())
    }
}
