//
// FilesScreen.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI
import UIKit

/// The sheet with a space's files: the tree of the folder its terminal is in, a search by
/// name, and a read-only view of a file one step in.
struct FilesScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var panel: FilePanel
    let ref: SpaceRef

    var body: some View {
        let target = model.fileTarget(ref)
        NavigationStack {
            Group {
                if panel.query.trimmingCharacters(in: .whitespaces).isEmpty { tree } else { results }
            }
            .background(SwiftUI.Color(theme.interface.content))
            .navigationTitle(panel.root.map { ($0 as NSString).lastPathComponent } ?? "Files")
            .connectionBar(machineID: ref.machineID)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $panel.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a file")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(isPresented: Binding(get: { panel.open != nil }, set: { if !$0 { panel.closeFile() } })) {
                FileScreen(panel: panel).connectionBar(machineID: ref.machineID)
            }
        }
        .modifier(PageSized())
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
        .onChange(of: "\(theme.name)|\(model.settings.terminalFontSize)", initial: true) { _, _ in
            panel.setStyle(CodeStyle(theme: theme, fontName: model.settings.terminalFontName, fontSize: max(model.settings.terminalFontSize, 12)))
        }
    }

    /// The folders and files, with open folders showing what is in them.
    @ViewBuilder private var tree: some View {
        if panel.rows.isEmpty {
            if !panel.loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    panel.rootMissing ? "Could Not Read This Folder" : "Empty Folder", systemImage: "folder",
                    description: Text(panel.rootMissing ? "The machine did not give its files." : "There are no files here.")
                )
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(panel.rows) { row in
                        MobileFileRow(
                            name: row.name, detail: nil, depth: row.depth, folderOpen: row.isDirectory ? row.isExpanded : nil,
                            path: row.path, relative: panel.relative(row.path)
                        ) {
                            if row.isDirectory { withAnimation(.snappy(duration: 0.2)) { panel.toggle(row.path) } } else { panel.openFile(row.path) }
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
            if panel.indexing {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView.search(text: panel.query)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(panel.results, id: \.self) { path in
                        let folder = (path as NSString).deletingLastPathComponent
                        MobileFileRow(
                            name: (path as NSString).lastPathComponent, detail: folder.isEmpty ? nil : folder, depth: 0, folderOpen: nil,
                            path: (panel.root ?? "") + "/" + path, relative: path
                        ) { panel.openResult(path) }
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }
}

/// One line of the tree or of the search results, tall enough for a finger.
private struct MobileFileRow: View {
    @Environment(\.theme) private var theme
    let name: String
    /// The folder of a search result, shown small under the name.
    let detail: String?
    let depth: Int
    /// Nil for a file. For a folder: true when it is open.
    let folderOpen: Bool?
    let path: String
    let relative: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(folderOpen == true ? 90 : 0))
                    .opacity(folderOpen == nil ? 0 : 1)
                    .frame(width: 12)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                Image(systemName: folderOpen == nil ? FileSymbol.name(for: name) : "folder.fill")
                    .font(.system(size: 16))
                    .frame(width: 24)
                    .foregroundStyle(SwiftUI.Color(folderOpen == nil ? theme.interface.textSecondary : theme.interface.accent))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.system(size: theme.metrics.uiFontSize))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let detail {
                        Text(detail)
                            .font(.system(size: theme.metrics.uiFontSize - 4))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 14 + CGFloat(depth) * 18)
            .padding(.trailing, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Copy Path", systemImage: "doc.on.doc") { UIPasteboard.general.string = path }
            Button("Copy Path from This Folder", systemImage: "doc.on.doc") { UIPasteboard.general.string = relative }
        }
    }
}

/// The symbol that stands for a file, by the kind of file its name ends in.
private enum FileSymbol {
    /// A symbol for the file's kind, or a plain page.
    static func name(for file: String) -> String {
        if FileBrowser.isPicture(file) { return "photo" }
        switch (file as NSString).pathExtension.lowercased() {
        case "swift": return "swift"
        case "md", "markdown", "txt", "rst": return "doc.text"
        case "json", "yml", "yaml", "toml", "xml", "plist": return "curlybraces"
        case "sh", "zsh", "bash", "fish": return "terminal"
        case "zip", "gz", "tar", "tgz", "xz": return "doc.zipper"
        case "pdf": return "doc.richtext"
        case "lock": return "lock.doc"
        default: return "doc"
        }
    }
}

/// The open file, read-only.
private struct FileScreen: View {
    @Environment(\.theme) private var theme
    @ObservedObject var panel: FilePanel

    var body: some View {
        let file = panel.open
        let folder = file.map { (panel.relative($0.path) as NSString).deletingLastPathComponent } ?? ""
        Group {
            switch file?.content {
            case .text(let text, _, _):
                CodeView(text: text, serial: file?.serial ?? 0, theme: theme)
                    .ignoresSafeArea(.container, edges: .bottom)
            case .picture(let image):
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView("Could Not Show This File", systemImage: "doc.questionmark", description: Text(message))
            case .loading, nil:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(SwiftUI.Color(theme.terminal.background))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(file?.name ?? "")
                        .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        .truncationMode(.middle)
                    if !folder.isEmpty {
                        Text(folder)
                            .font(.system(size: theme.metrics.uiFontSize - 5))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                            .truncationMode(.head)
                    }
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Copy Path", systemImage: "doc.on.doc") { UIPasteboard.general.string = file?.path }
                    Button("Copy Path from This Folder", systemImage: "doc.on.doc") { UIPasteboard.general.string = file.map { panel.relative($0.path) } }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("File Actions")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // A long file is cut, and the person must know that the end is not the file's end.
            if case .text(_, let shown, let total)? = file?.content, total > shown {
                Text("First \(shown.formatted()) of \(total.formatted()) lines")
                    .font(.system(size: theme.metrics.uiFontSize - 3))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
    }
}

/// The strip of line numbers beside the code. It reads the text view's layout, so a number
/// is always level with the first row of its line, also when the line wraps.
private final class LineGutter: UIView {
    weak var textView: UITextView?
    /// Where each line starts in the text, counted the way NSString counts.
    var lineStarts: [Int] = [0]
    var font: UIFont = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    var color: UIColor = .secondaryLabel

    /// The width the strip needs for the largest line number.
    var wantedWidth: CGFloat {
        let digits = max(String(lineStarts.count).count, 2)
        return ceil(("8" as NSString).size(withAttributes: [.font: font]).width) * CGFloat(digits) + 14
    }

    /// Draws the numbers of the lines that are on screen.
    override func draw(_ rect: CGRect) {
        guard let textView else { return }
        let layout = textView.layoutManager
        let length = textView.textStorage.length
        guard length > 0 else { return }
        let inset = textView.textContainerInset
        let visible = CGRect(x: 0, y: textView.contentOffset.y - inset.top, width: textView.bounds.width, height: textView.bounds.height)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: textView.textContainer)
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
            let row = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
            let y = row.minY + inset.top - textView.contentOffset.y
            if y > bounds.maxY { break }
            let label = "\(line + 1)" as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: CGPoint(x: bounds.width - size.width - 6, y: y + (row.height - size.height) / 2), withAttributes: attributes)
            line += 1
        }
    }
}

/// The code and its line numbers, side by side. Long lines wrap, because a phone is narrow
/// and a sideways scroll hides the start of every line.
private final class CodeContainer: UIView, UITextViewDelegate {
    let gutter = LineGutter()
    /// The classic text system, which the line numbers read their rows from.
    let textView = UITextView(usingTextLayoutManager: false)
    private var shownSerial = -1

    /// Builds the text view and the strip beside it.
    override init(frame: CGRect) {
        super.init(frame: frame)
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 4, bottom: 24, right: 10)
        textView.layoutManager.allowsNonContiguousLayout = true
        textView.delegate = self
        gutter.textView = textView
        gutter.isOpaque = false
        gutter.contentMode = .redraw
        addSubview(textView)
        addSubview(gutter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Puts the strip at the leading edge and gives the text the rest.
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = gutter.wantedWidth
        gutter.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        textView.frame = CGRect(x: width, y: 0, width: bounds.width - width, height: bounds.height)
        gutter.setNeedsDisplay()
    }

    /// The numbers move with the text.
    func scrollViewDidScroll(_ scrollView: UIScrollView) { gutter.setNeedsDisplay() }

    /// Shows a text. Another file starts at its top. The same file with its colors added
    /// keeps its place.
    func show(_ text: NSAttributedString, serial: Int, theme: Theme) {
        backgroundColor = UIColor(hex: theme.terminal.background)
        textView.backgroundColor = backgroundColor
        textView.tintColor = UIColor(hex: theme.interface.accent)
        gutter.color = UIColor(hex: theme.interface.textTertiary)
        guard !textView.attributedText.isEqual(to: text) else { return }
        let offset = textView.contentOffset
        textView.attributedText = text
        if let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil {
            gutter.font = .monospacedDigitSystemFont(ofSize: max(font.pointSize - 2, 9), weight: .regular)
        }
        var starts = [0]
        let string = text.string as NSString
        var index = 0
        while index < string.length {
            let found = string.range(of: "\n", options: [], range: NSRange(location: index, length: string.length - index))
            if found.location == NSNotFound { break }
            starts.append(found.location + 1)
            index = found.location + 1
        }
        gutter.lineStarts = starts
        if serial == shownSerial { textView.setContentOffset(offset, animated: false) } else { textView.setContentOffset(.zero, animated: false) }
        shownSerial = serial
        setNeedsLayout()
    }
}

/// The file viewer's code, as a SwiftUI view.
private struct CodeView: UIViewRepresentable {
    let text: NSAttributedString
    let serial: Int
    let theme: Theme

    /// Makes the empty view.
    func makeUIView(context: Context) -> CodeContainer { CodeContainer() }

    /// Gives the view the text and the theme's colors.
    func updateUIView(_ view: CodeContainer, context: Context) { view.show(text, serial: serial, theme: theme) }
}

/// The button that opens a space's files sheet.
struct FilesButton: View {
    @EnvironmentObject private var model: MobileModel
    let ref: SpaceRef

    var body: some View {
        Button { model.sheet = .files(ref) } label: { Image(systemName: "folder") }
            .accessibilityLabel("Files")
    }
}

/// Gives a sheet the size of a page where the system has that size, so code and diffs get room on an iPad.
struct PageSized: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.presentationSizing(.page) } else { content }
    }
}
