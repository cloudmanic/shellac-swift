//
// ChatView.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import HerdrKit
import SwiftUI
import UniformTypeIdentifiers

/// A picture waiting in the chat box to be sent.
struct ChatAttachment: Identifiable, Equatable {
    let id = UUID()
    /// The file name the picture gets on the agent's machine.
    var name: String
    var data: Data
    var image: NSImage

    /// The clipboard that Paste reads. A test points this at its own clipboard so that it
    /// does not replace what the person has copied.
    static var pasteboard: NSPasteboard = .general

    /// The largest picture that can be sent, which is the most Core takes in one file.
    static let sizeLimit = 8 * 1024 * 1024

    /// Two attachments are the same only when they are the same paste.
    static func == (a: ChatAttachment, b: ChatAttachment) -> Bool { a.id == b.id }

    /// Builds an attachment from picture bytes, or nil when the bytes are not a picture.
    static func make(data: Data, fileExtension: String) -> ChatAttachment? {
        guard let image = NSImage(data: data) else { return nil }
        let stamp = Int(Date().timeIntervalSince1970 * 1000) % 100_000_000
        return ChatAttachment(name: "image-\(stamp)-\(Int.random(in: 100...999)).\(fileExtension)", data: data, image: image)
    }

    /// The pictures on the clipboard: picture files copied in Finder, or a copied picture such
    /// as a screenshot. Empty when the clipboard holds text, so that text pastes as text.
    static func fromPasteboard(_ board: NSPasteboard = pasteboard) -> [ChatAttachment] {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.compactMap(fromFile)
        }
        guard board.string(forType: .string) == nil else { return [] }
        if let png = board.data(forType: .png) { return [make(data: png, fileExtension: "png")].compactMap { $0 } }
        if let tiff = board.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            return [make(data: png, fileExtension: "png")].compactMap { $0 }
        }
        return []
    }

    /// Reads a picture file. Files that are not pictures give nil.
    static func fromFile(_ url: URL) -> ChatAttachment? {
        let ext = url.pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "gif", "webp"].contains(ext), let data = try? Data(contentsOf: url) else { return nil }
        return make(data: data, fileExtension: ext)
    }
}

/// A message the person sent from the chat view that the agent's conversation does not show yet.
struct PendingMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var attachments: [ChatAttachment] = []
    /// How many of the person's entries the conversation must show before this one is in it.
    var showsAfter: Int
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
    /// What is typed and attached. The app keeps it for the pane, so it is still there after
    /// the person looks at another tab or at the terminal.
    @ObservedObject var input: ChatComposer
    @State private var pending: [PendingMessage] = []
    @State private var attachError: String?
    @State private var pasteMonitor: Any?
    @FocusState private var composing: Bool

    /// The widest the conversation gets. The full pane by default; a person can choose a
    /// narrow column in the middle, which keeps lines short in a wide pane.
    private var column: CGFloat { model.settings.chatFullWidth ? .infinity : 780 }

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
        .environment(\.openURL, OpenURLAction { url in
            model.openLink(url)
            return .handled
        })
        .onAppear { follow(pid); takeKeyboard(); watchPaste(); readCaret() }
        .task(id: terminal.currentDirectory) { await loadCommands() }
        .onChange(of: input.draft) { _, text in if text.hasSuffix("/") { Task { await loadCommands() } } }
        .onChange(of: composing) { _, on in if on { model.paneFocused(machineID: ref.machineID, paneID: paneID) } }
        .onDrop(of: [.fileURL, .image], isTargeted: nil, perform: drop)
        .onChange(of: pid) { old, new in
            follow(new)
            // The message box only shows once an agent is found, so it can come after the chat.
            if old == nil, new != nil { takeKeyboard() }
            if old != nil, new == nil { agentEnded() }
        }
        .onChange(of: terminal.agentState) { _, state in feed.interval = state == .working ? 0.5 : 1.0 }
        .onChange(of: feed.items.count) { _, _ in settlePending() }
        .onDisappear {
            feed.stop()
            if let pasteMonitor { NSEvent.removeMonitor(pasteMonitor) }
            pasteMonitor = nil
        }
    }

    /// Shows the terminal after the agent has quit, such as after `/exit`. The message box
    /// would otherwise type into the shell. The agent is looked for again after a moment,
    /// because the terminal's program can be unknown for an instant.
    private func agentEnded() {
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let now = model.terminal(machineID: ref.machineID, paneID: paneID), model.claudeProcess(in: now) == nil else { return }
            model.setChat(false, machineID: ref.machineID, paneID: paneID)
        }
    }

    /// Lets the composer read the caret of the message box, so a skill name can be completed
    /// in the middle of a message.
    private func readCaret() {
        input.caret = { [weak input] in
            let boxes = NSApp.windows.compactMap { $0.firstResponder as? NSTextView }
            guard let view = boxes.first(where: { $0.string == input?.draft }) else { return nil }
            let range = view.selectedRange()
            return range.length == 0 ? range.location : nil
        }
    }

    /// Reads the slash commands of the machine and folder the agent works in.
    private func loadCommands() async {
        await input.load(session: model.session(ref.machineID), folder: terminal.currentDirectory)
    }

    /// Points the reader at the agent and starts it. With no agent it keeps what it has.
    private func follow(_ pid: Int?) {
        guard let pid else { return }
        feed.follow(pid: pid)
        feed.interval = terminal.agentState == .working ? 0.5 : 1.0
        feed.start()
    }

    /// True when nothing the person chose holds the keyboard: it is with the window itself
    /// or with a terminal, and not in another text box.
    private var keyboardIsFree: Bool {
        guard let holder = NSApp.keyWindow?.firstResponder ?? NSApp.mainWindow?.firstResponder else { return true }
        return holder is NSWindow || holder is PaneTerminalView
    }

    /// Puts the keyboard in the message box when the chat comes on screen.
    private func takeKeyboard() {
        composing = true
        for wait in [0.1, 0.35, 0.8, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                // The box cannot take the keyboard before it is in the window, and a long
                // conversation takes a while to lay out, so the request is made again. It
                // stops as soon as the person has put the keyboard somewhere else.
                if !composing, model.isChat(machineID: ref.machineID, paneID: paneID), model.isCurrentPane(machineID: ref.machineID, paneID: paneID), keyboardIsFree { composing = true }
                // A text box that gets the keyboard selects all of its text. With a kept draft, the
                // next key would then replace the draft, so the caret is put at its end.
                guard !input.draft.isEmpty else { return }
                let boxes = NSApp.windows.compactMap { $0.firstResponder as? NSTextView }
                guard let view = boxes.first(where: { $0.string == input.draft }), view.selectedRange().length == view.string.utf16.count else { return }
                view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
            }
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
                        ForEach(message.attachments) { attachment in
                            ChatPicture(image: attachment.image).opacity(message.error == nil ? 0.55 : 1)
                        }
                        if !message.text.isEmpty { UserBubble(text: message.text).opacity(message.error == nil ? 0.55 : 1) }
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

    /// The box the person types in, with the pictures waiting to be sent above it. Return
    /// sends; Option-Return starts a new line.
    private var composer: some View {
        let ready = !input.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !input.attachments.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            if let attachError {
                Label(attachError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: theme.metrics.uiFontSize - 1))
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
                TextField("Message Claude Code", text: $input.draft, axis: .vertical)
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
            .overlay(alignment: .topLeading) {
                if input.isOpen {
                    SlashMenu(composer: input, pick: accept)
                        .frame(maxWidth: 560)
                        .offset(y: -(SlashMenu.height(rows: input.suggestions.count) + 8))
                }
            }
            statusLine
        }
        .frame(maxWidth: column)
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
    }

    /// The line under the message box: the agent's model and effort, which open a menu to
    /// change them, then the git branch and how full the context is.
    @ViewBuilder private var statusLine: some View {
        let status = feed.status
        if status.modelName != nil || status.branch != nil {
            HStack(spacing: 14) {
                if let name = status.modelName {
                    Menu {
                        ForEach(["fable", "opus", "sonnet", "haiku", "default"], id: \.self) { choice in
                            Button(choice.prefix(1).uppercased() + choice.dropFirst()) { run(command: "/model \(choice)") }
                        }
                    } label: {
                        statusLabel(name, symbol: "cpu", menu: true)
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
                            Button { run(command: "/effort \(level)") } label: {
                                if level == effort { Label(level, systemImage: "checkmark") } else { Text(level) }
                            }
                        }
                    } label: {
                        statusLabel("\(effort) effort", symbol: "gauge.with.dots.needle.50percent", menu: true)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Change the effort")
                }
                if let branch = status.branch {
                    statusLabel(branch, symbol: "arrow.triangle.branch", menu: false)
                        .help("The git branch the agent works on")
                }
                if let percent = status.contextPercent, let tokens = status.contextTokens {
                    statusLabel("\(percent)% context", symbol: "circle.dotted", menu: false)
                        .foregroundStyle(SwiftUI.Color(percent >= 80 ? theme.status.blocked : theme.interface.textTertiary))
                        .help("\(tokens.formatted()) of \(status.contextWindow.formatted()) tokens")
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: theme.metrics.uiFontSize - 2))
            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            .padding(.horizontal, 4)
        }
    }

    /// One entry of the status line. An entry that opens a menu gets a small arrow.
    private func statusLabel(_ text: String, symbol: String, menu: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: theme.metrics.uiFontSize - 3))
            Text(text).lineLimit(1)
            if menu { Image(systemName: "chevron.down").font(.system(size: 7, weight: .semibold)) }
        }
        .contentShape(Rectangle())
    }

    /// One waiting picture, with a button to take it out again.
    private func attachmentChip(_ attachment: ChatAttachment) -> some View {
        Image(nsImage: attachment.image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 2))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 2).stroke(SwiftUI.Color(theme.interface.border)))
            .contentShape(Rectangle())
            .onTapGesture { model.preview(attachment.image, name: attachment.name) }
            .help("Click to see it larger")
            .overlay(alignment: .topTrailing) {
                Button {
                    input.attachments.removeAll { $0.id == attachment.id }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.65))
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .help("Remove Picture")
            }
            .accessibilityLabel("Picture to send")
    }

    /// Adds pictures to the chat box, and says so when one is too large to send.
    private func attach(_ found: [ChatAttachment]) {
        let fits = found.filter { $0.data.count <= ChatAttachment.sizeLimit }
        attachError = fits.count < found.count ? "A picture larger than 8 MB cannot be sent." : nil
        input.attachments.append(contentsOf: fits)
        composing = true
    }

    /// Catches keys while this chat box has the keyboard: the keys of the command list, the
    /// arrows that go through sent messages, and
    /// Paste when the clipboard holds a picture. A text box pastes only text, so without this
    /// a pasted picture would do nothing.
    private func watchPaste() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Keys for the file panel's search box and file viewer are not the chat's keys.
            guard let window = event.window, window.firstResponder is NSText, window.attachedSheet == nil,
                  !(window.firstResponder is CodeTextView), !model.files.searchHasKeyboard,
                  model.isCurrentPane(machineID: ref.machineID, paneID: paneID),
                  model.isChat(machineID: ref.machineID, paneID: paneID) else { return event }
            if menuKey(event) { return nil }
            guard event.charactersIgnoringModifiers == "v",
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return event }
            let found = ChatAttachment.fromPasteboard()
            guard !found.isEmpty else { return event }
            attach(found)
            return nil
        }
    }

    /// Takes pictures dropped on the chat.
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        var taken = false
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            taken = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, let attachment = ChatAttachment.fromFile(url) else { return }
                DispatchQueue.main.async { attach([attachment]) }
            }
        }
        return taken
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
        let text = input.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let pictures = input.attachments
        guard !text.isEmpty || !pictures.isEmpty else { return }
        input.draft = ""
        if !text.isEmpty { input.remember(text) }
        input.attachments = []
        attachError = nil
        if text.hasPrefix("/"), pictures.isEmpty {
            run(command: text)
            return
        }
        let waiting = pending.filter { $0.error == nil }.count
        let message = PendingMessage(text: text, attachments: pictures, showsAfter: personEntries + waiting)
        pending.append(message)
        Task {
            do {
                try await model.sendChat(text, attachments: pictures, machineID: ref.machineID, paneID: paneID)
            } catch {
                let reason = (error as? RPCError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
                if let index = pending.firstIndex(where: { $0.id == message.id }) { pending[index].error = "Not sent. \(reason)" }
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
                try await model.sendChat(text, machineID: ref.machineID, paneID: paneID)
                var screen = alone && input.command(named: name)?.opensScreen == true
                // A command can also ask a question in the terminal, which the list of known
                // commands cannot tell. The agent needs a moment to draw it.
                if !screen {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    screen = await model.agentShowsDialog(machineID: ref.machineID, paneID: paneID)
                }
                if screen { model.setChat(false, machineID: ref.machineID, paneID: paneID) }
            } catch {
                let reason = (error as? RPCError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
                attachError = "Not sent. \(reason)"
            }
        }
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
            fill(row.fill, caret: row.caret)
        }
    }

    /// Puts text in the box with the caret at `caret`, or after the text. The text view keeps
    /// its old caret place when the text is set from code, so the caret is moved once the view
    /// has the new text.
    private func fill(_ text: String, caret: Int? = nil) {
        input.draft = text
        DispatchQueue.main.async {
            guard let view = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            view.setSelectedRange(NSRange(location: min(caret ?? .max, view.string.utf16.count), length: 0))
        }
    }

    /// Handles the keys of the command list while it is open: the arrows move the mark, Tab
    /// completes the name, Return takes the row, Escape closes the list. Returns true when the
    /// key was used.
    private func menuKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        guard input.isOpen else { return historyKey(event) }
        switch event.keyCode {
        case 126: input.move(-1)
        case 125: input.move(1)
        case 48: if let row = input.current { fill(row.runs && !row.fill.contains(" ") ? row.fill + " " : row.fill, caret: row.caret) }
        case 36, 76: if let row = input.current { accept(row) }
        case 53: input.dismiss()
        default: return false
        }
        return true
    }

    /// Handles the Up and Down arrows when the command list is closed: they go through the
    /// messages the person sent, as in the agent's own terminal. Returns true when the key
    /// was used.
    private func historyKey(_ event: NSEvent) -> Bool {
        guard event.keyCode == 126 || event.keyCode == 125 else { return false }
        input.setHistory(fromConversation: feed.items.compactMap { item in
            switch item.kind {
            case .user(let text), .command(let text): return text
            default: return nil
            }
        })
        guard input.recall(event.keyCode == 126 ? -1 : 1) else { return false }
        fill(input.draft)
        return true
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

/// One entry of the conversation.
struct ChatRow: View {
    @Environment(\.theme) private var theme
    let item: ChatItem

    var body: some View {
        switch item.kind {
        case .user(let text):
            UserBubble(text: text).frame(maxWidth: .infinity, alignment: .trailing)
        case .image(let picture):
            if let image = ChatPicture.decoded(picture) {
                ChatPicture(image: image).frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                UserBubble(text: "[Image]").frame(maxWidth: .infinity, alignment: .trailing)
            }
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

/// A picture the person sent. A click opens it at full size.
struct ChatPicture: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let image: NSImage

    /// Decoded pictures, kept so that scrolling does not decode the same bytes again.
    private static let cache = NSCache<NSString, NSImage>()

    /// The picture for a conversation entry, or nil when its bytes are not a picture.
    static func decoded(_ picture: ChatImage) -> NSImage? {
        if let hit = cache.object(forKey: picture.id as NSString) { return hit }
        guard let image = NSImage(data: picture.data) else { return nil }
        cache.setObject(image, forKey: picture.id as NSString)
        return image
    }

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: 340, maxHeight: 260, alignment: .trailing)
            .clipShape(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
            .onTapGesture(perform: open)
            .help("Click to see it larger")
            .accessibilityLabel("Picture")
    }

    /// Shows the picture large, over the window.
    private func open() { model.preview(image) }
}

/// Something the person said.
struct UserBubble: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        RichText(text: MarkdownText.plain(text), size: theme.metrics.uiFontSize)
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
                    ForEach(call.images, id: \.id) { picture in
                        if let image = ChatPicture.decoded(picture) { ChatPicture(image: image) }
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
        !call.detail.isEmpty || !(call.removed ?? "").isEmpty || !(call.added ?? "").isEmpty || !(call.result ?? "").isEmpty || !call.images.isEmpty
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
    case table(MarkdownTable)
}

/// Shows an agent's answer. Agents write Markdown; this draws the parts that matter in a
/// chat: paragraphs with bold, italics, links and inline code, headings, lists, tables and
/// code blocks.
struct MarkdownText: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Self.blocks(of: text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let body):
                    RichText(text: Self.inline(body), size: theme.metrics.uiFontSize)
                case .heading(let title, let level):
                    RichText(text: Self.inline(title), size: theme.metrics.uiFontSize + (level == 1 ? 5 : level == 2 ? 3 : 1), weight: .semibold)
                        .padding(.top, 3)
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code).font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced)).padding(10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SwiftUI.Color(theme.interface.textPrimary).opacity(0.05), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
                case .table(let table):
                    TableBlock(table: table)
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
        let lines = text.components(separatedBy: "\n")
        var skip = 0
        for (index, raw) in lines.enumerated() {
            // The lines of a table were all read when its first line was met.
            if skip > 0 { skip -= 1; continue }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if code == nil, let found = MarkdownTable.read(lines, at: index) {
                flush()
                blocks.append(.table(found.table))
                skip = found.count - 1
            } else if trimmed.hasPrefix("```") {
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

    /// Reads the marks inside a line: bold, italics, inline code and links. A web address
    /// written out in plain text becomes a link too, because agents rarely mark them up.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        return linked((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }

    /// Text exactly as written, with its web addresses made into links.
    static func plain(_ text: String) -> AttributedString {
        linked(AttributedString(text))
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Makes each web address in the text a link, unless it already is one.
    private static func linked(_ input: AttributedString) -> AttributedString {
        var output = input
        let string = String(input.characters)
        guard let detector = linkDetector, string.contains("://") || string.contains("www.") else { return output }
        for match in detector.matches(in: string, range: NSRange(string.startIndex..., in: string)) {
            guard let url = match.url, url.scheme == "http" || url.scheme == "https",
                  let range = Range(match.range, in: string),
                  let low = AttributedString.Index(range.lowerBound, within: output),
                  let high = AttributedString.Index(range.upperBound, within: output) else { continue }
            if output[low..<high].link == nil { output[low..<high].link = url }
        }
        return output
    }
}

/// A table from an agent's answer. Columns are as wide as their text needs, and long cells
/// wrap when the chat is narrow. Only thin lines between rows, so the words stay in front.
struct TableBlock: View {
    @Environment(\.theme) private var theme
    let table: MarkdownTable

    var body: some View {
        TableLayout(columns: table.header.count) {
            ForEach(Array(table.header.enumerated()), id: \.offset) { column, title in
                cell(title, column: column)
                    .font(.system(size: theme.metrics.uiFontSize - 1.5, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .background(SwiftUI.Color(theme.interface.textPrimary).opacity(0.05))
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                    cell(text, column: column)
                        .font(.system(size: theme.metrics.uiFontSize))
                        // Each cell draws its part of the line above its row.
                        .overlay(alignment: .top) { Rectangle().fill(SwiftUI.Color(theme.interface.border)).frame(height: 1) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
        .padding(.vertical, 2)
    }

    /// One cell, with its inline marks read and its text on the side its column asks for.
    /// It fills the room the table gives it, so shades and lines join from cell to cell.
    private func cell(_ text: String, column: Int) -> some View {
        let alignment = column < table.alignments.count ? table.alignments[column] : .leading
        return Text(MarkdownText.inline(text))
            .multilineTextAlignment(alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment == .center ? .top : alignment == .trailing ? .topTrailing : .topLeading)
    }
}

/// Places a table's cells, given row by row. A column is as wide as its longest cell when
/// there is room. When there is not, short columns keep their width and the long ones
/// share what is left and wrap, so a column of numbers never takes room from sentences.
struct TableLayout: Layout {
    let columns: Int

    /// The width of each column for the room there is.
    static func widths(natural: [CGFloat], available: CGFloat?) -> [CGFloat] {
        let total = natural.reduce(0, +)
        guard let available, total > available else { return natural }
        var widths = natural
        var open = Set(natural.indices)
        var room = available
        // A column narrower than an even share keeps its width; the share then grows for the rest.
        while let share = open.isEmpty ? nil : room / CGFloat(open.count), let fits = Optional(open.filter({ natural[$0] <= share })), !fits.isEmpty {
            for column in fits { open.remove(column); room -= natural[column] }
        }
        let wanted = open.reduce(0) { $0 + natural[$1] }
        for column in open { widths[column] = max(0, room) * natural[column] / wanted }
        return widths
    }

    /// The column widths and row heights for a proposed width.
    private func measure(_ subviews: Subviews, width: CGFloat?) -> (widths: [CGFloat], heights: [CGFloat]) {
        guard columns > 0 else { return ([], []) }
        var natural = Array(repeating: CGFloat(0), count: columns)
        for (index, cell) in subviews.enumerated() {
            natural[index % columns] = max(natural[index % columns], ceil(cell.sizeThatFits(.unspecified).width))
        }
        let widths = Self.widths(natural: natural, available: width)
        var heights = Array(repeating: CGFloat(0), count: (subviews.count + columns - 1) / columns)
        for (index, cell) in subviews.enumerated() {
            let height = cell.sizeThatFits(ProposedViewSize(width: widths[index % columns], height: nil)).height
            heights[index / columns] = max(heights[index / columns], ceil(height))
        }
        return (widths, heights)
    }

    /// The table's size: the sum of its columns and rows.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let measured = measure(subviews, width: proposal.width)
        return CGSize(width: measured.widths.reduce(0, +), height: measured.heights.reduce(0, +))
    }

    /// Puts each cell in its column and row, sized to fill both.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let measured = measure(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in measured.heights.enumerated() {
            var x = bounds.minX
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: measured.widths[column], height: height))
                x += measured.widths[column]
            }
            y += height
        }
    }
}

/// Text that can be selected and whose links act like links: the hand pointer shows over a
/// link and one click opens it. SwiftUI's own selectable text keeps the text pointer over
/// links, so this uses the Mac's text view.
struct RichText: NSViewRepresentable {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    let text: AttributedString
    let size: Double
    var weight: NSFont.Weight = .regular

    /// Passes link clicks to the app.
    final class Coordinator: NSObject, NSTextViewDelegate {
        var open: (URL) -> Void = { _ in }

        /// Opens a clicked link through the app, and tells the text view not to open it again.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)) { open(url) }
            return true
        }
    }

    /// A text view that takes no more room than its text.
    final class View: NSTextView {
        /// Scrolling over a message scrolls the conversation, not the message.
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Builds the text view: read-only, selectable, with no background or margins of its own.
    func makeNSView(context: Context) -> View {
        let view = View(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isRichText = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    /// Puts the text in the view when it, or the theme, changed.
    func updateNSView(_ view: View, context: Context) {
        context.coordinator.open = { openURL($0) }
        view.linkTextAttributes = [.foregroundColor: NSColor(SwiftUI.Color(theme.interface.accent)), .cursor: NSCursor.pointingHand]
        let styled = styledText()
        if view.attributedString() != styled { view.textStorage?.setAttributedString(styled) }
    }

    /// The room the text needs at the width SwiftUI offers.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: View, context: Context) -> CGSize? {
        let offered = proposal.width ?? .infinity
        let width = offered.isFinite && offered > 0 ? offered : 10_000
        // The text is measured by itself. The text view reports the width it was last given,
        // which would make a short message as wide as its pane.
        let used = view.attributedString().boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: min(width, ceil(used.width) + 1), height: ceil(used.height))
    }

    /// The text with the fonts and colors of the theme. Bold, italics and inline code come
    /// from the marks Markdown left on each run of the text.
    private func styledText() -> NSAttributedString {
        let out = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let color = NSColor(SwiftUI.Color(theme.interface.textPrimary))
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            var font = intent.contains(.code)
                ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: weight)
                : NSFont.systemFont(ofSize: size, weight: intent.contains(.stronglyEmphasized) ? .semibold : weight)
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link }
            out.append(NSAttributedString(string: String(text[run.range].characters), attributes: attributes))
        }
        return out
    }
}
