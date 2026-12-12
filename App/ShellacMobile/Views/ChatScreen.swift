//
// ChatScreen.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import PhotosUI
import SwiftUI

/// The chat view of one pane: the agent's conversation as messages, with a box to answer in.
/// The agent still runs in its terminal; this is a second way to look at it, and the one that
/// fits a phone.
struct ChatScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let machineID: String
    let paneID: String
    let terminal: CoreTerminal
    @ObservedObject var feed: ChatFeed
    /// What is typed and attached. The app keeps it for the pane, so it is still there after
    /// the person looks at another tab or at the terminal.
    @ObservedObject var input: ChatComposer
    @State private var pending: [PendingMessage] = []
    @State private var sendError: String?
    @State private var picked: [PhotosPickerItem] = []
    @FocusState private var composing: Bool

    /// The widest the conversation gets, which keeps lines short on an iPad.
    private let column: CGFloat = 780

    var body: some View {
        let pid = model.claudeProcess(in: terminal)
        VStack(spacing: 0) {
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
        .task(id: terminal.currentDirectory) { await loadCommands() }
        .onChange(of: input.draft) { _, text in if text.hasSuffix("/") { Task { await loadCommands() } } }
        .onChange(of: composing) { _, on in if on { model.paneFocused(machineID: machineID, paneID: paneID) } }
        .onChange(of: pid) { old, new in
            follow(new)
            if old != nil, new == nil { agentEnded() }
        }
        .onChange(of: terminal.agentState) { _, state in feed.interval = state == .working ? 0.5 : 1.0 }
        .onChange(of: feed.items.count) { _, _ in settlePending() }
        .onChange(of: picked) { _, items in Task { await attach(items) } }
        .onDisappear { feed.stop() }
    }

    /// Shows the terminal after the agent has quit, such as after `/exit`. The message box
    /// would otherwise type into the shell. The agent is looked for again after a moment,
    /// because the terminal's program can be unknown for an instant.
    private func agentEnded() {
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let now = model.terminal(machineID: machineID, paneID: paneID), model.claudeProcess(in: now) == nil else { return }
            model.setChat(false, machineID: machineID, paneID: paneID)
        }
    }

    /// Reads the slash commands of the machine and folder the agent works in.
    private func loadCommands() async {
        await input.load(session: model.session(machineID), folder: terminal.currentDirectory)
    }

    /// Points the reader at the agent and starts it. With no agent it keeps what it has.
    private func follow(_ pid: Int?) {
        guard let pid else { return }
        feed.follow(pid: pid)
        feed.interval = terminal.agentState == .working ? 0.5 : 1.0
        feed.start()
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
                        ForEach(message.attachments) { attachment in
                            ChatPicture(image: attachment.image).opacity(message.error == nil ? 0.55 : 1)
                        }
                        if !message.text.isEmpty { UserBubble(text: message.text).opacity(message.error == nil ? 0.55 : 1) }
                        if let error = message.error {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: theme.metrics.uiFontSize - 2))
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
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
    }

    /// Shown when the agent asks a question that only its terminal can answer.
    private var blockedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(SwiftUI.Color(theme.status.blocked))
            Text(terminal.status?.msg.flatMap { $0.isEmpty ? nil : $0 } ?? "Claude Code is waiting for your answer.")
                .font(.system(size: theme.metrics.uiFontSize - 2))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Answer") { model.setChat(false, machineID: machineID, paneID: paneID) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: column)
        .background(SwiftUI.Color(theme.status.blocked).opacity(0.12), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    /// The box the person types in, with the pictures waiting to be sent above it.
    private var composer: some View {
        let ready = !input.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !input.attachments.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            if input.isOpen { SlashMenu(composer: input, pick: accept) }
            if let sendError {
                Label(sendError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: theme.metrics.uiFontSize - 2))
                    .foregroundStyle(SwiftUI.Color(theme.status.error))
            }
            if !input.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(input.attachments) { attachment in attachmentChip(attachment) }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $picked, maxSelectionCount: 4, matching: .images) {
                    Image(systemName: "photo").font(.system(size: 20)).frame(width: 34, height: 38)
                }
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .accessibilityLabel("Add a Picture")
                TextField("Message Claude Code", text: $input.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .focused($composing)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .autocorrectionDisabled(input.draft.hasPrefix("/"))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19).stroke(SwiftUI.Color(theme.interface.border)))
                if terminal.agentState == .working {
                    Button { model.interruptAgent(machineID: machineID, paneID: paneID) } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 32))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .accessibilityLabel("Stop")
                }
                // The keyboard covers half of the conversation, and a phone's keyboard has no
                // key that puts it away.
                if composing {
                    Button { composing = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 32, height: 32)
                            .background(SwiftUI.Color(theme.interface.elevated), in: Circle())
                            .overlay(Circle().stroke(SwiftUI.Color(theme.interface.border)))
                            .frame(height: 38)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .accessibilityLabel("Hide Keyboard")
                }
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
                .buttonStyle(.plain)
                .foregroundStyle(SwiftUI.Color(ready ? theme.interface.accent : theme.interface.textTertiary))
                .disabled(!ready)
                .accessibilityLabel("Send")
            }
            statusLine
        }
        .frame(maxWidth: column)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(SwiftUI.Color(theme.interface.content))
    }

    /// The line under the message box: the agent's model and effort, which open a menu to
    /// change them, then the git branch and how full the context is.
    @ViewBuilder private var statusLine: some View {
        let status = feed.status
        if status.modelName != nil || status.branch != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    if let name = status.modelName {
                        Menu {
                            ForEach(["fable", "opus", "sonnet", "haiku", "default"], id: \.self) { choice in
                                Button(choice.prefix(1).uppercased() + choice.dropFirst()) { run(command: "/model \(choice)") }
                            }
                        } label: {
                            statusLabel(name, symbol: "cpu", menu: true)
                        }
                    }
                    if let effort = status.effort {
                        Menu {
                            ForEach(AgentStatus.efforts, id: \.self) { level in
                                Button { run(command: "/effort \(level)") } label: {
                                    if level == effort { Label(level, systemImage: "checkmark") } else { Text(level) }
                                }
                            }
                        } label: {
                            statusLabel("\(effort) effort", symbol: "gauge.with.dots.needle.50percent", menu: true)
                        }
                    }
                    if let branch = status.branch {
                        statusLabel(branch, symbol: "arrow.triangle.branch", menu: false)
                    }
                    if let percent = status.contextPercent {
                        statusLabel("\(percent)% context", symbol: "circle.dotted", menu: false)
                            .foregroundStyle(SwiftUI.Color(percent >= 80 ? theme.status.blocked : theme.interface.textTertiary))
                    }
                }
                .padding(.horizontal, 4)
            }
            .font(.system(size: theme.metrics.uiFontSize - 4))
            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            .tint(SwiftUI.Color(theme.interface.textTertiary))
        }
    }

    /// One entry of the status line. An entry that opens a menu gets a small arrow.
    private func statusLabel(_ text: String, symbol: String, menu: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: theme.metrics.uiFontSize - 5))
            Text(text).lineLimit(1)
            if menu { Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)) }
        }
        .contentShape(Rectangle())
    }

    /// One waiting picture, with a button to take it out again.
    private func attachmentChip(_ attachment: ChatAttachment) -> some View {
        Image(uiImage: attachment.image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
            .overlay(alignment: .topTrailing) {
                Button { input.attachments.removeAll { $0.id == attachment.id } } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                }
                .offset(x: 7, y: -7)
                .accessibilityLabel("Remove Picture")
            }
    }

    /// Puts the pictures the person picked into the box.
    private func attach(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        var refused = 0
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let made = ChatAttachment.make(data: data) {
                input.attachments.append(made)
            } else {
                refused += 1
            }
        }
        sendError = refused == 0 ? nil : "A picture could not be read."
        picked = []
    }

    /// Shown when the terminal does not run an agent this view can read.
    private var notAnAgent: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Text("No conversation to show")
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            Text("The chat view works with Claude Code. Start it in this terminal, then come back.")
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
            Button("Show Terminal") { model.setChat(false, machineID: machineID, paneID: paneID) }
                .buttonStyle(.bordered)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Sends what is in the box. The message shows at once, faded, until the agent's own
    /// conversation shows it.
    private func send() {
        let text = input.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let pictures = input.attachments
        guard !text.isEmpty || !pictures.isEmpty else { return }
        input.draft = ""
        if !text.isEmpty { input.remember(text) }
        input.attachments = []
        sendError = nil
        if text.hasPrefix("/"), pictures.isEmpty {
            run(command: text)
            return
        }
        let waiting = pending.filter { $0.error == nil }.count
        let message = PendingMessage(text: text, attachments: pictures, showsAfter: personEntries + waiting)
        pending.append(message)
        Task {
            do {
                try await model.sendChat(text, attachments: pictures, machineID: machineID, paneID: paneID)
            } catch {
                if let index = pending.firstIndex(where: { $0.id == message.id }) { pending[index].error = "Not sent. \(Self.reason(error))" }
            }
        }
    }

    /// Sends a slash command. The agent does not record a command as a message, so no faded
    /// copy is shown. A command that opens a screen or asks a question in the terminal shows
    /// the terminal, because the person must answer there.
    private func run(command text: String) {
        let name = String(text.dropFirst().prefix { !$0.isWhitespace })
        let alone = text == "/" + name
        if name == "clear" { pending = [] }
        Task {
            do {
                try await model.sendChat(text, machineID: machineID, paneID: paneID)
                var screen = alone && input.command(named: name)?.opensScreen == true
                // A command can also ask a question in the terminal, which the list of known
                // commands cannot tell. The agent needs a moment to draw it.
                if !screen {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    screen = await model.agentShowsDialog(machineID: machineID, paneID: paneID)
                }
                if screen { model.setChat(false, machineID: machineID, paneID: paneID) }
            } catch {
                sendError = "Not sent. \(Self.reason(error))"
            }
        }
    }

    /// An error in words for the person.
    private static func reason(_ error: Error) -> String {
        (error as? RPCError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    /// Takes a row of the command list. A row that needs nothing more is sent. Other rows are
    /// put in the box for the person to finish. A name that was already typed in full is sent
    /// as it is.
    private func accept(_ row: ChatComposer.Suggestion) {
        let whole = row.fill.trimmingCharacters(in: .whitespaces)
        if row.runs || input.draft == whole {
            input.draft = whole
            send()
        } else {
            input.draft = row.fill
        }
    }

    /// How many messages from the person the conversation shows. A message with pictures
    /// counts once, though it is drawn as several entries.
    private var personEntries: Int {
        var count = 0
        var lastWasPerson = false
        for item in feed.items {
            switch item.kind {
            case .user, .image:
                if !lastWasPerson { count += 1 }
                lastWasPerson = true
            default:
                lastWasPerson = false
            }
        }
        return count
    }

    /// Drops the faded copies of messages that the conversation now shows. The agent rewrites
    /// a message that has pictures, so the copies are matched by count and not by their text.
    private func settlePending() {
        guard !pending.isEmpty else { return }
        let shown = personEntries
        pending.removeAll { $0.error == nil && shown > $0.showsAfter }
    }
}
