//
// MessageField.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI
import UIKit

/// The pictures on the clipboard.
enum ClipboardPictures {
    /// True when Paste gives pictures. Text wins when the clipboard holds both, so that
    /// text pastes as text.
    static var waiting: Bool {
        let board = UIPasteboard.general
        return board.hasImages && !board.hasStrings
    }

    /// The pictures, at most as many as one message takes.
    static func take() -> [UIImage] {
        Array((UIPasteboard.general.images ?? []).prefix(4))
    }
}

/// The text view of the message box. The system's text view offers Paste only for text;
/// this one also offers it for a picture and hands the picture to its owner.
final class PictureTextView: UITextView {
    var onPictures: (([UIImage]) -> Void)?
    /// Called for the Tab key of a hardware keyboard. Nil when Tab types a tab.
    var onTab: (() -> Void)?
    /// The words shown while the box is empty.
    let hint = UILabel()

    /// Takes the Tab key while it completes words. Without the priority, iPadOS can use Tab to
    /// move to another part of the screen.
    override var keyCommands: [UIKeyCommand]? {
        guard onTab != nil else { return super.keyCommands }
        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(tabPressed))
        tab.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [tab]
    }

    /// Hands the Tab key to the owner.
    @objc private func tabPressed() { onTab?() }

    /// Offers Paste when the clipboard holds a picture.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), ClipboardPictures.waiting { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// Pastes text as usual, and hands over pictures.
    override func paste(_ sender: Any?) {
        guard ClipboardPictures.waiting else { return super.paste(sender) }
        let pictures = ClipboardPictures.take()
        if !pictures.isEmpty { onPictures?(pictures) }
    }

    /// Keeps the hint over the first line of text.
    override func layoutSubviews() {
        super.layoutSubviews()
        hint.frame = CGRect(x: 0, y: 0, width: bounds.width, height: font?.lineHeight ?? bounds.height)
    }
}

/// The box a message is typed in: it grows with the text up to a few lines, sends on
/// Return, and takes a pasted picture.
struct MessageField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let placeholder: String
    let size: CGFloat
    let theme: Theme
    /// True while a command is typed, when the keyboard must not correct the words.
    let literal: Bool
    let onSubmit: () -> Void
    let onPictures: ([UIImage]) -> Void
    /// Completes the word at the caret. Nil when Tab types a tab.
    var onTab: (() -> Void)?
    /// Gets a way to read the caret, and a way to show a text with the caret at a place.
    var onReady: (_ caret: @escaping () -> Int?, _ show: @escaping (String, Int?) -> Void) -> Void = { _, _ in }

    /// The most lines the box shows before its text scrolls.
    private static let mostLines: CGFloat = 6

    /// Makes the object that takes the text view's reports.
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Builds the text view with no padding of its own, so the owner sets the spacing.
    func makeUIView(context: Context) -> PictureTextView {
        let view = PictureTextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .send
        // Commands and file names are case sensitive, so only Shift makes a capital.
        view.autocapitalizationType = .none
        view.isScrollEnabled = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.hint.text = placeholder
        view.hint.isUserInteractionEnabled = false
        view.addSubview(view.hint)
        let coordinator = context.coordinator
        onReady({ [weak view, weak coordinator] in
            guard let view, let coordinator else { return nil }
            return coordinator.caret(in: view)
        }, { [weak view, weak coordinator] text, caret in
            guard let view, let coordinator else { return }
            coordinator.show(text, in: view)
            view.selectedRange = NSRange(location: min(caret ?? .max, view.text.utf16.count), length: 0)
        })
        return view
    }

    /// Brings the text view in line with the app's state.
    func updateUIView(_ view: PictureTextView, context: Context) {
        context.coordinator.parent = self
        view.onPictures = onPictures
        view.onTab = onTab
        context.coordinator.show(text, in: view)
        let font = UIFont.systemFont(ofSize: size)
        if view.font != font { view.font = font }
        view.hint.font = font
        view.textColor = UIColor(SwiftUI.Color(theme.interface.textPrimary))
        view.tintColor = UIColor(SwiftUI.Color(theme.interface.accent))
        view.hint.textColor = UIColor(SwiftUI.Color(theme.interface.textSecondary).opacity(0.7))
        view.hint.isHidden = !view.text.isEmpty
        view.keyboardAppearance = theme.isDark ? .dark : .light
        let correction: UITextAutocorrectionType = literal ? .no : .default
        if view.autocorrectionType != correction {
            view.autocorrectionType = correction
            // The spelling pop-up of a file name would cover the key toolbar.
            view.spellCheckingType = literal ? .no : .default
            // A shell does not know curly quotes, and reads a long dash as text, not as an option.
            view.smartQuotesType = literal ? .no : .default
            view.smartDashesType = literal ? .no : .default
            if view.isFirstResponder { view.reloadInputViews() }
        }
        if focused, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { _ = view.becomeFirstResponder() }
        } else if !focused, view.isFirstResponder {
            DispatchQueue.main.async { _ = view.resignFirstResponder() }
        }
    }

    /// The height for the text, from one line to the most lines.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PictureTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let line = ceil(view.font?.lineHeight ?? size * 1.2)
        let fit = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        let most = line * Self.mostLines
        let scrolls = fit > most
        if view.isScrollEnabled != scrolls { view.isScrollEnabled = scrolls }
        return CGSize(width: width, height: min(max(fit, line), most))
    }

    /// Takes the text view's reports and passes them to the app.
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: MessageField
        /// The text the box and the app last agreed on. When the app's text is another one,
        /// the app changed it, such as when it sent the message.
        private var agreed = ""

        /// Binds the reports to one field.
        init(_ parent: MessageField) { self.parent = parent }

        /// Puts the app's text in the box. A word the keyboard still composes, such as with a
        /// Japanese or a dictation keyboard, is left alone unless the app changed the text.
        /// Without that exception a sent message stays in the box.
        func show(_ text: String, in view: UITextView) {
            if view.text != text, view.markedTextRange == nil || text != agreed { view.text = text }
            agreed = text
            (view as? PictureTextView)?.hint.isHidden = !view.text.isEmpty
        }

        /// Where the caret is, in UTF-16 units. Nil when text is selected, and when the box does
        /// not show the app's text yet, because the place is then in another text.
        func caret(in view: UITextView) -> Int? {
            guard view.text == parent.text, view.selectedRange.length == 0 else { return nil }
            return view.selectedRange.location
        }

        /// The person typed, so the app's copy of the text follows. A keyboard can also correct
        /// a word just after the app sent the message and before the box is emptied. That
        /// change is to text that is gone, so the app's text wins.
        func textViewDidChange(_ view: UITextView) {
            guard parent.text == agreed else { return show(parent.text, in: view) }
            agreed = view.text
            if parent.text != view.text { parent.text = view.text }
            (view as? PictureTextView)?.hint.isHidden = !view.text.isEmpty
        }

        /// Return sends the message. A phone has no other key for it. The box is emptied at
        /// once, so that the next key starts a new message.
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            // An add-on keyboard types a tab as text.
            if text == "\t", let tab = parent.onTab {
                tab()
                return false
            }
            guard text == "\n" else { return true }
            parent.onSubmit()
            show(parent.text, in: view)
            return false
        }

        /// The box took the keyboard.
        func textViewDidBeginEditing(_ view: UITextView) {
            if !parent.focused { parent.focused = true }
        }

        /// The box gave the keyboard back.
        func textViewDidEndEditing(_ view: UITextView) {
            if parent.focused { parent.focused = false }
        }
    }
}
