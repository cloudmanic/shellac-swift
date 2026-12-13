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
    /// The width of the pane, which decides the margins of the conversation.
    @State private var width: CGFloat = 390
    /// This view's name at the conversation reader, which reads while any view shows it.
    @State private var watcher = UUID()
    /// True while the message box has the keyboard.
    @State private var composing = false

    /// The sizes of the chat for this pane.
    private var chat: ChatMetrics { ChatMetrics(theme: theme, mac: false, width: width) }

    var body: some View {
        let pid = model.claudeProcess(in: terminal)
        VStack(spacing: 0) {
            if pid == nil && feed.items.isEmpty {
                notAnAgent
            } else {
                ChatStream(items: feed.items, pending: pending, loading: feed.phase == .loading, working: terminal.agentState == .working)
                    .scrollDismissesKeyboard(.interactively)
                if terminal.agentState == .blocked { blockedBanner }
                composer
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
        .font(.system(size: theme.metrics.uiFontSize))
        .environment(\.chat, chat)
        .environment(\.toolPictures, { [feed] id in await feed.pictures(forTool: id) })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { follow(pid) }
        .task(id: terminal.currentDirectory) { await loadCommands() }
        .onChange(of: input.draft) { _, text in if text.hasSuffix("/") { Task { await loadCommands() } } }
        .onChange(of: composing) { _, on in
            if on {
                model.paneFocused(machineID: machineID, paneID: paneID)
                VolumeKeys.shared.take(watcher) { recall($0) }
            } else {
                VolumeKeys.shared.release(watcher)
            }
        }
        .onChange(of: pid) { old, new in
            follow(new)
            if old != nil, new == nil { agentEnded() }
        }
        .onChange(of: terminal.agentState) { _, state in feed.interval = state == .working ? 0.5 : 1.0 }
        .onChange(of: feed.items.count) { _, _ in settlePending() }
        .onChange(of: picked) { _, items in Task { await attach(items) } }
        .onDisappear {
            feed.stop(for: watcher)
            VolumeKeys.shared.release(watcher)
        }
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
        feed.start(for: watcher)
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
        .frame(maxWidth: chat.column)
        .background(SwiftUI.Color(theme.status.blocked).opacity(0.12), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius, style: .continuous))
        .padding(.horizontal, chat.margin)
        .padding(.bottom, 6)
    }

    /// The box the person types in: one rounded shape that holds the waiting pictures, the
    /// button that adds a picture, the text and the send button.
    private var composer: some View {
        let ready = !input.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !input.attachments.isEmpty
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: chat.u(0.3)) {
            if input.isOpen { SlashMenu(composer: input, pick: accept) }
            if let sendError {
                Label(sendError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: chat.smallSize))
                    .foregroundStyle(SwiftUI.Color(theme.status.error))
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                if !input.attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(input.attachments) { attachment in attachmentChip(attachment) }
                        }
                        .padding([.top, .horizontal], 12)
                        .padding(.bottom, 2)
                    }
                }
                HStack(alignment: .bottom, spacing: 0) {
                    PhotosPicker(selection: $picked, maxSelectionCount: 4, matching: .images) {
                        Image(systemName: "plus")
                            .font(.system(size: chat.u(1.1), weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .accessibilityLabel("Add a Picture")
                    MessageField(text: $input.draft, focused: $composing, placeholder: "Message Claude Code", size: chat.b, theme: theme,
                                 literal: input.draft.hasPrefix("/"), onSubmit: send, onPictures: attach)
                        .padding(.vertical, max(4, (44 - chat.lineHeight) / 2))
                    SendButton(ready: ready, working: terminal.agentState == .working, send: send) {
                        model.interruptAgent(machineID: machineID, paneID: paneID)
                    }
                }
            }
            .background(SwiftUI.Color(theme.interface.elevated), in: shape)
            .overlay(shape.strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
            if feed.status.modelName != nil || feed.status.branch != nil || composing {
                ChatFooter(status: feed.status, run: { run(command: $0) }) {
                    // The keyboard covers half of the conversation, and a phone's keyboard has
                    // no key that puts it away.
                    if composing {
                        Button { composing = false } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .font(.system(size: chat.u(0.95)))
                                .frame(width: 40, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Hide Keyboard")
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .frame(maxWidth: chat.column)
        .padding(.horizontal, chat.compact ? 12 : chat.margin)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(SwiftUI.Color(theme.interface.content))
    }

    /// One waiting picture, with a button to take it out again.
    private func attachmentChip(_ attachment: ChatAttachment) -> some View {
        Image(uiImage: attachment.image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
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

    /// Shows an older (`-1`) or newer (`1`) message the person sent, as the Up and Down
    /// arrows do in the agent's own terminal. With the command list open it moves the mark.
    private func recall(_ by: Int) {
        if input.isOpen {
            input.move(by)
            return
        }
        input.setHistory(fromConversation: feed.items.compactMap { item in
            switch item.kind {
            case .user(let text), .command(let text): return text
            default: return nil
            }
        })
        if input.recall(by, overDraft: true) { UISelectionFeedbackGenerator().selectionChanged() }
    }

    /// Adds pictures pasted from the clipboard to the message.
    private func attach(_ pictures: [UIImage]) {
        let made = pictures.compactMap { ChatAttachment.make(image: $0) }
        input.attachments.append(contentsOf: made)
        sendError = made.count == pictures.count ? nil : "A picture could not be read."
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
