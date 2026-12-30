//
// TerminalBoxScreen.swift
// Shellac
//
// Created on 2026-12-15.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// A pane's terminal with the key toolbar and the chat's message box under it. The terminal
/// shows the agent as it draws itself, and the box is an easier place to write on a phone than
/// the agent's own input line. A message is pasted into the terminal and Return is pressed, as
/// in the chat.
struct TerminalBoxScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @ObservedObject private var toolbar = KeyToolbarSetup.shared
    let machineID: String
    let paneID: String
    let terminal: CoreTerminal
    /// The same box state the chat view of this pane uses, so a draft follows the person
    /// from one view to the other.
    @ObservedObject var input: ChatComposer
    @State private var sendError: String?
    /// True while the message box has the keyboard.
    @State private var composing = false
    /// The width of the pane, which decides the sizes of the box.
    @State private var width: CGFloat = 390
    /// This view's name at the volume buttons.
    @State private var watcher = UUID()

    var body: some View {
        let shell = model.shell(in: terminal)
        ToolbarTerminal(machineID: machineID, paneID: paneID, terminal: terminal, input: input, composing: $composing,
                        tab: completeWord, failed: { sendError = $0 }) {
            MessageBox(
                input: input, composing: $composing, error: $sendError, working: terminal.agentState == .working,
                placeholder: model.claudeProcess(in: terminal) == nil ? "Type a command" : "Message Claude Code",
                takesCommands: model.claudeProcess(in: terminal) == nil && terminal.agentState == nil,
                tab: shell == nil ? nil : { _ = completeWord() }, send: send
            ) {
                model.interruptAgent(machineID: machineID, paneID: paneID)
            } footer: {
                // The key toolbar has this button while it shows.
                if composing, !toolbar.shown {
                    HStack {
                        Spacer(minLength: 0)
                        HideKeyboardButton(composing: $composing)
                    }
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .padding(.horizontal, 12)
                }
            }
            .background(SwiftUI.Color(theme.interface.content))
        }
        .font(.system(size: theme.metrics.uiFontSize))
        // Under a terminal the box spans the pane, as the terminal does.
        .environment(\.chat, ChatMetrics(theme: theme, mac: false, width: width, fullWidth: true))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: terminal.currentDirectory) { await loadCommands() }
        .onChange(of: input.draft) { _, text in if text.hasSuffix("/") { Task { await loadCommands() } } }
        // The first Tab on a command needs the shell's setup, which is slow to read.
        .task(id: composing ? shell : nil) {
            guard composing, let shell, let session = model.session(machineID) else { return }
            _ = try? await ShellCompletion.setup(shell: shell, session: session)
        }
        .onChange(of: composing) { _, on in
            if on {
                model.paneFocused(machineID: machineID, paneID: paneID)
                VolumeKeys.shared.take(watcher) { recall($0) }
            } else {
                VolumeKeys.shared.release(watcher)
            }
        }
        .onDisappear { VolumeKeys.shared.release(watcher) }
    }

    /// Completes the word in the box, when the box holds a command line for a shell. False when
    /// the key has nothing to complete here and can go to the terminal.
    private func completeWord() -> Bool {
        guard let shell = model.shell(in: terminal), !input.draft.isEmpty else { return false }
        Task {
            do {
                let found = try await input.completeWord(session: model.session(machineID), shell: shell, folder: terminal.currentDirectory)
                sendError = nil
                if !found { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
            } catch {
                sendError = "Tab did not work. \(ChatScreen.reason(error))"
            }
        }
        return true
    }

    /// Reads the slash commands of the machine and folder the terminal works in. A shell has none.
    private func loadCommands() async {
        guard !input.atShell() else { return }
        await input.load(session: model.session(machineID), folder: terminal.currentDirectory)
    }

    /// Shows an older (`-1`) or newer (`1`) message sent from this box. With the command
    /// list open it moves the mark.
    private func recall(_ by: Int) {
        if input.isOpen {
            input.move(by)
            return
        }
        input.setHistory(fromConversation: [])
        if input.recall(by, overDraft: true) { UISelectionFeedbackGenerator().selectionChanged() }
    }

    /// Types what is in the box into the terminal and presses Return. When it cannot be sent,
    /// it goes back in the box, so nothing typed is lost.
    private func send() {
        let text = input.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let pictures = input.attachments
        guard !text.isEmpty || !pictures.isEmpty else { return }
        input.draft = ""
        input.attachments = []
        if !text.isEmpty { input.remember(text) }
        sendError = nil
        Task {
            do {
                try await model.sendChat(text, attachments: pictures, machineID: machineID, paneID: paneID)
            } catch {
                sendError = "Not sent. \(ChatScreen.reason(error))"
                if input.draft.isEmpty, input.attachments.isEmpty {
                    input.draft = text
                    input.attachments = pictures
                }
            }
        }
    }
}
