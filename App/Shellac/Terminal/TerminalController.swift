//
// TerminalController.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import ShellacKit
import SwiftTerm

/// The terminal view used in panes. It adds what the app needs on top of the library's view:
/// telling the app when it gains focus, and pasting images and files.
final class PaneTerminalView: TerminalView {
    var onFocus: (() -> Void)?
    var onPasteFiles: (([URL]) -> Void)?
    var onPasteImage: ((Data) -> Void)?
    var onMoveToWindow: (() -> Void)?
    /// Builds the pane's menu for a right-click.
    var onMenu: (() -> NSMenu?)?
    /// Shows a picture the program drew, by its id and the shown row that was clicked. False
    /// when there is no such picture.
    var onPictureClick: ((UInt32, Int) -> Bool)?
    /// True when the program has drawn pictures, so a click is worth checking for one.
    var hasPictures = false
    /// True from a click that opened a picture until the button comes up, so the rest of
    /// that click does not reach the program or start a selection.
    private var swallowingClick = false

    /// When true, a right-click goes to the program in the terminal, for programs that
    /// have their own right-click menu. Control with a right-click still opens the pane's menu.
    var sendsRightClicks = false

    /// True when this right-click belongs to the program and not to the pane's menu.
    private func passes(_ event: NSEvent) -> Bool {
        sendsRightClicks && !event.modifierFlags.contains(.control)
    }

    /// Opens the pane's menu, or hands the click to the program. The click also moves the
    /// keyboard to this pane, so the menu and the menu bar act on the same pane.
    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if passes(event) { return super.rightMouseDown(with: event) }
        if let menu = onMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    /// A plain click on a picture the program drew opens it large. Any other click goes to
    /// the terminal as usual.
    override func mouseDown(with event: NSEvent) {
        if hasPictures, event.clickCount == 1,
           event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
           let hit = picture(at: event), onPictureClick?(hit.id, hit.row) == true {
            window?.makeFirstResponder(self)
            swallowingClick = true
            return
        }
        super.mouseDown(with: event)
    }

    /// The drag of a click that opened a picture is not a selection.
    override func mouseDragged(with event: NSEvent) {
        if !swallowingClick { super.mouseDragged(with: event) }
    }

    /// Ends a click; the end of one that opened a picture goes nowhere.
    override func mouseUp(with event: NSEvent) {
        if swallowingClick {
            swallowingClick = false
            return
        }
        super.mouseUp(with: event)
    }

    /// The id of the picture under the mouse and the shown row it was hit in, or nil when there
    /// is none. The view's rows run from its top, while the mouse is measured from its bottom.
    private func picture(at event: NSEvent) -> (id: UInt32, row: Int)? {
        let point = convert(event.locationInWindow, from: nil)
        let fromTop = CGPoint(x: point.x, y: isFlipped ? point.y : bounds.height - point.y)
        guard let cell = cell(at: fromTop, top: 0), let id = pictureID(column: cell.column, row: cell.row) else { return nil }
        return (id, cell.row)
    }

    /// The program must not get the end of a click whose start it never saw.
    override func rightMouseUp(with event: NSEvent) {
        if passes(event) { super.rightMouseUp(with: event) }
    }

    /// The program must not get a drag whose start it never saw.
    override func rightMouseDragged(with event: NSEvent) {
        if passes(event) { super.rightMouseDragged(with: event) }
    }

    /// The menu for a right-click that the program did not take, because it does not
    /// read the mouse.
    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }

    /// Tells the controller the view is now on screen (or off it), which is when it can
    /// know its real size and attach.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onMoveToWindow?()
    }

    /// Reports focus so the app knows which pane the person is working in. The library
    /// sets this whenever the view gains or loses the keyboard.
    override var hasFocus: Bool {
        get { super.hasFocus }
        set {
            super.hasFocus = newValue
            if newValue { onFocus?() }
        }
    }

    /// Pastes text as usual. Files and images cannot be typed into a terminal, so they are
    /// handed to the app, which puts them on the terminal's machine and types their paths.
    override func paste(_ sender: Any) {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            onPasteFiles?(urls)
            return
        }
        if board.string(forType: .string) == nil {
            if let png = board.data(forType: .png) {
                onPasteImage?(png)
                return
            }
            if let tiff = board.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                onPasteImage?(png)
                return
            }
        }
        super.paste(sender)
    }
}

/// A menu item that runs a closure, so a menu can be built from a list of actions.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    /// Makes an item with a title, a symbol and what it does.
    init(title: String, symbol: String, key: String = "", shift: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    required init(coder: NSCoder) { fatalError("not used") }

    /// Runs the item's action.
    @objc private func run() { handler() }
}

/// Owns one pane's terminal view and its stream to Core. It attaches when the pane has a
/// terminal, re-attaches after a reconnect, and passes keys, output and size both ways.
@MainActor
final class TerminalController: NSObject, TerminalViewDelegate {
    let machineID: String
    let paneID: String
    let view: PaneTerminalView
    /// The container that shows the terminal view now. The newest one made for this pane.
    weak var host: NSView?
    private weak var model: AppModel?
    private var stream: TerminalStream?
    private var attachedAddress: String?
    private var attachedEpoch = -1
    private var attaching = false
    private var retry: DispatchWorkItem?
    /// Rises on every attach, so output from a stream that was replaced is dropped.
    private var generation = 0
    /// The pictures the program drew, which Core leaves out when it repaints after an attach.
    private let pictures = TerminalPictures()
    /// The terminal the kept pictures came from.
    private var picturesAddress: String?
    /// True from an attach until its repaint arrives, when the kept pictures are drawn again.
    private var replayPictures = false
    /// The full-size pictures pasted here, since the program draws only small copies of them.
    private let pasted = PastedPictures()

    /// Creates the view for a pane. Nothing is attached until `sync()` finds a terminal.
    init(model: AppModel, machineID: String, paneID: String) {
        self.model = model
        self.machineID = machineID
        self.paneID = paneID
        var options = TerminalOptions.default
        options.scrollback = model.settings.scrollbackLines
        // The view starts with no size, so its first real layout always reports a size change.
        view = PaneTerminalView(frame: .zero, font: nil, options: options)
        super.init()
        view.terminalDelegate = self
        // The app draws its own mark on the focused pane, so the system ring is not wanted.
        view.focusRingType = .none
        // A link is underlined and gets the hand pointer under the mouse, and one click opens it.
        view.linkHighlightMode = .hover
        view.onFocus = { [weak self] in
            guard let self else { return }
            self.model?.paneFocused(machineID: self.machineID, paneID: self.paneID)
            self.stream?.setFocus(true)
        }
        view.onMenu = { [weak self] in self?.menu() }
        view.onPasteImage = { [weak self] data in
            self?.pasted.add(data)
            self?.upload(name: "pasted-image.png", data: data)
        }
        view.onPasteFiles = { [weak self] urls in self?.pasteFiles(urls) }
        view.onPictureClick = { [weak self] id, row in self?.showPicture(id, row: row) ?? false }
        view.onMoveToWindow = { [weak self] in
            // Layout runs after the view is added, so the size is only right on the next turn.
            DispatchQueue.main.async {
                self?.sync()
                self?.takeFocusIfCurrent()
            }
        }
        applyAppearance()
    }

    /// The terminal grid the view currently fits, as last reported by the view.
    private(set) var gridSize: (cols: Int, rows: Int) = (80, 25)

    /// Takes keyboard focus when this pane is the one the person is on. A pane's view can
    /// come on screen after the model picked it, so the view must ask for the focus itself.
    /// A text field that is being typed in keeps the focus.
    private func takeFocusIfCurrent() {
        guard let window = view.window, !(window.firstResponder is NSText) else { return }
        if model?.isCurrentPane(machineID: machineID, paneID: paneID) == true { focus() }
    }

    /// Gives the terminal keyboard focus.
    func focus() {
        guard let window = view.window, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }

    /// Applies the theme's colors and the person's font to the terminal.
    func applyAppearance() {
        guard let model else { return }
        let colors = model.theme.terminal
        view.nativeBackgroundColor = NSColor(hex: colors.background)
        view.nativeForegroundColor = NSColor(hex: colors.foreground)
        view.caretColor = NSColor(hex: colors.cursor)
        view.selectedTextBackgroundColor = NSColor(hex: colors.selection)
        view.installColors(colors.ansi.map { hex in
            let c = hex.rgba
            return SwiftTerm.Color(red: UInt16(c.r * 65535), green: UInt16(c.g * 65535), blue: UInt16(c.b * 65535))
        })
        let size = CGFloat(model.settings.terminalFontSize)
        let font = NSFont(name: model.settings.terminalFontName, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        if view.font != font { view.font = font }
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
        // A pane that has never been shown does not know its size yet. Attaching at a guessed
        // size would make the program redraw twice, so it waits until it is on screen.
        guard view.window != nil, view.bounds.width > 20 else { return }
        attach(to: terminal.address, session: session)
    }

    /// Opens a stream to the terminal and starts drawing its output.
    private func attach(to address: String, session: MachineSession) {
        guard !attaching else { return }
        attaching = true
        retry?.cancel()
        detach()
        generation += 1
        let mine = generation
        let epoch = session.epoch
        let size = gridSize
        let colors = model?.theme.terminal
        let display = view.coreDisplay(
            foreground: colors?.foreground.rgbHex ?? "#ffffff",
            background: colors?.background.rgbHex ?? "#000000",
            cursor: colors?.cursor.rgbHex ?? "#ffffff",
            scale: view.window?.backingScaleFactor ?? 2)
        Task { @MainActor in
            defer { self.attaching = false }
            do {
                let stream = try await session.attach(address, cols: size.cols, rows: size.rows, history: self.model?.settings.scrollbackLines ?? 2000, display: display)
                guard mine == self.generation else { stream.close(); return }
                // Core repaints the whole screen and history, so the old contents are cleared first.
                self.view.resetToInitialState()
                if self.picturesAddress != address {
                    self.pictures.removeAll()
                    self.pasted.removeAll()
                    self.picturesAddress = address
                    self.view.hasPictures = false
                }
                self.replayPictures = true
                self.stream = stream
                self.attachedAddress = address
                self.attachedEpoch = epoch
                stream.onEvent { [weak self] event in
                    DispatchQueue.main.async { self?.receive(event, generation: mine) }
                }
                // The view may have been resized while the attach was in flight.
                let now = self.gridSize
                if now.cols != size.cols || now.rows != size.rows { stream.resize(cols: now.cols, rows: now.rows) }
                if self.view.window?.firstResponder === self.view { stream.setFocus(true) }
            } catch {
                // A kept terminal that just lost its shell refuses attaches until Core restarts it.
                self.scheduleRetry()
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
            pictures.feed(data)
            view.feed(byteArray: [UInt8](data)[...])
            view.hasPictures = !pictures.isEmpty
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
            scheduleRetry()
        }
    }

    /// Closes the stream. The terminal keeps running in Core.
    private func detach() {
        stream?.close()
        stream = nil
        attachedAddress = nil
    }

    /// Releases everything when the pane is gone.
    func shutdown() {
        retry?.cancel()
        generation += 1
        detach()
        view.removeFromSuperview()
    }

    /// The menu for a right-click in this pane: copy and paste, then the pane's own actions.
    private func menu() -> NSMenu? {
        guard let model else { return nil }
        let menu = NSMenu()
        let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        copy.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        paste.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        for item in [copy, paste] {
            item.target = view
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let pass = ActionMenuItem(title: "Send Right-Clicks to the Program", symbol: "cursorarrow.click.2") { [weak self] in
            self?.view.sendsRightClicks.toggle()
        }
        pass.state = view.sendsRightClicks ? .on : .off
        pass.toolTip = "For programs with their own right-click menu, such as Lazygit. Hold Control and right-click to get this menu."
        menu.addItem(pass)
        if view.sendsRightClicks {
            let hint = NSMenuItem(title: "Hold ⌃ and right-click for this menu", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        menu.addItem(.separator())
        for action in model.paneActions(machineID: machineID, paneID: paneID) {
            guard let action else { menu.addItem(.separator()); continue }
            menu.addItem(ActionMenuItem(title: action.title, symbol: action.symbol, key: action.key ?? "", shift: action.shift, handler: action.action))
        }
        return menu
    }

    // MARK: - Pictures

    /// Shows a picture the program drew, large, after a click on it: the full-size original
    /// when it was pasted here, else the small copy the program drew. The small copy gives way
    /// to the file it was made from, when the text above it names that file. False when the app
    /// did not keep that picture, so the click goes on to the terminal.
    private func showPicture(_ id: UInt32, row: Int) -> Bool {
        guard let model, let drawn = pictures.picture(placeholderID: id)?.makeImage() else { return false }
        if let original = pasted.original(of: drawn) {
            model.preview(screenImage(original))
            return true
        }
        let paths = view.picturePaths(aboveRow: row)
        guard !paths.isEmpty, let session = model.session(machineID) else {
            model.preview(screenImage(drawn))
            return true
        }
        let folder = model.terminal(machineID: machineID, paneID: paneID)?.currentDirectory
        let shown = model.preview(screenImage(drawn), loading: true)
        Task { @MainActor in
            let original = await PictureFiles.original(of: drawn, paths: paths, folder: folder, session: session)
            model.finishPreview(shown, image: original.map { self.screenImage($0.image) }, name: original?.name)
        }
        return true
    }

    /// A picture at the size it has on this pane's screen.
    private func screenImage(_ picture: CGImage) -> NSImage {
        // Its pixels are taken as screen pixels, so a screenshot shows at the size it had on screen.
        let scale = view.window?.backingScaleFactor ?? 2
        let size = NSSize(width: CGFloat(picture.width) / scale, height: CGFloat(picture.height) / scale)
        return NSImage(cgImage: picture, size: size)
    }

    // MARK: - Pasting files and images

    /// Sends bytes to the terminal's machine and pastes the resulting path, which is how an
    /// agent on another machine is given a screenshot.
    private func upload(name: String, data: Data) {
        Task { @MainActor in await self.uploadAndPaste(name: name, data: data) }
    }

    /// Puts one file on the terminal's machine and pastes its path. Errors are shown to the person.
    private func uploadAndPaste(name: String, data: Data) async {
        guard let model, let session = model.session(machineID), let address = attachedAddress else { return }
        guard data.count <= 8 * 1024 * 1024 else {
            model.errorMessage = "“\(name)” is larger than 8 MB and cannot be pasted."
            return
        }
        do {
            let path = try await session.putFile(terminal: address, name: name, data: data)
            pastePath(path)
        } catch {
            model.report(error)
        }
    }

    /// Pastes files: on this Mac their paths are pasted as they are; for a remote machine the
    /// files are sent there first. One at a time, so an agent reads each picture before the next.
    private func pasteFiles(_ urls: [URL]) {
        guard let model else { return }
        let isLocal = model.machine(machineID)?.isLocal == true
        for url in urls { pasted.add(contentsOf: url) }
        Task { @MainActor in
            for (index, url) in urls.enumerated() {
                if index > 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
                if isLocal {
                    self.pastePath(url.path)
                } else if let data = try? Data(contentsOf: url) {
                    await self.uploadAndPaste(name: url.lastPathComponent, data: data)
                }
            }
        }
    }

    /// Pastes a path into the program, quoted when it has characters a shell would split on.
    /// It must arrive as a paste and not as typed keys: Claude Code attaches a picture only
    /// when its path is pasted.
    private func pastePath(_ path: String) {
        guard stream != nil else { return }
        let safe = path.allSatisfy { $0.isLetter || $0.isNumber || "/._-~+".contains($0) }
        let text = safe ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        view.pasteText(text + " ")
    }

    /// Pastes text into the program the way a terminal pastes it: marked as one paste, so the
    /// program takes it as a block and not as keys. False when the terminal is not attached.
    func paste(_ text: String) -> Bool {
        guard let stream else { return false }
        stream.send(Data(("\u{1b}[200~" + text + "\u{1b}[201~").utf8))
        return true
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
    }

    // MARK: - TerminalViewDelegate

    /// The view's grid changed; Core is told so the program redraws at the new size.
    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated {
            gridSize = (max(newCols, 2), max(newRows, 2))
            stream?.resize(cols: newCols, rows: newRows)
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

    /// Opens a clicked link in the default app.
    nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link) else { return }
        DispatchQueue.main.async { [weak self] in self?.model?.openLink(url) }
    }

    /// The bell is silent; agent state is shown by status marks and notifications instead.
    nonisolated func bell(source: TerminalView) {}

    /// A program asked to put text on the clipboard.
    nonisolated func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8) else { return }
        DispatchQueue.main.async {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    /// Inline-image content is not handled yet.
    nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

    /// Nothing to do when a range of rows is redrawn.
    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
