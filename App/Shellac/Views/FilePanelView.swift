//
// FilePanelView.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import ShellacKit
import SwiftUI

/// The panel on the right of the window: the files of the focused terminal's folder, and
/// the changes and the history of the space's git checkout.
struct FilePanelView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var panel: FilePanel
    @ObservedObject var git: GitPanel
    @Environment(\.theme) private var theme
    @FocusState private var searching: Bool

    var body: some View {
        let target = model.fileTarget
        let mode = model.panelMode
        VStack(spacing: 0) {
            if mode == .files {
                if panel.open != nil {
                    FileViewer(panel: panel)
                } else {
                    header
                    searchBox
                    Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                    if panel.query.trimmingCharacters(in: .whitespaces).isEmpty { tree } else { results }
                }
            } else if !git.route.isEmpty {
                GitDetailView(git: git)
            } else {
                header
                GitBranchBar(git: git)
                GitBanners(git: git)
                Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                if mode == .changes { GitChangesView(git: git) } else { GitHistoryView(git: git) }
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
        .font(.system(size: theme.metrics.uiFontSize))
        // The task starts again when the folder changes, so the tree follows the terminal.
        .task(id: "\(target?.machineID ?? "")|\(target?.folder ?? "")") {
            guard let target else { return }
            panel.point(session: model.session(target.machineID), machineID: target.machineID, root: target.folder)
            // Files come and go while agents work, so the open folders are read again and again.
            while !Task.isCancelled {
                await panel.reload()
                try? await Task.sleep(for: .seconds(panel.loaded ? 4 : 1))
            }
        }
        .onChange(of: panel.focusRequests) { _, _ in searching = true }
        .onChange(of: searching) { _, on in panel.searchHasKeyboard = on }
        .onDisappear { panel.searchHasKeyboard = false }
    }

    /// The top line of the panel: the switch between its views where the space is in a
    /// git checkout, and the name of the folder the tree shows.
    private var header: some View {
        HStack(spacing: 6) {
            if git.isRepo {
                PanelSwitch(mode: model.panelMode, changes: git.snapshot?.changes.count ?? 0) { model.showPanel($0) }
            } else {
                Text("Files")
                    .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .padding(.leading, 4)
            }
            Spacer(minLength: 8)
            if model.panelMode == .files {
                Text(panel.root.map { ($0 as NSString).lastPathComponent } ?? "")
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .help(panel.root ?? "")
            }
            IconButton(symbol: "sidebar.right", help: "Hide the Panel  \(Shortcuts.files.label)") { model.toggleFilePanel() }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(height: theme.metrics.tabBarHeight)
    }

    /// The box that finds a file by name.
    private var searchBox: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            TextField("Find a file", text: $panel.query)
                .textFieldStyle(.plain)
                .focused($searching)
                .onSubmit { panel.openMarkedResult() }
                .onKeyPress(.downArrow) { panel.moveResult(1); return .handled }
                .onKeyPress(.upArrow) { panel.moveResult(-1); return .handled }
                .onKeyPress(.escape) {
                    // The first press empties the box. The next one gives the keys back to the terminal.
                    if panel.query.isEmpty { model.focusCurrentPane() } else { panel.query = "" }
                    return .handled
                }
            if panel.indexing { ProgressView().controlSize(.mini) }
            if !panel.query.isEmpty {
                Button { panel.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(SwiftUI.Color(theme.interface.hover), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 1))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    /// The folders and files, with open folders showing what is in them.
    @ViewBuilder private var tree: some View {
        if panel.rows.isEmpty {
            note(!panel.loaded ? "Reading…" : panel.rootMissing ? "This folder could not be read." : "This folder is empty.")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(panel.rows) { row in
                        FileRow(symbol: row.isDirectory ? "folder" : "doc", title: row.name, detail: nil, depth: row.depth,
                                chevron: row.isDirectory ? row.isExpanded : nil, marked: false, path: row.path, relative: panel.relative(row.path)) {
                            if row.isDirectory { panel.toggle(row.path) } else { panel.openFile(row.path) }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    /// The files that fit the search text.
    @ViewBuilder private var results: some View {
        if panel.results.isEmpty {
            note(panel.indexing ? "Looking…" : "No file fits “\(panel.query)”.")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(panel.results.enumerated()), id: \.element) { index, path in
                            let folder = (path as NSString).deletingLastPathComponent
                            FileRow(symbol: "doc", title: (path as NSString).lastPathComponent, detail: folder.isEmpty ? nil : folder, depth: 0,
                                    chevron: nil, marked: index == panel.selectedResult, path: (panel.root ?? "") + "/" + path, relative: path) {
                                panel.openResult(path)
                            }
                            .id(path)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .onChange(of: panel.selectedResult) { _, index in
                    if panel.results.indices.contains(index) { proxy.scrollTo(panel.results[index]) }
                }
            }
        }
    }

    /// One quiet line in place of a list that has nothing to show.
    private func note(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// One line of the tree or of the search results.
struct FileRow: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let title: String
    let detail: String?
    let depth: Int
    /// Nil for a file. For a folder: true when it is open.
    let chevron: Bool?
    let marked: Bool
    let path: String
    let relative: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .rotationEffect(.degrees(chevron == true ? 90 : 0))
                .opacity(chevron == nil ? 0 : 1)
                .frame(width: 10)
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Image(systemName: symbol)
                .font(.system(size: 11))
                .frame(width: 16)
                .foregroundStyle(SwiftUI.Color(chevron == nil ? theme.interface.textTertiary : theme.interface.accent))
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            if let detail {
                Text(detail)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .font(.system(size: theme.metrics.uiFontSize - 2))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8 + CGFloat(depth) * 14)
        .padding(.trailing, 8)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius)
                .fill(SwiftUI.Color(marked ? theme.interface.selection : theme.interface.hover).opacity(marked || hovering ? 1 : 0))
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .contextMenu {
            Button("Copy Path") { copy(path) }
            Button("Copy Path from This Folder") { copy(relative) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Puts text on the clipboard.
    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The open file, read-only. It shows in the panel, or over the panes when made large.
struct FileViewer: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var panel: FilePanel
    @Environment(\.theme) private var theme

    var body: some View {
        if let file = panel.open {
            VStack(spacing: 0) {
                bar(file)
                Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                content(file)
            }
            .background(SwiftUI.Color(theme.terminal.background))
            // Escape goes one step back: from large to the panel, from the panel to the tree.
            .background {
                Button("") { if panel.fullScreen { panel.fullScreen = false } else { panel.closeFile() } }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The line over the file: back, its name and folder, and the button that makes it large.
    private func bar(_ file: FilePanel.OpenFile) -> some View {
        let folder = (panel.relative(file.path) as NSString).deletingLastPathComponent
        return HStack(spacing: 6) {
            IconButton(symbol: "chevron.left", help: "Back to Files") { panel.closeFile() }
            Text(file.name)
                .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Text(folder)
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Spacer(minLength: 8)
            if case .text(_, let shown, let total) = file.content, total > shown {
                Text("First \(shown.formatted()) of \(total.formatted()) lines")
                    .lineLimit(1)
                    .font(.system(size: theme.metrics.uiFontSize - 2))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
            IconButton(
                symbol: panel.fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                help: panel.fullScreen ? "Back to the Panel  esc" : "Make the File Large"
            ) { panel.fullScreen.toggle() }
        }
        .padding(.horizontal, 6)
        .frame(height: theme.metrics.tabBarHeight)
        .background(SwiftUI.Color(theme.interface.window))
        .help(file.path)
    }

    /// The file's text or picture, or a line that says why there is none.
    @ViewBuilder private func content(_ file: FilePanel.OpenFile) -> some View {
        switch file.content {
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .text(let text, _, _):
            CodeView(text: text, serial: file.serial, theme: theme, fontSize: model.settings.terminalFontSize)
        case .picture(let image):
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 8) {
                Image(systemName: "doc.questionmark")
                    .font(.system(size: 24, weight: .light))
                Text(message)
            }
            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The text view of the file viewer. It is its own type so that key handlers can tell it
/// from a box the person types in.
final class CodeTextView: NSTextView {}

/// The strip of line numbers beside the code. It reads the text view's layout, so a
/// number is always level with its line.
final class LineGutter: NSView {
    weak var textView: NSTextView?
    /// Where each line starts in the text, counted the way NSString counts.
    var lineStarts: [Int] = [0]
    var font: NSFont = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    var color: NSColor = .secondaryLabelColor
    var background: NSColor = .clear

    override var isFlipped: Bool { true }

    /// The width the strip needs for the largest line number.
    var wantedWidth: CGFloat {
        let digits = max(String(lineStarts.count).count, 2)
        return ceil(("8" as NSString).size(withAttributes: [.font: font]).width) * CGFloat(digits) + 22
    }

    /// Draws the numbers of the lines that are on screen.
    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let length = textView.string.utf16.count
        let visible = textView.visibleRect
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let first = layout.characterIndexForGlyph(at: glyphs.location)
        // The last line start at or before the first visible character.
        var low = 0, high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= first { low = middle } else { high = middle - 1 }
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        var line = low
        while line < lineStarts.count {
            let start = lineStarts[line]
            guard start < length else { break }
            let rect = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
            let y = convert(NSPoint(x: 0, y: rect.minY + textView.textContainerOrigin.y), from: textView).y
            if y > bounds.maxY { break }
            let label = "\(line + 1)" as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: bounds.width - size.width - 10, y: y + (rect.height - size.height) / 2), withAttributes: attributes)
            line += 1
        }
    }
}

/// The code and its line numbers, side by side.
final class CodeContainer: NSView {
    let scroll = NSScrollView()
    let gutter = LineGutter()
    let textView: CodeTextView

    /// Builds the text view with the classic text system, which the line numbers read from.
    override init(frame: NSRect) {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        // Lines are never wrapped, so the container is as wide as a line can be.
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layout.allowsNonContiguousLayout = true
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        textView = CodeTextView(frame: .zero, textContainer: container)
        super.init(frame: frame)

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.autoresizingMask = []
        textView.textContainerInset = NSSize(width: 8, height: 8)

        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        gutter.textView = textView
        addSubview(scroll)
        addSubview(gutter)
        // The numbers move with the text, so the strip is drawn again on every scroll.
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Gives the strip its width and the code the rest.
    override func layout() {
        super.layout()
        let width = gutter.wantedWidth
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        scroll.frame = NSRect(x: width, y: 0, width: max(bounds.width - width, 0), height: bounds.height)
    }

    /// Draws the line numbers again after a scroll.
    @objc private func scrolled() { gutter.needsDisplay = true }
}

/// Shows styled code with line numbers. The text can be selected and copied, not changed.
struct CodeView: NSViewRepresentable {
    let text: NSAttributedString
    /// Changes when another file is shown, and not when the colors of the same file arrive.
    let serial: Int
    let theme: Theme
    let fontSize: Double

    /// Remembers what the view shows, so an update with the same text does nothing.
    final class Coordinator {
        var shown: NSAttributedString?
        var serial = -1
    }

    /// Creates the memory of what is shown.
    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Creates the empty code view.
    func makeNSView(context: Context) -> CodeContainer { CodeContainer(frame: .zero) }

    /// Puts new text in the view. It goes back to the top only for another file.
    func updateNSView(_ view: CodeContainer, context: Context) {
        view.gutter.font = .monospacedDigitSystemFont(ofSize: max(fontSize - 2, 9), weight: .regular)
        view.gutter.color = NSColor(hex: theme.interface.textTertiary)
        view.gutter.background = NSColor(hex: theme.terminal.background)
        view.textView.selectedTextAttributes = [.backgroundColor: NSColor(hex: theme.terminal.selection)]
        if context.coordinator.shown !== text {
            let string = text.string as NSString
            var starts = [0]
            string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
                let next = NSMaxRange(enclosing)
                if next < string.length { starts.append(next) }
            }
            view.gutter.lineStarts = starts
            view.textView.textStorage?.setAttributedString(text)
            view.needsLayout = true
            if context.coordinator.serial != serial {
                view.textView.scroll(.zero)
                view.textView.setSelectedRange(NSRange(location: 0, length: 0))
            }
            context.coordinator.shown = text
            context.coordinator.serial = serial
        }
        view.gutter.needsDisplay = true
    }
}

/// The line between the panes and the file panel. A drag on it changes the panel's width.
struct FilePanelDivider: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    /// The width while a drag is going on. It is saved when the drag ends.
    @Binding var liveWidth: Double?

    var body: some View {
        Rectangle()
            .fill(SwiftUI.Color(theme.interface.divider))
            .frame(width: 1)
            .frame(width: 7)
            .background(SwiftUI.Color(theme.terminal.background))
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in liveWidth = FilePanelDivider.clamp(model.state.filePanelWidth - value.translation.width) }
                    .onEnded { _ in
                        if let liveWidth { model.state.filePanelWidth = liveWidth }
                        liveWidth = nil
                    }
            )
    }

    /// Keeps the panel wide enough to read and narrow enough to leave room for the panes.
    static func clamp(_ width: Double) -> Double { min(max(width, 200), 900) }
}
