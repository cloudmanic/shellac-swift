//
// TerminalKeyBar.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftTerm
import SwiftUI
import UIKit

/// The bar above the keyboard of a terminal. It always has a button that hides the
/// keyboard. The keys a phone keyboard lacks, such as esc, ctrl and the arrows, show only
/// when the person turns them on, and that choice holds for every terminal on the device.
final class TerminalKeyBar: UIView, UIInputViewAudioFeedback {
    /// One key of the bar.
    private struct Key {
        enum Act {
            case send([UInt8])
            case insert(String)
            case up, down, left, right, home, end
            case control
            case touch
        }

        var title: String?
        var symbol: String?
        /// What VoiceOver calls the key.
        var name: String
        var act: Act
        /// True for a key that goes on while it is held.
        var repeats = false
    }

    /// The keys, most used first, because only the first few fit without a swipe.
    private static let keys: [Key] = [
        Key(title: "esc", name: "Escape", act: .send([0x1b])),
        Key(title: "ctrl", name: "Control", act: .control),
        Key(symbol: "arrow.right.to.line", name: "Tab", act: .send([0x09])),
        Key(symbol: "arrow.left.to.line", name: "Shift Tab", act: .send([0x1b, 0x5b, 0x5a])),
        Key(symbol: "arrow.left", name: "Left", act: .left, repeats: true),
        Key(symbol: "arrow.down", name: "Down", act: .down, repeats: true),
        Key(symbol: "arrow.up", name: "Up", act: .up, repeats: true),
        Key(symbol: "arrow.right", name: "Right", act: .right, repeats: true),
        Key(title: "|", name: "Pipe", act: .insert("|")),
        Key(title: "~", name: "Tilde", act: .insert("~")),
        Key(title: "/", name: "Slash", act: .insert("/")),
        Key(title: "-", name: "Dash", act: .insert("-")),
        Key(title: "home", name: "Home", act: .home),
        Key(title: "end", name: "End", act: .end),
        Key(title: "pgup", name: "Page Up", act: .send([0x1b, 0x5b, 0x35, 0x7e]), repeats: true),
        Key(title: "pgdn", name: "Page Down", act: .send([0x1b, 0x5b, 0x36, 0x7e]), repeats: true),
        Key(symbol: "hand.tap", name: "Touches go to the program", act: .touch),
    ]

    /// Where the choice to show the keys is kept on this device.
    private static let shownKey = "terminalKeysShown"
    /// Posted when the choice changes, so the bar of every terminal follows.
    private static let changed = Notification.Name("TerminalKeyBar.changed")

    /// True when the person wants the extra keys.
    static var keysShown: Bool {
        get { UserDefaults.standard.bool(forKey: shownKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: shownKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// The height of the bar, which is also the least height of a comfortable touch.
    private static let height: CGFloat = 44

    private weak var terminal: TerminalView?
    private var theme: Theme
    private let scroll = KeyScroll()
    private let row = UIStackView()
    private let toggle = UIButton(type: .system)
    private let hide = UIButton(type: .system)
    private var buttons: [UIButton] = []
    /// The key that is held, and the timer that presses it again.
    private var held: Int?
    private var repeatTimer: Timer?
    /// True once a held key has been pressed again, so lifting the finger adds no press.
    private var repeated = false

    /// The system plays the keyboard's click for this bar's keys.
    var enableInputClicksWhenVisible: Bool { true }

    /// Builds the bar for one terminal.
    init(terminal: TerminalView, theme: Theme) {
        self.terminal = terminal
        self.theme = theme
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height))
        autoresizingMask = .flexibleWidth
        build()
        apply(theme: theme)
        showKeys(Self.keysShown, animated: false)
        NotificationCenter.default.addObserver(self, selector: #selector(choiceChanged), name: Self.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(controlReset), name: .terminalViewControlModifierReset, object: terminal)
    }

    /// The bar is only made in code.
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The keyboard asks for the bar's height through this.
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    /// Lays out the keys in a row that scrolls, with the two fixed buttons at the end.
    private func build() {
        row.axis = .horizontal
        row.spacing = 6
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        addSubview(scroll)

        for (index, key) in Self.keys.enumerated() {
            let button = makeKey(key, index: index)
            buttons.append(button)
            row.addArrangedSubview(button)
        }

        configure(toggle, symbol: "keyboard.badge.ellipsis", name: "Extra Keys", action: #selector(toggleKeys))
        configure(hide, symbol: "keyboard.chevron.compact.down", name: "Hide Keyboard", action: #selector(hideKeyboard))
        let fixed = UIStackView(arrangedSubviews: [toggle, hide])
        fixed.axis = .horizontal
        fixed.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fixed)

        let safe = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            fixed.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -4),
            fixed.topAnchor.constraint(equalTo: topAnchor),
            fixed.heightAnchor.constraint(equalToConstant: Self.height),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: fixed.leadingAnchor, constant: -2),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.heightAnchor.constraint(equalToConstant: Self.height),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    /// Makes one key. A key acts when the finger lifts, so a swipe along the row does not
    /// press the key it starts on.
    private func makeKey(_ key: Key, index: Int) -> UIButton {
        var look = UIButton.Configuration.filled()
        look.cornerStyle = .fixed
        look.background.cornerRadius = CGFloat(theme.metrics.smallCornerRadius) + 2
        look.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        let size = CGFloat(theme.metrics.uiFontSize) - 1
        if let title = key.title {
            look.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: size, weight: .medium)]))
        }
        if let symbol = key.symbol {
            look.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size - 1, weight: .medium))
        }
        let button = UIButton(configuration: look)
        button.tag = index
        button.accessibilityLabel = key.name
        button.configurationUpdateHandler = { [weak self] button in self?.color(button) }
        button.addTarget(self, action: #selector(keyDown(_:)), for: .touchDown)
        button.addTarget(self, action: #selector(keyUp(_:)), for: .touchUpInside)
        button.addTarget(self, action: #selector(keyLeft(_:)), for: [.touchUpOutside, .touchCancel])
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 34),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])
        return button
    }

    /// Sets up one of the two buttons at the end of the bar.
    private func configure(_ button: UIButton, symbol: String, name: String, action: Selector) {
        let size = CGFloat(theme.metrics.uiFontSize) + 1
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .regular)), for: .normal)
        button.accessibilityLabel = name
        button.addTarget(self, action: action, for: .touchUpInside)
        button.widthAnchor.constraint(equalToConstant: Self.height).isActive = true
    }

    /// Colors a key from the theme. A key that is on, such as ctrl, takes the accent.
    private func color(_ button: UIButton) {
        guard var look = button.configuration else { return }
        let fill = button.isSelected ? SwiftUI.Color(theme.interface.accent) : SwiftUI.Color(theme.interface.textPrimary).opacity(theme.isDark ? 0.13 : 0.08)
        look.baseBackgroundColor = UIColor(fill)
        look.baseForegroundColor = UIColor(SwiftUI.Color(button.isSelected ? theme.interface.accentText : theme.interface.textPrimary))
        button.configuration = look
    }

    /// Takes the theme's colors. The bar has the terminal's own background, so it reads as
    /// the bottom of the terminal and not as a second keyboard.
    func apply(theme: Theme) {
        self.theme = theme
        backgroundColor = UIColor(SwiftUI.Color(theme.terminal.background))
        buttons.forEach { $0.setNeedsUpdateConfiguration() }
        hide.tintColor = UIColor(SwiftUI.Color(theme.interface.textSecondary))
        toggle.tintColor = UIColor(SwiftUI.Color(Self.keysShown ? theme.interface.accent : theme.interface.textSecondary))
    }

    /// Shows or hides the row of keys.
    private func showKeys(_ shown: Bool, animated: Bool) {
        toggle.tintColor = UIColor(SwiftUI.Color(shown ? theme.interface.accent : theme.interface.textSecondary))
        toggle.accessibilityValue = shown ? "On" : "Off"
        scroll.isUserInteractionEnabled = shown
        UIView.animate(withDuration: animated ? 0.2 : 0) { self.scroll.alpha = shown ? 1 : 0 }
    }

    // MARK: - Actions

    /// The person turned the extra keys on or off.
    @objc private func toggleKeys() {
        UIDevice.current.playInputClick()
        Self.keysShown.toggle()
    }

    /// Another bar, or this one, changed the choice.
    @objc private func choiceChanged() {
        showKeys(Self.keysShown, animated: window != nil)
    }

    /// Puts the keyboard away. A tap on the terminal brings it back.
    @objc private func hideKeyboard() {
        stopRepeat()
        _ = terminal?.resignFirstResponder()
    }

    /// The terminal used the ctrl press on a key, so ctrl is off again.
    @objc private func controlReset() {
        for (index, key) in Self.keys.enumerated() {
            if case .control = key.act { buttons[index].isSelected = false }
        }
    }

    /// A finger is on a key. A key that repeats starts to do so after a short hold.
    @objc private func keyDown(_ sender: UIButton) {
        stopRepeat()
        guard Self.keys[sender.tag].repeats else { return }
        held = sender.tag
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.startRepeat() }
        }
    }

    /// The finger lifted on the key, which presses it unless it already repeated.
    @objc private func keyUp(_ sender: UIButton) {
        let again = repeated
        stopRepeat()
        if !again { press(sender.tag) }
    }

    /// The finger left the key, or the row started to scroll, so nothing is pressed.
    @objc private func keyLeft(_ sender: UIButton) {
        stopRepeat()
    }

    /// Presses the held key now and then again at a keyboard's repeat rate.
    private func startRepeat() {
        guard let held else { return }
        repeated = true
        press(held)
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let held = self.held else { return }
                self.press(held)
            }
        }
    }

    /// Ends a hold.
    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        held = nil
        repeated = false
    }

    /// Does what one key does.
    private func press(_ index: Int) {
        guard let terminal else { return }
        UIDevice.current.playInputClick()
        switch Self.keys[index].act {
        case .send(let bytes): terminal.send(bytes)
        case .insert(let text): terminal.insertText(text)
        case .up: terminal.sendKeyUp()
        case .down: terminal.sendKeyDown()
        case .left: terminal.sendKeyLeft()
        case .right: terminal.sendKeyRight()
        case .home: terminal.sendKeyHome()
        case .end: terminal.sendKeyEnd()
        case .control:
            terminal.controlModifier.toggle()
            buttons[index].isSelected = terminal.controlModifier
        case .touch:
            terminal.allowMouseReporting.toggle()
            buttons[index].isSelected = terminal.allowMouseReporting
        }
    }

    /// Marks the keys that are on, from the terminal's own state.
    func refresh() {
        guard let terminal else { return }
        for (index, key) in Self.keys.enumerated() {
            switch key.act {
            case .control: buttons[index].isSelected = terminal.controlModifier
            case .touch: buttons[index].isSelected = terminal.allowMouseReporting
            default: break
            }
        }
    }
}

/// The row of keys. A swipe that starts on a key scrolls the row, which a scroll view
/// does not allow for buttons unless it is told to.
private final class KeyScroll: UIScrollView {
    /// Lets a drag take the touch away from the key under it.
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}
