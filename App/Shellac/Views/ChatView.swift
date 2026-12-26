//
// ChatView.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import ShellacKit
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
    /// The width of the pane, which decides the margins of the conversation.
    @State private var width: CGFloat = 700
    /// This view's name at the conversation reader, which reads while any view shows it.
    @State private var watcher = UUID()
    @FocusState private var composing: Bool

    /// The sizes of the chat for this pane. The conversation is a column in the middle
    /// unless the person chose the full width.
    private var chat: ChatMetrics { ChatMetrics(theme: theme, mac: true, width: width, fullWidth: model.settings.chatFullWidth) }

    var body: some View {
        let pid = model.claudeProcess(in: terminal)
        VStack(spacing: 0) {
            if pid == nil && feed.items.isEmpty {
                notAnAgent
            } else {
                ChatStream(items: feed.items, pending: pending, loading: feed.phase == .loading, working: terminal.agentState == .working)
                if terminal.agentState == .blocked { blockedBanner }
                if !terminal.offeredButtons.isEmpty {
                    AgentButtonRow(buttons: terminal.offeredButtons) { post($0) }
                        .frame(maxWidth: chat.column)
                        .padding(.horizontal, chat.margin)
                        .padding(.vertical, 8)
                }
                composer
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
        .font(.system(size: theme.metrics.uiFontSize))
        .environment(\.chat, chat)
        .environment(\.toolPictures, { [feed] id in await feed.pictures(forTool: id) })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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
            feed.stop(for: watcher)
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
        feed.start(for: watcher)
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
        .frame(maxWidth: chat.column)
        .background(SwiftUI.Color(theme.status.blocked).opacity(0.12), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius, style: .continuous))
        .padding(.horizontal, chat.margin)
        .padding(.bottom, 8)
    }

    /// The box the person types in: one rounded shape that holds the waiting pictures, the
    /// button that adds a picture, the text and the send button. Return sends; Option-Return
    /// starts a new line.
    private var composer: some View {
        let ready = !input.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !input.attachments.isEmpty
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: chat.u(0.4)) {
            if let attachError {
                Label(attachError, systemImage: "exclamationmark.triangle.fill")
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
                        .padding([.top, .horizontal], 10)
                        .padding(.bottom, 2)
                    }
                }
                HStack(alignment: .bottom, spacing: 0) {
                    Button(action: pickPictures) {
                        Image(systemName: "plus")
                            .font(.system(size: chat.u(0.95), weight: .medium))
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .help("Add a Picture")
                    TextField("Message Claude Code", text: $input.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: chat.b))
                        .lineLimit(1...10)
                        .focused($composing)
                        .onSubmit(send)
                        .padding(.vertical, (36 - chat.lineHeight) / 2)
                    SendButton(ready: ready, working: terminal.agentState == .working, send: send) {
                        model.interruptAgent(machineID: ref.machineID, paneID: paneID)
                    }
                    .padding(5)
                }
            }
            .background(SwiftUI.Color(theme.interface.elevated), in: shape)
            .overlay(shape.strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
            .overlay(alignment: .topLeading) {
                if input.isOpen {
                    SlashMenu(composer: input, pick: accept)
                        .frame(maxWidth: 560)
                        .offset(y: -(SlashMenu.height(rows: input.suggestions.count) + 8))
                }
            }
            if feed.status.modelName != nil || feed.status.branch != nil {
                ChatFooter(status: feed.status, run: { run(command: $0) }) { EmptyView() }
                    .padding(.horizontal, 10)
            }
        }
        .frame(maxWidth: chat.column)
        .padding(.horizontal, chat.margin)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    /// Lets the person choose picture files to send.
    private func pickPictures() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        panel.begin { answer in
            guard answer == .OK else { return }
            attach(panel.urls.compactMap(ChatAttachment.fromFile))
        }
    }

    /// One waiting picture, with a button to take it out again.
    private func attachmentChip(_ attachment: ChatAttachment) -> some View {
        Image(nsImage: attachment.image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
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
                  !(window.firstResponder is CodeTextView), !model.files.searchHasKeyboard, !model.gitPanel.messageHasKeyboard,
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

    /// Sends what is in the box.
    private func send() {
        let text = input.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let pictures = input.attachments
        guard !text.isEmpty || !pictures.isEmpty else { return }
        input.draft = ""
        if !text.isEmpty { input.remember(text) }
        input.attachments = []
        post(text, pictures: pictures)
    }

    /// Sends a message, from the box or from an answer button. It shows at once, faded, until
    /// the agent's own conversation shows it.
    private func post(_ text: String, pictures: [ChatAttachment] = []) {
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
            .clipShape(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius, style: .continuous).strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
            .onTapGesture(perform: open)
            .help("Click to see it larger")
            .accessibilityLabel("Picture")
    }

    /// Shows the picture large, over the window.
    private func open() { model.preview(image) }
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
    /// The room added between lines.
    var lineSpacing: Double = 3
    /// The color of the words. Nil is the main text color.
    var color: HexColor?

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
        paragraph.lineSpacing = lineSpacing
        let ink = NSColor(SwiftUI.Color(color ?? theme.interface.textPrimary))
        let codeInk = NSColor(SwiftUI.Color(theme.codeInk))
        let faint = NSColor(SwiftUI.Color(theme.interface.textSecondary))
        for run in text.runs {
            let intent = run.inlinePresentationIntent ?? []
            var font = intent.contains(.code)
                ? NSFont.monospacedSystemFont(ofSize: (size * 0.9).rounded(), weight: weight)
                : NSFont.systemFont(ofSize: size, weight: intent.contains(.stronglyEmphasized) && weight == .regular ? .semibold : weight)
            if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: intent.contains(.code) ? codeInk : ink, .paragraphStyle: paragraph]
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attributes[.foregroundColor] = faint
            }
            if let link = run.link { attributes[.link] = link }
            out.append(NSAttributedString(string: String(text[run.range].characters), attributes: attributes))
        }
        return out
    }
}
