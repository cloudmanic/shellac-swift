//
// PaneTerminal.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftTerm
import SwiftUI
import UIKit

/// The terminal view used in panes. It tells its owner when it comes on screen and when it
/// takes the keyboard, which the library's view does not report.
final class PaneTerminalView: TerminalView {
    var onMoveToWindow: (() -> Void)?
    var onFocus: (() -> Void)?
    var onBlur: (() -> Void)?
    var onPastePictures: (([UIImage]) -> Void)?

    /// The view only knows its real size once it is on screen, which is when it can attach.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        onMoveToWindow?()
    }

    /// Reports that the person stopped typing in this pane.
    override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave { onBlur?() }
        return gave
    }

    /// Pastes text as usual. A picture cannot be typed into a terminal, so it is handed to
    /// the owner, which puts it on the terminal's machine and types its path.
    override func paste(_ sender: Any?) {
        guard ClipboardPictures.waiting else { return super.paste(sender) }
        let pictures = ClipboardPictures.take()
        if !pictures.isEmpty { onPastePictures?(pictures) }
    }

    /// Reports that the person is now typing in this pane.
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?() }
        return took
    }
}

/// Owns one pane's terminal view and its stream to Core. It attaches while the pane is on
/// screen, re-attaches after a reconnect, and passes keys, output and size both ways.
///
/// A phone screen is small, and a terminal has one size for every device that shows it. So
/// the stream is closed when the view leaves the screen, and a chat message is typed through
/// a stream that keeps the terminal's size as it is.
@MainActor
final class PaneTerminal: NSObject, TerminalViewDelegate, UIGestureRecognizerDelegate {
    let machineID: String
    let paneID: String
    let view: PaneTerminalView
    /// This terminal's name at the volume buttons.
    private let volumeID = UUID()
    /// The newest place on screen that was made for this terminal.
    weak var host: UIView?
    private weak var model: MobileModel?
    private var stream: TerminalStream?
    private var attachedAddress: String?
    private var attachedEpoch = -1
    /// True when the stream was opened for typing only, at a size that is not the view's.
    private var typingOnly = false
    private var attachTask: Task<Void, Never>?
    private var retry: DispatchWorkItem?
    private var release: DispatchWorkItem?
    /// Rises on every attach, so output from a stream that was replaced is dropped.
    private var generation = 0
    /// True while the app is off the screen, when no stream is to be opened for drawing.
    private var suspended = false
    /// The terminal grid the view currently fits, as last reported by the view.
    private(set) var gridSize: (cols: Int, rows: Int) = (80, 25)
    /// The text size when the pinch began, or nil when no pinch is under way.
    private var pinchStart: Double?
    /// The card in the middle of the pane that shows the text size during a pinch.
    private let sizeBubble = TextSizeBubble()
    /// The smallest and largest text sizes, the same as the stepper in settings.
    static let fontSizes: ClosedRange<Double> = 8...24
    /// The pictures the program drew, which Core leaves out when it repaints after an attach.
    private let pictures = TerminalPictures()
    /// The terminal the kept pictures came from.
    private var picturesAddress: String?
    /// True from an attach until its repaint arrives, when the kept pictures are drawn again.
    private var replayPictures = false
    /// The full-size pictures pasted here, since the program draws only small copies of them.
    private let pasted = PastedPictures()
    /// The tap that opens a picture large.
    private var pictureTap: UITapGestureRecognizer?

    /// Creates the view for a pane. Nothing is attached until the view is on screen.
    init(model: MobileModel, machineID: String, paneID: String) {
        self.model = model
        self.machineID = machineID
        self.paneID = paneID
        var options = TerminalOptions.default
        options.scrollback = min(model.settings.scrollbackLines, 2000)
        view = PaneTerminalView(frame: .zero, font: nil, options: options)
        // The host keeps the terminal clear of the screen's edges, so the scroll view must not
        // add room of its own for them.
        view.contentInsetAdjustmentBehavior = .never
        // The key toolbar under the terminal holds the keys a phone keyboard lacks, so the
        // keyboard has no bar of its own.
        view.inputAccessoryView = nil
        super.init()
        view.terminalDelegate = self
        view.onFocus = { [weak self] in
            guard let self else { return }
            self.model?.paneFocused(machineID: self.machineID, paneID: self.paneID)
            self.stream?.setFocus(true)
            // The volume buttons are the Up and Down arrows, which go through what was typed
            // before in an agent and in a shell.
            VolumeKeys.shared.take(self.volumeID) { [weak self] by in
                if by < 0 { self?.view.sendKeyUp() } else { self?.view.sendKeyDown() }
            }
        }
        view.onBlur = { [weak self] in
            guard let self else { return }
            VolumeKeys.shared.release(self.volumeID)
        }
        view.onPastePictures = { [weak self] pictures in self?.pastePictures(pictures) }
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedPicture(_:)))
        tap.delegate = self
        view.addGestureRecognizer(tap)
        pictureTap = tap
        view.onMoveToWindow = { [weak self] in
            // Layout runs after the view is added, so the size is only right on the next turn.
            DispatchQueue.main.async { self?.screenChanged() }
        }
        applyAppearance()
    }

    /// Applies the theme's colors and the person's text size to the terminal.
    func applyAppearance() {
        guard let model else { return }
        let colors = model.theme.terminal
        view.nativeBackgroundColor = UIColor(SwiftUI.Color(colors.background))
        view.nativeForegroundColor = UIColor(SwiftUI.Color(colors.foreground))
        view.caretColor = UIColor(SwiftUI.Color(colors.cursor))
        view.selectedTextBackgroundColor = UIColor(SwiftUI.Color(colors.selection))
        view.installColors(colors.ansi.map { hex in
            let c = hex.rgba
            return SwiftTerm.Color(red: UInt16(c.r * 65535), green: UInt16(c.g * 65535), blue: UInt16(c.b * 65535))
        })
        view.keyboardAppearance = model.theme.isDark ? .dark : .light
        setFont(size: model.settings.terminalFontSize)
    }

    /// Draws the terminal's text at a size, in points.
    private func setFont(size: Double) {
        let font = UIFont.monospacedSystemFont(ofSize: CGFloat(size), weight: .regular)
        if view.font != font { view.font = font }
    }

    /// Makes the text larger or smaller as two fingers pinch, in whole points, and shows the
    /// size in the middle of the pane. Only this pane changes while the fingers move. When
    /// they lift, the size is saved and every other terminal takes it too.
    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        pinch(state: recognizer.state, scale: Double(recognizer.scale))
    }

    /// Takes one step of a pinch: where it is, and how far the fingers moved since it began.
    func pinch(state: UIGestureRecognizer.State, scale: Double) {
        guard let model else { return }
        switch state {
        case .began:
            pinchStart = model.settings.terminalFontSize
            sizeBubble.show(Int(model.settings.terminalFontSize), in: host)
        case .changed:
            guard let start = pinchStart else { return }
            let size = min(max((start * scale).rounded(), Self.fontSizes.lowerBound), Self.fontSizes.upperBound)
            setFont(size: size)
            sizeBubble.show(Int(size), in: host)
        default:
            guard pinchStart != nil else { return }
            pinchStart = nil
            sizeBubble.hideSoon()
            let size = Double(view.font.pointSize)
            if model.settings.terminalFontSize != size {
                model.settings.terminalFontSize = size
                model.terminalFontChanged()
            }
            // The program was not told of each step, so it learns the final size once.
            if !typingOnly { stream?.resize(cols: gridSize.cols, rows: gridSize.rows) }
        }
    }

    /// Reacts to the view coming on screen or leaving it.
    private func screenChanged() {
        if view.window != nil {
            release?.cancel()
            // A stream that was opened for typing drew at another size, so it is opened again.
            if typingOnly { detach() }
            sync()
        } else {
            VolumeKeys.shared.release(volumeID)
            releaseSoon()
        }
    }

    /// Closes the stream a moment after the view left the screen. The wait covers a view that
    /// is only moved, such as on a turn of the device.
    private func releaseSoon() {
        release?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.view.window == nil else { return }
            self.detach()
        }
        release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    /// Makes the attachment match reality: attach when the pane's terminal appears or the
    /// connection came back, detach when the terminal is gone.
    func sync() {
        guard let model, let session = model.session(machineID) else { return }
        let terminal = model.terminal(machineID: machineID, paneID: paneID)
        guard session.phase == .connected, let terminal else {
            if terminal == nil { detach() }
            return
        }
        if terminal.address == attachedAddress, session.epoch == attachedEpoch, stream != nil { return }
        guard !suspended, view.window != nil, view.bounds.width > 20 else { return }
        attach(to: terminal.address, session: session, size: gridSize, history: min(model.settings.scrollbackLines, 2000), typing: false)
    }

    /// Opens a stream to the terminal and starts drawing its output.
    private func attach(to address: String, session: MachineSession, size: (cols: Int, rows: Int), history: Int, typing: Bool) {
        guard attachTask == nil else { return }
        retry?.cancel()
        detach()
        generation += 1
        let mine = generation
        let epoch = session.epoch
        let colors = model?.theme.terminal
        let display = view.coreDisplay(
            foreground: colors?.foreground.rgbHex ?? "#ffffff",
            background: colors?.background.rgbHex ?? "#000000",
            cursor: colors?.cursor.rgbHex ?? "#ffffff",
            scale: view.window?.screen.scale ?? 3)
        attachTask = Task { @MainActor in
            defer { self.attachTask = nil }
            do {
                let stream = try await session.attach(address, cols: size.cols, rows: size.rows, history: history, display: display)
                guard mine == self.generation else { stream.close(); return }
                // Core repaints the whole screen and history, so the old contents are cleared first.
                self.view.resetToInitialState()
                if self.picturesAddress != address {
                    self.pictures.removeAll()
                    self.pasted.removeAll()
                    self.picturesAddress = address
                }
                self.replayPictures = !typing
                self.stream = stream
                self.attachedAddress = address
                self.attachedEpoch = epoch
                self.typingOnly = typing
                stream.onEvent { [weak self] event in
                    DispatchQueue.main.async { self?.receive(event, generation: mine) }
                }
                guard !typing else { return }
                // The view may have been resized while the attach was in flight.
                let now = self.gridSize
                if now.cols != size.cols || now.rows != size.rows { stream.resize(cols: now.cols, rows: now.rows) }
                if self.view.isFirstResponder { stream.setFocus(true) }
            } catch {
                // A kept terminal that just lost its shell refuses attaches until Core restarts it.
                if !typing { self.scheduleRetry() }
            }
        }
    }

    /// Tries to attach again shortly, for a terminal that is between shells.
    private func scheduleRetry() {
        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sync() }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Handles one stream event on the main thread.
    private func receive(_ event: StreamEvent, generation mine: Int) {
        guard mine == generation else { return }
        switch event {
        case .data(let data):
            // Pictures are kept even from a stream that is only typed through, to draw later.
            pictures.feed(data)
            // Output of a stream that is only typed through is not drawn.
            if !typingOnly { view.feed(byteArray: [UInt8](data)[...]) }
            // The repaint after an attach names pictures by id but does not carry them.
            if replayPictures {
                replayPictures = false
                let again = pictures.replay()
                if !again.isEmpty { view.feed(byteArray: [UInt8](again)[...]) }
            }
            // Credit is returned only after drawing, which is what throttles a flood of output.
            stream?.acknowledge(bytes: data.count)
        case .resize:
            break
        case .closed:
            stream = nil
            attachedAddress = nil
            if view.window != nil { scheduleRetry() }
        }
    }

    /// Closes the stream. The terminal keeps running in Core.
    private func detach() {
        stream?.close()
        stream = nil
        attachedAddress = nil
        typingOnly = false
    }

    /// Closes the stream when the app leaves the screen. Core then gives the terminal back
    /// the size of the other device that shows it, at once and not when iOS ends the connection.
    func suspend() {
        suspended = true
        retry?.cancel()
        release?.cancel()
        detach()
    }

    /// Attaches again when the app is back on the screen.
    func resume() {
        suspended = false
        sync()
    }

    /// Releases everything when the pane is gone.
    func shutdown() {
        retry?.cancel()
        release?.cancel()
        generation += 1
        detach()
        VolumeKeys.shared.release(volumeID)
        view.removeFromSuperview()
    }

    /// Puts the keyboard away, for tests.
    func unfocus() {
        _ = view.resignFirstResponder()
    }

    /// Gives the terminal the keyboard.
    func focus() {
        guard view.window != nil, !view.isFirstResponder else { return }
        _ = view.becomeFirstResponder()
    }

    // MARK: - Typing for the chat

    /// Makes sure there is a stream to type through, and says if there is. With the terminal
    /// off screen the stream is opened at the size the terminal already has, so that a chat
    /// message from a phone does not shrink the terminal on every other device.
    func readyToType() async -> Bool {
        if let attachTask { await attachTask.value }
        guard let model, let session = model.session(machineID), session.phase == .connected,
              let terminal = model.terminal(machineID: machineID, paneID: paneID) else { return false }
        if stream != nil, terminal.address == attachedAddress, session.epoch == attachedEpoch { return true }
        let onScreen = view.window != nil && view.bounds.width > 20
        let size = onScreen ? gridSize : (cols: terminal.cols ?? 100, rows: terminal.rows ?? 30)
        attach(to: terminal.address, session: session, size: size, history: onScreen ? min(model.settings.scrollbackLines, 2000) : 0, typing: !onScreen)
        if let attachTask { await attachTask.value }
        if stream != nil, view.window == nil { releaseSoon() }
        return stream != nil
    }

    /// Pastes text into the program the way a terminal pastes it: marked as one paste, so the
    /// program takes it as a block and not as keys. False when the terminal is not attached.
    func paste(_ text: String) -> Bool {
        guard let stream else { return false }
        stream.send(Data(("\u{1b}[200~" + text + "\u{1b}[201~").utf8))
        return true
    }

    /// Puts pasted pictures on the terminal's machine and pastes the path of each one. An
    /// agent takes a picture's path as the picture, and a shell can use the path in a command.
    /// The path must arrive as a paste and not as typed keys: Claude Code attaches a picture
    /// only when its path is pasted.
    private func pastePictures(_ pictures: [UIImage]) {
        guard let session = model?.session(machineID), let address = attachedAddress else { return }
        let files = pictures.compactMap { ChatAttachment.make(image: $0) }
        for file in files { pasted.add(file.data) }
        Task { @MainActor in
            for file in files {
                guard let path = try? await session.putFile(terminal: address, name: file.name, data: file.data) else { continue }
                guard self.stream != nil else { return }
                self.view.pasteText(path + " ")
                // An agent reads the picture file before it takes the next key.
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }

    /// Presses Control-U, which empties the program's input line. False when the terminal is
    /// not attached.
    func clearLine() -> Bool {
        guard let stream else { return false }
        stream.send(Data("\u{15}".utf8))
        return true
    }

    /// Presses Return in the program.
    func pressReturn() {
        stream?.send(Data("\r".utf8))
        if view.window == nil { releaseSoon() }
    }

    /// Types text as keys, for tests.
    func type(_ text: String) {
        stream?.send(Data(text.utf8))
    }

    // MARK: - Pictures

    /// The id of the picture at a point in the view, or nil when there is none. The view
    /// scrolls, so the shown rows start at the top of its bounds.
    private func pictureID(at point: CGPoint) -> UInt32? {
        guard !pictures.isEmpty, let cell = view.cell(at: point, top: view.bounds.minY) else { return nil }
        return view.pictureID(column: cell.column, row: cell.row)
    }

    /// Opens a tapped picture over the whole screen: the full-size original when it was
    /// pasted here, else the small copy the program drew. The small copy gives way to the file
    /// it was made from, when the text above it names that file.
    @objc private func tappedPicture(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let model, let id = pictureID(at: recognizer.location(in: view)),
              let drawn = pictures.picture(placeholderID: id)?.makeImage() else { return }
        let scale = view.window?.screen.scale ?? 3
        let original = pasted.original(of: drawn)
        let shown = model.showPicture(UIImage(cgImage: original ?? drawn, scale: scale, orientation: .up))
        guard original == nil, let session = model.session(machineID),
              let row = view.cell(at: recognizer.location(in: view), top: view.bounds.minY)?.row else { return }
        let paths = view.picturePaths(aboveRow: row)
        let folder = model.terminal(machineID: machineID, paneID: paneID)?.currentDirectory
        Task { @MainActor in
            guard let file = await PictureFiles.original(of: drawn, paths: paths, folder: folder, session: session) else { return }
            model.replacePicture(shown, with: UIImage(cgImage: file.image, scale: scale, orientation: .up))
        }
    }

    /// The picture tap only looks at touches that land on a picture, so every other tap
    /// reaches the terminal as before.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard recognizer === pictureTap else { return true }
        return pictureID(at: touch.location(in: view)) != nil
    }

    /// The picture tap never stops the terminal's own gestures.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    // MARK: - TerminalViewDelegate

    /// The view's grid changed; Core is told so the program redraws at the new size.
    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated {
            gridSize = (max(newCols, 2), max(newRows, 2))
            // During a pinch the size changes at every step, and an agent redraws its whole
            // screen at each one, so the program is told only when the pinch ends.
            if !typingOnly, pinchStart == nil { stream?.resize(cols: newCols, rows: newRows) }
        }
    }

    /// Keys and terminal replies from the view go to the program.
    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Data(data)
        MainActor.assumeIsolated { stream?.send(bytes) }
    }

    /// Titles come from Core's events, so the view's own title reports are not used.
    nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
    /// Core tracks the working folder, so the view's own reports are not used.
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    /// Nothing to do when the person scrolls.
    nonisolated func scrolled(source: TerminalView, position: Double) {}

    /// Opens a tapped link in the default app.
    nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), url.scheme == "http" || url.scheme == "https" else { return }
        DispatchQueue.main.async { UIApplication.shared.open(url) }
    }

    /// The bell is silent; agent state is shown by status marks instead.
    nonisolated func bell(source: TerminalView) {}

    /// A program asked to put text on the clipboard.
    nonisolated func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8) else { return }
        DispatchQueue.main.async { UIPasteboard.general.string = text }
    }

    /// Inline-image content is not handled.
    nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    /// Nothing to do when a range of rows is redrawn.
    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// A dark rounded card with the terminal's text size in large type, such as "12pt". It sits
/// in the middle of the pane while a pinch changes the size, and fades out after it.
final class TextSizeBubble: UIView {
    private let label = UILabel()
    private var hide: DispatchWorkItem?

    /// Builds the card. It lets touches through, so it never takes the pinch.
    init() {
        super.init(frame: .zero)
        backgroundColor = UIColor.black.withAlphaComponent(0.72)
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        isUserInteractionEnabled = false
        alpha = 0
        label.font = .monospacedSystemFont(ofSize: 40, weight: .semibold)
        label.textColor = .white
        label.textAlignment = .center
        addSubview(label)
    }

    /// The card is made in code only.
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows a size in the middle of a view. The card goes in the pane's host and not in the
    /// terminal view, because the terminal view scrolls and would take the card with it.
    func show(_ size: Int, in container: UIView?) {
        guard let container else { return }
        hide?.cancel()
        if superview !== container { removeFromSuperview(); container.addSubview(self) }
        container.bringSubviewToFront(self)
        label.text = "\(size)pt"
        label.sizeToFit()
        let width = label.bounds.width + 48, height = label.bounds.height + 26
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        center = CGPoint(x: container.bounds.midX, y: container.bounds.midY)
        label.center = CGPoint(x: width / 2, y: height / 2)
        if alpha < 1 { UIView.animate(withDuration: 0.12) { self.alpha = 1 } }
    }

    /// Fades the card out a moment after the pinch ends, so the last size can be read.
    func hideSoon() {
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.25) { self?.alpha = 0 }
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }
}

/// Shows a pane's terminal view in SwiftUI. The view belongs to its controller, which
/// outlives this wrapper, so scrollback survives a change of tab.
struct TerminalSurface: UIViewRepresentable {
    let controller: PaneTerminal
    /// Room kept free under the last line, on top of the margin at the bottom of the screen.
    var bottomExtra: CGFloat = 0

    /// A plain view that holds the terminal view. Where the host runs to the bottom of the
    /// screen, it keeps only a small margin there, so the last line stays clear of the home
    /// indicator without a tall empty band under it.
    final class Host: UIView {
        /// The most room kept under the last line at the bottom of the screen.
        static let bottomMargin: CGFloat = 14
        /// Room kept free under the last line for something drawn over it, such as a handle.
        var extra: CGFloat = 0 {
            didSet { if extra != oldValue { setNeedsLayout() } }
        }

        /// Puts the terminal view in this host, taking it from an older host when needed.
        func embed(_ view: UIView) {
            guard view.superview !== self else { return }
            view.removeFromSuperview()
            view.autoresizingMask = []
            addSubview(view)
            setNeedsLayout()
        }

        /// Sizes the terminal view to the host, less the margin at the bottom of the screen and any
        /// extra room asked for.
        override func layoutSubviews() {
            super.layoutSubviews()
            let margin = min(safeAreaInsets.bottom, Self.bottomMargin) + extra
            subviews.first?.frame = bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: margin, right: 0))
        }

        /// The margin follows the screen's edge, which moves when the device turns.
        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            setNeedsLayout()
        }
    }

    /// Builds the host with the terminal view inside. The newest host owns the terminal view.
    func makeUIView(context: Context) -> Host {
        let host = Host()
        controller.host = host
        host.extra = bottomExtra
        host.embed(controller.view)
        return host
    }

    /// Keeps the terminal view in its host. An older host of the same pane can still get an
    /// update while it leaves the screen, and must not take the terminal view back.
    func updateUIView(_ host: Host, context: Context) {
        host.extra = bottomExtra
        if controller.host === host { host.embed(controller.view) }
    }
}
