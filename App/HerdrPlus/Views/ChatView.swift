//
// ChatView.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import HerdrKit
import SwiftUI

/// A message the person sent from the chat view that the agent's conversation does not show yet.
struct PendingMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var error: String?
}

/// The chat view of one pane: the agent's conversation as messages, with a box to answer in.
/// The agent still runs in its terminal; this is a second way to look at it.
struct ChatPaneView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let paneID: String
    let terminal: CoreTerminal
    @ObservedObject var feed: ChatFeed
    @State private var draft = ""
    @State private var pending: [PendingMessage] = []
    @FocusState private var composing: Bool

    /// The widest the conversation gets, so lines stay easy to read in a wide pane.
    private let column: CGFloat = 780

    var body: some View {
        let pid = model.claudeProcess(in: terminal)
        VStack(spacing: 0) {
            header
            Divider().overlay(SwiftUI.Color(theme.interface.divider))
            if pid == nil && feed.items.isEmpty {
                notAnAgent
            } else {
                conversation
                if terminal.agentState == .blocked { blockedBanner }
                composer
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
        .font(.system(size: theme.metrics.uiFontSize))
        .onAppear { follow(pid) }
        .onChange(of: pid) { _, new in follow(new) }
        .onChange(of: terminal.agentState) { _, state in feed.interval = state == .working ? 0.5 : 1.0 }
        .onChange(of: feed.items.count) { _, _ in settlePending() }
        .onDisappear { feed.stop() }
    }

    /// Points the reader at the agent and starts it. With no agent it keeps what it has.
    private func follow(_ pid: Int?) {
        guard let pid else { return }
        feed.follow(pid: pid)
        feed.interval = terminal.agentState == .working ? 0.5 : 1.0
        feed.start()
        composing = true
    }

    /// The bar over the conversation: what this is, its state, and the way back.
    private var header: some View {
        HStack(spacing: 8) {
            StatusDot(state: terminal.agentState, size: 7)
            Text("Claude Code").fontWeight(.medium)
            Text(stateWord).foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            Spacer()
            Button {
                model.setChat(false, machineID: ref.machineID, paneID: paneID)
            } label: {
                Label("Terminal", systemImage: "terminal")
            }
            .buttonStyle(.borderless)
            .help("Show Terminal  ⌘/")
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
    }

    /// The agent's state in a word a person would use.
    private var stateWord: String {
        switch terminal.agentState {
        case .working: return "Working"
        case .blocked: return "Needs you"
        case .done: return "Done"
        case .error: return "Error"
        default: return "Idle"
        }
    }

    /// The messages, kept at the bottom as new ones arrive.
    private var conversation: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if feed.phase == .loading {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the conversation…") }
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                } else if feed.items.isEmpty && pending.isEmpty {
                    Text("No messages yet. Type below to start.")
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                }
                ForEach(feed.items) { item in ChatRow(item: item) }
                ForEach(pending) { message in
                    VStack(alignment: .trailing, spacing: 4) {
                        UserBubble(text: message.text).opacity(message.error == nil ? 0.55 : 1)
                        if let error = message.error {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: theme.metrics.uiFontSize - 1))
                                .foregroundStyle(SwiftUI.Color(theme.status.error))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if terminal.agentState == .working {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Working…") }
                        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                }
            }
            .frame(maxWidth: column, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
    }

    /// Shown when the agent asks a question that only its terminal can answer.
    private var blockedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(SwiftUI.Color(theme.status.blocked))
            Text(terminal.status?.msg.flatMap { $0.isEmpty ? nil : $0 } ?? "Claude Code is waiting for your answer.")
                .lineLimit(2)
            Spacer()
            Button("Answer in Terminal") { model.setChat(false, machineID: ref.machineID, paneID: paneID) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: column)
        .background(SwiftUI.Color(theme.status.blocked).opacity(0.12), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    /// The box the person types in. Return sends; Option-Return starts a new line.
    private var composer: some View {
        let ready = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Message Claude Code", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...10)
                .focused($composing)
                .onSubmit(send)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
            if terminal.agentState == .working {
                Button {
                    model.interruptAgent(machineID: ref.machineID, paneID: paneID)
                } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .help("Stop")
            }
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 24))
            }
            .buttonStyle(.plain)
            .foregroundStyle(SwiftUI.Color(ready ? theme.interface.accent : theme.interface.textTertiary))
            .disabled(!ready)
            .help("Send")
        }
        .frame(maxWidth: column)
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
    }

    /// Shown when the terminal does not run an agent this view can read.
    private var notAnAgent: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Text("No conversation to show")
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            Text("The chat view works with Claude Code. Start it in this terminal, then come back.")
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
            Button("Show Terminal") { model.setChat(false, machineID: ref.machineID, paneID: paneID) }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Sends what is in the box. The message shows at once, faded, until the agent's own
    /// conversation shows it.
    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        let message = PendingMessage(text: text)
        pending.append(message)
        Task {
            do {
                try await model.sendChat(text, machineID: ref.machineID, paneID: paneID)
            } catch {
                let reason = (error as? RPCError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
                if let index = pending.firstIndex(where: { $0.id == message.id }) { pending[index].error = "Not sent. \(reason)" }
            }
        }
    }

    /// Drops the faded copies of messages that the conversation now shows.
    private func settlePending() {
        guard !pending.isEmpty else { return }
        let recent = feed.items.suffix(12).compactMap { item -> String? in
            if case .user(let text) = item.kind { return text }
            return nil
        }
        pending.removeAll { message in message.error == nil && recent.contains(message.text) }
    }
}

/// One entry of the conversation.
struct ChatRow: View {
    @Environment(\.theme) private var theme
    let item: ChatItem

    var body: some View {
        switch item.kind {
        case .user(let text):
            UserBubble(text: text).frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant(let text):
            MarkdownText(text: text).frame(maxWidth: .infinity, alignment: .leading)
        case .command(let line):
            Text(line)
                .font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(SwiftUI.Color(theme.interface.hover), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
        case .tool(let call):
            ToolCard(call: call)
        }
    }
}

/// Something the person said.
struct UserBubble: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        Text(text)
            .textSelection(.enabled)
            .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(SwiftUI.Color(theme.interface.selection), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius + 4))
            .padding(.leading, 60)
    }
}

/// A tool the agent used: one line that opens to show the input and what came back.
struct ToolCard: View {
    @Environment(\.theme) private var theme
    let call: ToolCall
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                    .foregroundStyle(SwiftUI.Color(call.failed ? theme.status.error : theme.interface.textSecondary))
                Text(call.name).fontWeight(.medium)
                Text(call.summary)
                    .font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if !call.finished { ProgressView().controlSize(.mini) }
                if hasBody {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
            .onTapGesture { if hasBody { withAnimation(.easeOut(duration: 0.12)) { open.toggle() } } }
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    if !call.detail.isEmpty { codeBlock(call.detail) }
                    if let removed = call.removed, !removed.isEmpty { codeBlock(removed, tint: theme.status.error, mark: "−") }
                    if let added = call.added, !added.isEmpty { codeBlock(added, tint: theme.status.done, mark: "+") }
                    if let result = call.result, !result.isEmpty {
                        ScrollView { codeBlock(result, tint: call.failed ? theme.status.error : nil) }.frame(maxHeight: 260)
                    }
                }
                .padding([.horizontal, .bottom], 10)
            }
        }
        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
        .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(call.name) \(call.summary)")
    }

    /// True when there is more to show than the one line.
    private var hasBody: Bool {
        !call.detail.isEmpty || !(call.removed ?? "").isEmpty || !(call.added ?? "").isEmpty || !(call.result ?? "").isEmpty
    }

    /// A picture for the kind of tool.
    private var icon: String {
        if call.failed { return "exclamationmark.triangle" }
        switch call.name {
        case "Bash": return "terminal"
        case "Read": return "doc.text"
        case "Write", "Edit": return "pencil"
        case "Grep", "Glob": return "magnifyingglass"
        case "Agent": return "person.2"
        case "WebFetch", "WebSearch": return "globe"
        case "Plan": return "checklist"
        default: return "wrench.and.screwdriver"
        }
    }

    /// Text in the terminal's font, with an optional color wash for removed and added text.
    private func codeBlock(_ text: String, tint: HexColor? = nil, mark: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if let mark, let tint { Text(mark).foregroundStyle(SwiftUI.Color(tint)) }
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced))
        .padding(8)
        .background(SwiftUI.Color(tint ?? theme.interface.textPrimary).opacity(tint == nil ? 0.05 : 0.12), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
    }
}

/// One block of an agent's answer.
enum MarkdownBlock: Equatable {
    case paragraph(String)
    case heading(String, level: Int)
    case code(String)
}

/// Shows an agent's answer. Agents write Markdown; this draws the parts that matter in a
/// chat: paragraphs with bold, italics, links and inline code, headings, lists and code blocks.
struct MarkdownText: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Self.blocks(of: text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let body):
                    Text(Self.inline(body)).lineSpacing(3)
                case .heading(let title, let level):
                    Text(Self.inline(title))
                        .font(.system(size: theme.metrics.uiFontSize + (level == 1 ? 5 : level == 2 ? 3 : 1), weight: .semibold))
                        .padding(.top, 3)
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code).font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced)).padding(10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SwiftUI.Color(theme.interface.textPrimary).opacity(0.05), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
                }
            }
        }
        .textSelection(.enabled)
        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
    }

    /// Splits an answer into paragraphs, headings and code blocks.
    static func blocks(of text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?
        /// Ends the paragraph being collected.
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for raw in text.components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
            } else if code != nil {
                code?.append(raw)
            } else if trimmed.isEmpty {
                flush()
            } else if trimmed.hasPrefix("#"), let space = trimmed.firstIndex(of: " "), trimmed[..<space].allSatisfy({ $0 == "#" }) {
                flush()
                blocks.append(.heading(String(trimmed[trimmed.index(after: space)...]), level: trimmed[..<space].count))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                // A list item keeps its indent, and gets a real bullet.
                let indent = String(raw.prefix { $0 == " " })
                paragraph.append(indent + "•  " + trimmed.dropFirst(2))
            } else {
                paragraph.append(raw)
            }
        }
        // An answer that is still being written can end inside a code block.
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    /// Reads the marks inside a line: bold, italics, inline code and links.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
