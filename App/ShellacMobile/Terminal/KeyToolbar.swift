//
// KeyToolbar.swift
// Shellac
//
// Created on 2026-12-17.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftTerm
import SwiftUI
import UIKit

/// A pop-up of the key toolbar.
enum KeyPanel {
    case ctrl, arrows, commands
}

/// A pane's terminal with the key toolbar under it, and whatever goes under the toolbar, such
/// as the message box. The toolbar's pop-ups open over the bottom of the terminal, so the
/// terminal keeps its size while one is open.
///
/// Keys go to the program in the terminal, even while the message box has the keyboard. Only
/// Tab stays in the box, to complete a word of a command line that is typed there.
/// Text that is not sent, such as a symbol, goes where the person types.
struct ToolbarTerminal<Box: View>: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @ObservedObject private var setup = KeyToolbarSetup.shared
    let machineID: String
    let paneID: String
    let terminal: CoreTerminal
    /// The message box's text. Nil when the pane has no box.
    var input: ChatComposer?
    /// True while the message box has the keyboard.
    var composing: Binding<Bool>?
    /// Completes the word in the message box. False when Tab must go to the terminal.
    var tab: () -> Bool = { false }
    /// Shows why a command was not sent.
    var failed: (String) -> Void = { _ in }
    @ViewBuilder var box: Box

    @State private var panel: KeyPanel?
    @State private var keyboardUp = false
    /// True while the next key typed in the terminal gets Control.
    @State private var ctrlArmed = false
    @State private var mouseOn = false

    /// True while the pane has a message box but the person has hidden it.
    private var boxHidden: Bool { input != nil && !setup.boxShown }

    /// True when nothing goes under the toolbar, so the toolbar or the terminal reaches the
    /// bottom of the screen.
    private var bare: Bool { input == nil || boxHidden }

    var body: some View {
        let controller = model.paneTerminal(machineID: machineID, paneID: paneID)
        let handleInTerminal = bare && !setup.shown
        VStack(spacing: 0) {
            TerminalSurface(controller: controller, bottomExtra: handleInTerminal ? ToolbarHandle.height : 0)
                .padding(.horizontal, theme.metrics.panePadding)
                .background(SwiftUI.Color(theme.terminal.background))
                // With nothing under the terminal, the handle sits in room the terminal keeps
                // free above the home indicator.
                .overlay(alignment: .bottom) {
                    if handleInTerminal {
                        ToolbarHandle(shown: false, chevron: true, name: boxHidden ? "Message Box" : "Key Toolbar") { step($0) }
                            .padding(.bottom, TerminalSurface.Host.bottomMargin)
                    }
                }
                .overlay(alignment: .bottom) { panelView(controller) }
                .overlay(alignment: .bottomTrailing) {
                    if !setup.shown, keyboardUp, composing?.wrappedValue != true {
                        RoundButton(symbol: "keyboard.chevron.compact.down", name: "Hide Keyboard") { hideKeyboard() }
                            .padding(10)
                            .padding(.bottom, bare ? TerminalSurface.Host.bottomMargin : 0)
                    }
                }
                // With nothing under it, the terminal runs into the room the screen keeps at its
                // bottom edge, and its host keeps a small margin there instead.
                .ignoresSafeArea(.container, edges: handleInTerminal ? .bottom : [])
            if !terminal.offeredButtons.isEmpty {
                AgentButtonRow(buttons: terminal.offeredButtons) { send($0) }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(SwiftUI.Color(theme.interface.content))
                    .overlay(alignment: .top) { Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1) }
            }
            if !handleInTerminal {
                Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                ToolbarHandle(shown: setup.shown, chevron: false, name: "Key Toolbar") { step($0) }
                    .background(SwiftUI.Color(theme.interface.content))
            }
            if setup.shown { row(controller) }
            // A swipe up on the message box brings the toolbar out of it. A swipe down puts the
            // toolbar away, and the next one puts the box away too. The swipe works beside taps
            // and typing, which need no movement.
            if !boxHidden {
                box.simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { value in
                    if let up = ToolbarHandle.swipe(value) { step(up) }
                })
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .onReceive(NotificationCenter.default.publisher(for: .terminalViewControlModifierReset, object: controller.view)) { _ in ctrlArmed = false }
        .onAppear { mouseOn = controller.view.allowMouseReporting }
        .onChange(of: setup.shown) { _, shown in if !shown { panel = nil } }
    }

    // MARK: - The row

    /// The row of keys, with a button at its end that puts the keyboard away while it is up.
    private func row(_ controller: PaneTerminal) -> some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(setup.buttons) { button in key(button, controller) }
                }
                .padding(.horizontal, 8)
            }
            if keyboardUp {
                endButton("keyboard.chevron.compact.down", name: "Hide Keyboard") { hideKeyboard() }
                    .padding(.trailing, 4)
            }
        }
        .frame(height: 40)
        .background(SwiftUI.Color(theme.interface.content).ignoresSafeArea(.container, edges: bare ? .bottom : []))
    }

    /// One button of the row.
    @ViewBuilder private func key(_ button: ToolbarButton, _ controller: PaneTerminal) -> some View {
        if let key = button.key {
            KeyCap(title: key.title, symbol: key.symbol, name: key.name, on: isOn(key), repeats: key.repeats) {
                press(key, controller)
            }
        } else {
            KeyCap(title: button.shortcutTitle, name: button.shortcutTitle) { run(shortcut: button, controller) }
        }
    }

    /// True while a key shows as on: its pop-up is open, or the mode it turns on is on.
    private func isOn(_ key: ToolbarKey) -> Bool {
        switch key {
        case .ctrl: panel == .ctrl || ctrlArmed
        case .arrows: panel == .arrows
        case .commands: panel == .commands
        case .mouse: mouseOn
        default: false
        }
    }

    /// A plain button at the end of the row.
    private func endButton(_ symbol: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: CGFloat(theme.metrics.uiFontSize)))
                .frame(width: 36, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        .accessibilityLabel(name)
    }

    // MARK: - Pop-ups

    /// The open pop-up, over the bottom of the terminal. A tap beside a list closes it. The
    /// arrow pad stays until its key is pressed again, so the terminal can be read and scrolled
    /// while the pad is used.
    @ViewBuilder private func panelView(_ controller: PaneTerminal) -> some View {
        switch panel {
        case .ctrl?:
            backdrop {
                ChipPanel(title: "Control Keys", chipWidth: 72, close: { panel = nil }) {
                    if controller.view.isFirstResponder {
                        Chip(top: "⌃ + key", bottom: "next key") {
                            controller.view.controlModifier = true
                            ctrlArmed = true
                            panel = nil
                        }
                    }
                    ForEach(Self.controlKeys, id: \.letter) { item in
                        Chip(top: "⌃" + item.letter, bottom: item.detail) {
                            controller.view.send([UInt8(item.letter.unicodeScalars.first!.value) - 64])
                            panel = nil
                        }
                    }
                }
            }
        case .commands?:
            backdrop {
                CommandPanel(machineID: machineID, terminal: terminal, composer: model.chatComposer(machineID: machineID, paneID: paneID),
                             close: { panel = nil }) { command in
                    panel = nil
                    run(command: command, controller)
                }
            }
        case .arrows?:
            ArrowPad { key in press(key, controller) }
                .padding(.trailing, 10)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .trailing)
        case nil:
            EmptyView()
        }
    }

    /// Puts a list over the terminal, with a clear layer around it that closes it on a tap.
    private func backdrop<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ZStack(alignment: .bottom) {
            SwiftUI.Color.black.opacity(0.001)
                .onTapGesture { panel = nil }
            content()
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
    }

    /// The Control keys of the pop-up, with what each does in a shell or an agent.
    private static var controlKeys: [(letter: String, detail: String)] {
        [("C", "stop"), ("D", "end"), ("Z", "pause"), ("L", "clear"), ("R", "search"),
         ("A", "line start"), ("E", "line end"), ("U", "erase line"), ("W", "erase word"), ("K", "erase rest")]
    }

    // MARK: - Actions

    /// Does what a key does.
    private func press(_ key: ToolbarKey, _ controller: PaneTerminal) {
        let view = controller.view
        switch key {
        case .esc: view.send([0x1b])
        case .tab:
            // A person who types in the terminal itself wants the shell's own Tab.
            if boxHidden || view.isFirstResponder || !tab() { view.send([0x09]) }
        case .shiftTab: view.send([0x1b, 0x5b, 0x5a])
        case .enter: view.send([0x0d])
        case .backspace: view.send([0x7f])
        case .up: view.sendKeyUp()
        case .down: view.sendKeyDown()
        case .left: view.sendKeyLeft()
        case .right: view.sendKeyRight()
        case .home: view.sendKeyHome()
        case .end: view.sendKeyEnd()
        case .pageUp: view.send([0x1b, 0x5b, 0x35, 0x7e])
        case .pageDown: view.send([0x1b, 0x5b, 0x36, 0x7e])
        case .pipe, .slash, .backslash, .tilde, .dash, .underscore: type(key.title ?? "", controller)
        case .ctrl: toggle(.ctrl)
        case .arrows: toggle(.arrows)
        case .commands: toggle(.commands)
        case .paste: paste(controller)
        case .mouse:
            view.allowMouseReporting.toggle()
            mouseOn = view.allowMouseReporting
        }
    }

    /// Shows or hides one more thing under the terminal, with a small tap felt when it changes.
    /// The box takes its keyboard with it when it goes.
    private func step(_ up: Bool) {
        var changed = false
        withAnimation(.easeOut(duration: 0.2)) { changed = setup.step(up: up, hasBox: input != nil) }
        guard changed else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if boxHidden { composing?.wrappedValue = false }
    }

    /// Opens a pop-up, or closes it when it is open.
    private func toggle(_ which: KeyPanel) {
        withAnimation(.easeOut(duration: 0.15)) { panel = panel == which ? nil : which }
    }

    /// Runs a shortcut: sends it like a message, or types it for the person to finish.
    private func run(shortcut button: ToolbarButton, _ controller: PaneTerminal) {
        if button.sends { send(button.text) } else { type(button.text, controller) }
    }

    /// Runs a command from the list. A command that needs more goes where the person types.
    private func run(command: AgentCommand, _ controller: PaneTerminal) {
        if command.needsMore {
            if let input, !boxHidden {
                input.draft = command.text + " "
                composing?.wrappedValue = true
            } else {
                controller.view.insertText(command.text + " ")
            }
        } else {
            send(command.text)
        }
    }

    /// Sends text to the program the way the message box does: the program's input line is
    /// emptied, the text is pasted, and Return is pressed.
    private func send(_ text: String) {
        Task {
            do {
                try await model.sendChat(text, machineID: machineID, paneID: paneID)
            } catch {
                if bare { model.report(error) } else { failed("Not sent. \(ChatScreen.reason(error))") }
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    /// Types text where the person types: in the message box while it has the keyboard, and
    /// in the terminal otherwise.
    private func type(_ text: String, _ controller: PaneTerminal) {
        if let input, composing?.wrappedValue == true {
            input.draft += text
        } else {
            controller.view.insertText(text)
        }
    }

    /// Pastes the clipboard where the person types. A picture goes to the terminal, which puts
    /// it on the machine and types its path.
    private func paste(_ controller: PaneTerminal) {
        if let input, composing?.wrappedValue == true, let text = UIPasteboard.general.string {
            input.draft += text
        } else {
            controller.view.paste(nil)
        }
    }

    /// Puts the keyboard away, whatever has it.
    private func hideKeyboard() {
        composing?.wrappedValue = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension ToolbarTerminal where Box == EmptyView {
    /// A terminal with the toolbar and nothing under it.
    init(machineID: String, paneID: String, terminal: CoreTerminal) {
        self.init(machineID: machineID, paneID: paneID, terminal: terminal) { EmptyView() }
    }
}

// MARK: - Keys

/// One key of the toolbar or the arrow pad. A key that repeats presses again while it is
/// held, as a keyboard's key does.
struct KeyCap: View {
    @Environment(\.theme) private var theme
    var title: String?
    var symbol: String?
    let name: String
    var on = false
    var repeats = false
    /// The size of a key of the pad. Nil for a key of the row, which fits its label.
    var size: CGSize?
    let press: () -> Void
    @StateObject private var repeater = KeyRepeater()

    var body: some View {
        Button {
            guard !repeater.takeFired() else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            press()
        } label: {
            label
        }
        .buttonStyle(KeyCapStyle(on: on, size: size) { pressed in
            guard repeats else { return }
            if pressed { repeater.begin(press) } else { repeater.end() }
        })
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The word or the symbol on the key.
    @ViewBuilder private var label: some View {
        let size = CGFloat(theme.metrics.uiFontSize) - 1
        if let symbol {
            Image(systemName: symbol).font(.system(size: size - 1, weight: .medium))
        } else {
            Text(title ?? "").font(.system(size: size, weight: .medium)).lineLimit(1)
        }
    }
}

/// Draws a key from the theme. A key that is on, such as an open pop-up, takes the accent.
private struct KeyCapStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    let on: Bool
    let size: CGSize?
    /// Told when the finger goes down on the key and when it leaves.
    let pressing: (Bool) -> Void

    /// Dims the key while a finger is on it, and tells the key when that starts and stops.
    func makeBody(configuration: Configuration) -> some View {
        let fill = on ? SwiftUI.Color(theme.interface.accent) : SwiftUI.Color(theme.interface.textPrimary).opacity(theme.isDark ? 0.13 : 0.08)
        configuration.label
            .padding(.horizontal, size == nil ? 10 : 0)
            .frame(minWidth: size?.width ?? 40, minHeight: size?.height ?? 32)
            .frame(width: size?.width, height: size?.height ?? 32)
            .foregroundStyle(SwiftUI.Color(on ? theme.interface.accentText : theme.interface.textPrimary))
            .background(fill.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: CGFloat(theme.metrics.smallCornerRadius) + 2, style: .continuous))
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in pressing(pressed) }
    }
}

/// Presses a held key again and again. The first press comes after a short hold, as on a
/// keyboard. The tap that ends a hold does not press the key once more.
@MainActor
private final class KeyRepeater: ObservableObject {
    private var timer: Timer?
    private var fired = false

    /// Starts to watch a hold.
    func begin(_ press: @escaping () -> Void) {
        end()
        fired = false
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.fired = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                press()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
                    MainActor.assumeIsolated { press() }
                }
            }
        }
    }

    /// Ends a hold.
    func end() {
        timer?.invalidate()
        timer = nil
    }

    /// True when the hold that just ended pressed the key already. Reading it clears it.
    func takeFired() -> Bool {
        defer { fired = false }
        return fired
    }
}

/// The grab line that shows and hides the toolbar and the message box. It sits on top of the
/// toolbar, or of the message box while the toolbar is hidden. With nothing under the terminal
/// it is a small chevron instead, so it does not look like the home indicator under it.
private struct ToolbarHandle: View {
    @Environment(\.theme) private var theme
    /// The height of the strip that holds the line.
    static let height: CGFloat = 12
    let shown: Bool
    let chevron: Bool
    /// What a tap shows or hides, for VoiceOver.
    let name: String
    /// Called with true to show one more thing and false to hide one.
    let set: (Bool) -> Void

    var body: some View {
        Group {
            if chevron {
                Image(systemName: "chevron.compact.up").font(.system(size: 15, weight: .semibold))
            } else {
                Capsule().frame(width: 36, height: 4)
            }
        }
        .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary).opacity(0.6))
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onTapGesture { set(!shown) }
        .gesture(DragGesture(minimumDistance: 6).onEnded { value in
            if let up = Self.swipe(value) { set(up) }
        })
        .accessibilityElement()
        .accessibilityLabel(shown ? "Hide \(name)" : "Show \(name)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { set(!shown) }
        .accessibilityAdjustableAction { set($0 == .increment) }
    }

    /// Reads a drag as a swipe: true for up, false for down, nil when it went mostly sideways
    /// or not far. A quick flick counts by where it was heading.
    static func swipe(_ value: DragGesture.Value) -> Bool? {
        let dy = value.translation.height, flick = value.predictedEndTranslation.height
        guard abs(dy) > abs(value.translation.width) * 1.5 else { return nil }
        if dy <= -20 || flick <= -60 { return true }
        if dy >= 20 || flick >= 60 { return false }
        return nil
    }
}

/// A small round button over the bottom of the terminal.
private struct RoundButton: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 32, height: 32)
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .background(SwiftUI.Color(theme.interface.elevated).opacity(0.92), in: Circle())
                .overlay(Circle().strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

// MARK: - Arrow pad

/// The four arrows around Return, with Delete and Escape in the top corners. It covers only
/// a corner of the terminal, so a menu can be read while it is moved through.
private struct ArrowPad: View {
    @Environment(\.theme) private var theme
    let press: (ToolbarKey) -> Void

    private static let size = CGSize(width: 52, height: 46)

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) { cap(.backspace); cap(.up); cap(.esc) }
            HStack(spacing: 6) { cap(.left); cap(.enter); cap(.right) }
            HStack(spacing: 6) { gap; cap(.down); gap }
        }
        .padding(8)
        .background(SwiftUI.Color(theme.interface.elevated).opacity(0.94), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }

    /// One key of the pad.
    private func cap(_ key: ToolbarKey) -> some View {
        KeyCap(title: key.title, symbol: key.symbol, name: key.name, repeats: key.repeats, size: Self.size) { press(key) }
    }

    /// An empty place in the pad.
    private var gap: some View {
        SwiftUI.Color.clear.frame(width: Self.size.width, height: Self.size.height)
    }
}

// MARK: - Lists

/// A pop-up list of chips over the terminal, with its name and a close button on top. A long
/// list scrolls.
private struct ChipPanel<Content: View>: View {
    @Environment(\.theme) private var theme
    let title: String
    /// The least width of a chip, which decides how many fit in a row.
    var chipWidth: CGFloat = 100
    let close: () -> Void
    @ViewBuilder var content: Content
    /// The height of all the chips. The list is that tall, up to a limit, and scrolls past it.
    @State private var gridHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: CGFloat(theme.metrics.uiFontSize) - 3, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .accessibilityLabel("Close")
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: chipWidth), spacing: 8)], spacing: 8) { content }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { gridHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(gridHeight, 52), 250))
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }
}

/// One chip of a pop-up list: what it sends on top, and what that does under it.
private struct Chip<Menu: View>: View {
    @Environment(\.theme) private var theme
    let top: String
    let bottom: String
    let action: () -> Void
    @ViewBuilder var menu: Menu

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: 3) {
                Text(top)
                    .font(.system(size: CGFloat(theme.metrics.uiFontSize) - 1, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                Text(bottom)
                    .font(.system(size: CGFloat(theme.metrics.uiFontSize) - 4))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(SwiftUI.Color(theme.interface.textPrimary).opacity(theme.isDark ? 0.07 : 0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu { menu }
    }
}

extension Chip where Menu == EmptyView {
    /// A chip with nothing more to do on a long press.
    init(top: String, bottom: String, action: @escaping () -> Void) {
        self.init(top: top, bottom: bottom, action: action) { EmptyView() }
    }
}

/// The commands of the program in the pane: Claude Code, Codex, or a shell. For Claude Code
/// the most used commands come first, then the person's own commands and skills, then the
/// rest. A long press adds a command to the toolbar, or takes it off.
private struct CommandPanel: View {
    @EnvironmentObject private var model: MobileModel
    @ObservedObject private var setup = KeyToolbarSetup.shared
    let machineID: String
    let terminal: CoreTerminal
    let composer: ChatComposer
    let close: () -> Void
    let run: (AgentCommand) -> Void
    @State private var found: [SlashCommand] = []

    var body: some View {
        let program = Self.program(in: terminal, model: model)
        ChipPanel(title: program.name, close: close) {
            ForEach(commands(program)) { command in
                Chip(top: command.text, bottom: command.detail) { run(command) } menu: {
                    let on = setup.has(text: command.text)
                    Button(on ? "Remove from Toolbar" : "Add to Toolbar", systemImage: on ? "minus.circle" : "plus.circle") {
                        setup.toggle(command: command)
                    }
                }
            }
        }
        .task {
            guard program == .claude else { return }
            found = composer.allCommands
            await composer.load(session: model.session(machineID), folder: terminal.currentDirectory)
            found = composer.allCommands
        }
    }

    /// The program that runs in a terminal.
    static func program(in terminal: CoreTerminal, model: MobileModel) -> PaneProgram {
        if model.claudeProcess(in: terminal) != nil { return .claude }
        let codex = terminal.foreground?.argv.contains { ($0 as NSString).lastPathComponent == "codex" } == true
        return codex || terminal.status?.app == "codex" ? .codex : .shell
    }

    /// The program's commands in the order the list shows them.
    private func commands(_ program: PaneProgram) -> [AgentCommand] {
        guard program == .claude else { return program.commands }
        let common = program.commands
        let known = Set(common.map(\.text))
        let more = found
            .filter { !known.contains("/" + $0.name) }
            .sorted { ($0.source == .builtIn ? 1 : 0, $0.name) < ($1.source == .builtIn ? 1 : 0, $1.name) }
            .map { AgentCommand(text: "/" + $0.name, detail: $0.description, needsMore: $0.argumentHint.hasPrefix("<")) }
        return common + more
    }
}
