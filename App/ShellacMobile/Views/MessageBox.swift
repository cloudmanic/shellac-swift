//
// MessageBox.swift
// Shellac
//
// Created on 2026-12-15.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import PhotosUI
import ShellacKit
import SwiftUI

/// The box the person types a message in: one rounded shape that holds the waiting pictures,
/// the button that adds a picture or the location, the text and the send button, with the slash command list
/// over it. The chat view and the terminal's message box both use it.
struct MessageBox<Footer: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    /// What is typed and attached. The app keeps it for the pane.
    @ObservedObject var input: ChatComposer
    /// True while the box has the keyboard.
    @Binding var composing: Bool
    /// Why the last message was not sent, shown over the box.
    @Binding var error: String?
    /// True while the agent works. An empty box's button then stops the agent.
    let working: Bool
    /// The gray words in the empty box.
    var placeholder = "Message Claude Code"
    /// True when the text goes to a shell. The keyboard then leaves every word as it was typed.
    var takesCommands = false
    /// Completes the word at the caret, for the Tab key of a hardware keyboard. Nil when Tab
    /// types a tab.
    var tab: (() -> Void)?
    let send: () -> Void
    let stop: () -> Void
    /// What shows under the box.
    @ViewBuilder var footer: Footer
    @State private var picked: [PhotosPickerItem] = []
    @State private var picking = false
    /// True while the phone looks for its location.
    @State private var locating = false

    var body: some View {
        let ready = !input.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !input.attachments.isEmpty
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: chat.u(0.3)) {
            if input.isOpen { SlashMenu(composer: input, pick: accept) }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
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
                    addButton
                    MessageField(text: $input.draft, focused: $composing, placeholder: placeholder, size: chat.b, theme: theme,
                                 literal: takesCommands || input.draft.hasPrefix("/"), onSubmit: send, onPictures: attach, onTab: tab) { caret, show in
                        input.caret = caret
                        input.show = show
                    }
                        .padding(.vertical, max(4, (44 - chat.lineHeight) / 2))
                    SendButton(ready: ready, working: working, send: send, stop: stop)
                }
            }
            .background(SwiftUI.Color(theme.interface.elevated), in: shape)
            .overlay(shape.strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
            footer
        }
        .frame(maxWidth: chat.column)
        .padding(.horizontal, chat.compact ? 12 : chat.margin)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(SwiftUI.Color(theme.interface.content))
        .photosPicker(isPresented: $picking, selection: $picked, maxSelectionCount: 4, matching: .images)
        .onChange(of: picked) { _, items in Task { await attach(items) } }
    }

    /// The plus button. Its menu adds pictures or the location to the message.
    private var addButton: some View {
        Menu {
            Button { picking = true } label: { Label("Insert Picture", systemImage: "photo") }
            Button { Task { await insertLocation() } } label: { Label("Insert Current Location", systemImage: "location") }
        } label: {
            Group {
                if locating {
                    ProgressView()
                } else {
                    Image(systemName: "plus").font(.system(size: chat.u(1.1), weight: .medium))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .disabled(locating)
        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        .accessibilityLabel(locating ? "Finding Your Location" : "Add to Message")
    }

    /// Puts the phone's address, latitude and longitude after the text in the box. The text is
    /// read after the wait, because the person can type while the phone looks.
    private func insertLocation() async {
        guard !locating else { return }
        locating = true
        defer { locating = false }
        do {
            let place = try await CurrentLocation().describe()
            let gap = input.draft.isEmpty || input.draft.last?.isWhitespace == true ? "" : " "
            input.draft += gap + place + " "
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Takes a row of the command list. A row that needs nothing more is sent. Other rows are
    /// put in the box for the person to finish. A command that was already typed in full is
    /// sent as it is. In a shell nothing is sent, because a name is only a part of the line.
    private func accept(_ row: ChatComposer.Suggestion) {
        let whole = row.fill.trimmingCharacters(in: .whitespaces)
        if row.runs || (input.draft == whole && !input.atShell()) {
            input.draft = whole
            send()
        } else {
            input.put(row.fill, caret: row.caret)
        }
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
        error = refused == 0 ? nil : "A picture could not be read."
        picked = []
    }

    /// Adds pictures pasted from the clipboard to the message.
    private func attach(_ pictures: [UIImage]) {
        let made = pictures.compactMap { ChatAttachment.make(image: $0) }
        input.attachments.append(contentsOf: made)
        error = made.count == pictures.count ? nil : "A picture could not be read."
    }
}

/// Puts the keyboard away. The keyboard covers half of the screen, and a phone's keyboard has
/// no key that puts it away.
struct HideKeyboardButton: View {
    @Environment(\.chat) private var chat
    @Binding var composing: Bool

    var body: some View {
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
