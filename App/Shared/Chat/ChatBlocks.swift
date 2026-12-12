//
// ChatBlocks.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// One row of the conversation.
struct ChatEntryRow: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let entry: ChatEntry

    /// A run of tools this long is folded into one line.
    static let foldAt = 3

    var body: some View {
        switch entry.kind {
        case .user(let text):
            UserBubble(text: text).frame(maxWidth: .infinity, alignment: .trailing)
        case .image(let picture):
            if let image = ChatPicture.decoded(picture) {
                ChatPicture(image: image).frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                UserBubble(text: "[Image]").frame(maxWidth: .infinity, alignment: .trailing)
            }
        case .assistant(let text):
            AgentAnswer(text: text)
        case .command(let line):
            Text(line)
                .font(.system(size: chat.codeSize, design: .monospaced))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .padding(.horizontal, chat.u(0.7))
                .padding(.vertical, chat.u(0.3))
                .overlay(Capsule().strokeBorder(SwiftUI.Color(theme.interface.border)))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .tools(let calls):
            if calls.count >= Self.foldAt {
                ToolGroup(calls: calls)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(calls, id: \.id) { ToolRow(call: $0) }
                }
            }
        case .turnEnd(let spent):
            TurnEndLine(spent: spent, time: entry.time)
        }
    }
}

/// Something the person said.
struct UserBubble: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let text: String

    var body: some View {
        RichText(text: MarkdownText.plain(text), size: chat.b, lineSpacing: chat.lineSpacing)
            .padding(.horizontal, chat.u(0.9))
            .padding(.vertical, chat.u(0.55))
            .background(SwiftUI.Color(theme.interface.selection), in: RoundedRectangle(cornerRadius: chat.u(1.25), style: .continuous))
            .frame(maxWidth: chat.bubbleWidth, alignment: .trailing)
    }
}

/// Holds a mark in the strip at the left of the agent's rows: the dot of an answer or the
/// icon of a tool. All marks sit on one line down the conversation.
struct RailMark<Mark: View>: View {
    @Environment(\.chat) private var chat
    @ViewBuilder var mark: Mark

    var body: some View {
        mark
            .frame(width: chat.railCenter * 2)
            .frame(width: chat.gutter, alignment: .leading)
            .accessibilityHidden(true)
    }
}

/// Something the agent said, with the dot that marks where an answer starts.
struct AgentAnswer: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let text: String

    var body: some View {
        let nodes = MarkdownText.nodes(of: text)
        HStack(alignment: .top, spacing: 0) {
            RailMark {
                Circle().fill(SwiftUI.Color(theme.interface.textSecondary)).frame(width: chat.u(0.4), height: chat.u(0.4))
            }
            .frame(height: firstLine(nodes.first))
            MarkdownBlocks(nodes: nodes)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The height of the answer's first line, so the dot sits in the middle of it.
    private func firstLine(_ node: MarkdownNode?) -> CGFloat {
        if case .heading(_, let level)? = node { return ceil(chat.heading(level).size * 1.2) }
        return chat.lineHeight
    }
}

/// The line that closes a turn: how long the agent worked and when it stopped.
struct TurnEndLine: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let spent: TimeInterval
    let time: Date?

    var body: some View {
        Text("Worked for \(ToolSummary.duration(spent))" + (time.map { " · " + Self.clock($0) } ?? ""))
            .font(.system(size: chat.u(0.8)))
            .monospacedDigit()
            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            .padding(.leading, chat.gutter)
    }

    /// The time of day, with the day in front when it was not today.
    static func clock(_ time: Date) -> String {
        let hour = time.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(time) { return hour }
        if Calendar.current.isDateInYesterday(time) { return "Yesterday, \(hour)" }
        return time.formatted(date: .abbreviated, time: .shortened)
    }
}

/// The line under the last row while the agent works, with the time it has worked so far.
struct WorkingLine: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    /// When the person asked. Nil when that is not known, and then no time shows.
    let since: Date?

    var body: some View {
        HStack(spacing: 0) {
            RailMark {
                Image(systemName: "circle.fill")
                    .font(.system(size: chat.u(0.4)))
                    .foregroundStyle(SwiftUI.Color(theme.status.working))
                    .symbolEffect(.pulse, options: .repeating)
            }
            TimelineView(.periodic(from: .now, by: 1)) { moment in
                Text(since.map { "Working · \(ToolSummary.duration(moment.date.timeIntervalSince($0)))" } ?? "Working")
                    .font(.system(size: chat.u(0.86)))
                    .monospacedDigit()
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Shows an agent's answer. Agents write Markdown; this draws what shows up in a chat:
/// paragraphs with bold, italics, links and inline code, headings, lists, quotes, tables
/// and code blocks.
struct MarkdownText: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        MarkdownBlocks(nodes: Self.nodes(of: text))
            .textSelection(.enabled)
            .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
    }

    /// Holds the blocks of one answer in the cache.
    private final class Parsed {
        let nodes: [MarkdownNode]
        /// Wraps the blocks, because the cache holds objects only.
        init(_ nodes: [MarkdownNode]) { self.nodes = nodes }
    }

    /// Answers already read. A row is drawn again each time the list changes, and an answer
    /// never changes once it is written.
    private static let cache: NSCache<NSString, Parsed> = {
        let cache = NSCache<NSString, Parsed>()
        cache.countLimit = 600
        return cache
    }()

    /// The blocks of an answer.
    static func nodes(of text: String) -> [MarkdownNode] {
        if let hit = cache.object(forKey: text as NSString) { return hit.nodes }
        let nodes = MarkdownDocument.parse(text)
        cache.setObject(Parsed(nodes), forKey: text as NSString)
        return nodes
    }

    /// Reads the marks inside a line: bold, italics, inline code and links. A web address
    /// written out in plain text becomes a link too, because agents rarely mark them up.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        return linked((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }

    /// Text exactly as written, with its web addresses made into links.
    static func plain(_ text: String) -> AttributedString {
        linked(AttributedString(text))
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Makes each web address in the text a link, unless it already is one.
    private static func linked(_ input: AttributedString) -> AttributedString {
        var output = input
        let string = String(input.characters)
        guard let detector = linkDetector, string.contains("://") || string.contains("www.") else { return output }
        for match in detector.matches(in: string, range: NSRange(string.startIndex..., in: string)) {
            guard let url = match.url, url.scheme == "http" || url.scheme == "https",
                  let range = Range(match.range, in: string),
                  let low = AttributedString.Index(range.lowerBound, within: output),
                  let high = AttributedString.Index(range.upperBound, within: output) else { continue }
            if output[low..<high].link == nil { output[low..<high].link = url }
        }
        return output
    }
}

/// A run of blocks, one under the other. The room between two blocks depends on what they
/// are: a heading keeps close to the text under it, and a list keeps close to its lead-in.
struct MarkdownBlocks: View {
    @Environment(\.chat) private var chat
    let nodes: [MarkdownNode]
    /// True inside a list item, where blocks sit closer.
    var tight = false
    /// How many lists this run is inside.
    var depth = 0
    /// A color for the words, when they are not the main text color.
    var color: HexColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { index, node in
                MarkdownBlockView(node: node, depth: depth, color: color)
                    .padding(.top, index == 0 ? 0 : chat.gap(after: nodes[index - 1], before: node, tight: tight))
            }
        }
    }
}

/// One block of an answer.
struct MarkdownBlockView: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let node: MarkdownNode
    let depth: Int
    let color: HexColor?

    var body: some View {
        switch node {
        case .paragraph(let text):
            RichText(text: MarkdownText.inline(text), size: chat.b, lineSpacing: chat.lineSpacing, color: color)
                .frame(maxWidth: chat.measure, alignment: .leading)
        case .heading(let title, let level):
            let look = chat.heading(level)
            RichText(text: MarkdownText.inline(title), size: look.size, weight: look.bold ? .bold : .semibold, lineSpacing: chat.u(0.15), color: level >= 4 ? theme.interface.textSecondary : color)
                .frame(maxWidth: chat.measure, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        case .label(let title):
            RichText(text: MarkdownText.inline(title), size: chat.b, weight: .semibold, lineSpacing: chat.lineSpacing, color: color)
                .frame(maxWidth: chat.measure, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        case .code(let code, let language):
            CodePanel(text: code, title: CodePanel.name(forLanguage: language), language: language)
        case .table(let table):
            TableBlock(table: table)
        case .list(let items):
            ListBlock(items: items, depth: depth, color: color)
        case .quote(let nodes):
            MarkdownBlocks(nodes: nodes, depth: depth, color: theme.interface.textSecondary)
                .padding(.leading, 3 + chat.u(0.75))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(SwiftUI.Color(theme.interface.border)).frame(width: 3)
                }
                .frame(maxWidth: chat.measure, alignment: .leading)
        case .rule:
            Hairline(color: theme.interface.border).frame(maxWidth: chat.measure)
        }
    }
}

/// A list. Each item is a row: its mark in a box of fixed width, then its blocks. A line
/// that wraps so starts under the item's first word, and never under its mark.
struct ListBlock: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let items: [MarkdownListItem]
    let depth: Int
    let color: HexColor?

    var body: some View {
        // An item that holds more than its one line reads better with more room around it.
        let loose = items.contains { item in item.blocks.filter { if case .list = $0 { return false } else { return true } }.count > 1 }
        VStack(alignment: .leading, spacing: chat.u(loose ? 0.6 : 0.35)) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 0) {
                    mark(item, index: index)
                    MarkdownBlocks(nodes: item.blocks, tight: true, depth: depth + 1, color: item.marker == .task(true) ? theme.interface.textSecondary : color)
                }
            }
        }
    }

    /// The width of the box that holds the marks of this list. Numbers get a box as wide as
    /// the longest of them, so the text of items 9 and 10 starts at the same place.
    private var markWidth: CGFloat {
        guard case .number(let first)? = items.first?.marker else {
            if case .task? = items.first?.marker { return chat.u(1.45) }
            return chat.u(1.15)
        }
        let digits = CGFloat(String(first + items.count - 1).count)
        return max(chat.u(1.15), (digits * 0.62 + 0.3 + 0.45) * chat.b)
    }

    /// The mark in front of an item: a bullet that changes shape with each level, a number,
    /// or a circle for a task.
    @ViewBuilder private func mark(_ item: MarkdownListItem, index: Int) -> some View {
        switch item.marker {
        case .bullet:
            Text(["•", "◦", "▪"][depth % 3])
                .font(.system(size: chat.b))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .frame(width: markWidth, height: chat.lineHeight, alignment: .leading)
                .accessibilityHidden(true)
        case .number:
            // The numbers count up from the first one, the way Markdown reads them.
            Text("\(firstNumber + index).")
                .font(.system(size: chat.b))
                .monospacedDigit()
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .padding(.trailing, chat.u(0.45))
                .frame(width: markWidth, height: chat.lineHeight, alignment: .trailing)
        case .task(let done):
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: chat.u(0.9)))
                .foregroundStyle(SwiftUI.Color(done ? theme.interface.accent : theme.interface.textTertiary))
                .frame(width: markWidth, height: chat.lineHeight, alignment: .leading)
                .accessibilityLabel(done ? "Done" : "Not done")
        }
    }

    /// The number of the list's first item.
    private var firstNumber: Int {
        if case .number(let first)? = items.first?.marker { return first }
        return 1
    }
}

/// A block of code: a thin header with what it is and a button to copy it, then the code.
/// Long lines scroll sideways and are never wrapped, because a wrapped command is a broken one.
struct CodePanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let text: String
    /// What the header says: the language of a code block, or the part of a tool call.
    var title: String?
    /// The language to color the code in.
    var language: String?
    /// The most lines shown before the rest is folded away.
    var maxLines = 18
    /// A color over the panel, for output that is an error.
    var tint: HexColor?
    @State private var open = false
    @State private var copied = false
    @State private var hovering = false
    @State private var colored: AttributedString?

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // Folding away two or three lines would cost more room than it saves.
        let folded = !open && lines.count > maxLines + 3
        let shown = folded ? lines.prefix(maxLines).joined(separator: "\n") : text
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView(.horizontal, showsIndicators: false) {
                code(shown)
                    .lineSpacing(chat.u(0.22))
                    .textSelection(.enabled)
                    .padding(.horizontal, chat.u(0.9))
                    .padding(.bottom, chat.u(0.7))
            }
            .mask {
                // The last lines fade when more is folded away under them.
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: folded ? 0.8 : 1), .init(color: .black.opacity(folded ? 0.25 : 1), location: 1)], startPoint: .top, endPoint: .bottom)
            }
            if lines.count > maxLines + 3 {
                Button(open ? "Show less" : "Show all \(lines.count) lines") { withAnimation(.smooth(duration: 0.24)) { open.toggle() } }
                    .buttonStyle(.plain)
                    .font(.system(size: chat.smallSize))
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                    .padding(.horizontal, chat.u(0.9))
                    .padding(.bottom, chat.u(0.6))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.map { SwiftUI.Color($0).opacity(theme.isDark ? 0.1 : 0.07) } ?? theme.wash(0.055, 0.035), in: shape)
        .overlay(shape.strokeBorder(SwiftUI.Color(theme.interface.divider), lineWidth: 0.5))
        .onHover { hovering = $0 }
        .task(id: "\(theme.id)|\(language ?? "")|\(text.count)|\(text.hashValue)") {
            colored = await CodeColors.colored(text, language: language, theme: theme)
        }
    }

    /// The panel's outline, a little rounder than a small control.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 2, style: .continuous) }

    /// The title at the left and the copy button at the right.
    private var header: some View {
        HStack(spacing: 8) {
            Text(title ?? "")
                .font(.system(size: chat.u(0.78), weight: .medium))
                .foregroundStyle(SwiftUI.Color(tint ?? theme.interface.textSecondary))
            Spacer(minLength: 0)
            Button {
                Clipboard.copy(text)
                copied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: chat.u(0.8)))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(SwiftUI.Color(copied ? theme.interface.textSecondary : theme.interface.textTertiary))
                    .frame(width: chat.mac ? 24 : 40, height: chat.u(1.8))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A Mac shows the button when the pointer is over the block. A finger has no hover.
            .opacity(!chat.mac || hovering || copied ? 1 : 0)
            .help("Copy")
            .accessibilityLabel("Copy code")
        }
        .frame(height: chat.u(1.8))
        .padding(.leading, chat.u(0.9))
        .padding(.trailing, chat.mac ? chat.u(0.3) : 0)
    }

    /// The code as text, in its colors once they are ready.
    private func code(_ shown: String) -> Text {
        let font = Font.system(size: chat.codeSize, design: .monospaced)
        guard let colored, colored.characters.count >= shown.count else {
            return Text(shown).font(font).foregroundColor(SwiftUI.Color(theme.interface.textPrimary))
        }
        let end = colored.characters.index(colored.startIndex, offsetBy: shown.count)
        return Text(AttributedString(colored[colored.startIndex..<end])).font(font).foregroundColor(SwiftUI.Color(theme.interface.textPrimary))
    }

    /// The name people know a language by, for the header.
    static func name(forLanguage tag: String?) -> String? {
        guard let tag, !tag.isEmpty else { return nil }
        switch tag.lowercased() {
        case "sh", "bash", "zsh", "shell", "console", "terminal": return "Shell"
        case "js", "javascript": return "JavaScript"
        case "ts", "typescript": return "TypeScript"
        case "py", "python": return "Python"
        case "rb", "ruby": return "Ruby"
        case "rs", "rust": return "Rust"
        case "md", "markdown": return "Markdown"
        case "yml", "yaml": return "YAML"
        case "objc", "objective-c": return "Objective-C"
        case "json", "html", "css", "sql", "xml", "php", "toml": return tag.uppercased()
        case "text", "txt", "plaintext": return nil
        default: return tag.prefix(1).uppercased() + tag.dropFirst()
        }
    }
}

/// Colors code for the chat. The colors come from the same engine as the file viewer.
enum CodeColors {
    /// Holds one colored text in the cache.
    private final class Kept {
        let text: AttributedString
        /// Wraps the text, because the cache holds objects only.
        init(_ text: AttributedString) { self.text = text }
    }

    /// Code already colored, so a row that comes back on screen does not wait for its colors.
    private static let cache: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.countLimit = 200
        return cache
    }()

    /// The code with a color on each kind of word. Nil when the language is not known, and
    /// the caller shows the code plain.
    static func colored(_ text: String, language: String?, theme: Theme) async -> AttributedString? {
        guard let language = language?.lowercased(), !language.isEmpty, text.utf16.count <= 30_000 else { return nil }
        let key = "\(theme.id)|\(language)|\(text)" as NSString
        if let hit = cache.object(forKey: key) { return hit.text }
        let style = CodeStyle(theme: theme, fontName: "", fontSize: 12)
        guard let marked = await CodeHighlighter.shared.highlight(text, language: language, style: style), marked.string == text else { return nil }
        var out = AttributedString(text)
        let base = PlatformColor(hex: theme.terminal.foreground)
        marked.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: marked.length)) { value, range, _ in
            // Words in the plain color take the chat's own text color.
            guard let color = value as? PlatformColor, !color.isEqual(base), let span = Range(range, in: out) else { return }
            out[span].foregroundColor = SwiftUI.Color(color)
        }
        cache.setObject(Kept(out), forKey: key)
        return out
    }
}

/// A table from an agent's answer. Columns are as wide as their text needs, and long cells
/// wrap when the chat is narrow. Only thin lines between rows, so the words stay in front.
struct TableBlock: View {
    @Environment(\.theme) private var theme
    @Environment(\.chat) private var chat
    let table: MarkdownTable

    var body: some View {
        // A table with many columns cannot wrap into a phone's width and stay readable.
        if CGFloat(table.header.count) * 6 * chat.b > chat.contentWidth {
            ScrollView(.horizontal, showsIndicators: false) { grid.fixedSize() }
        } else {
            grid
        }
    }

    /// The cells, row by row.
    private var grid: some View {
        TableLayout(columns: table.header.count) {
            ForEach(Array(table.header.enumerated()), id: \.offset) { column, title in
                cell(title, column: column)
                    .font(.system(size: chat.u(0.86), weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                    cell(text, column: column)
                        .font(.system(size: chat.u(0.93)))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                        // Each cell draws its part of the line above its row. The line under
                        // the header is the stronger one.
                        .overlay(alignment: .top) { Hairline(color: index == 0 ? theme.interface.border : theme.interface.divider) }
                }
            }
        }
    }

    /// The side a column's text goes to. A column of numbers goes to the right when the
    /// writer did not say, so the digits line up.
    private func alignment(_ column: Int) -> MarkdownTable.Alignment {
        let written = column < table.alignments.count ? table.alignments[column] : .leading
        guard written == .leading, !table.rows.isEmpty else { return written }
        let cells = table.rows.compactMap { column < $0.count ? $0[column].trimmingCharacters(in: .whitespaces) : nil }.filter { !$0.isEmpty }
        let numbers = cells.filter { cell in cell.contains(where: \.isNumber) && cell.allSatisfy { $0.isNumber || "$€£%.,-+ ×x".contains($0) } }
        return !cells.isEmpty && Double(numbers.count) >= Double(cells.count) * 0.8 ? .trailing : .leading
    }

    /// One cell, with its inline marks read and its text on the side its column asks for.
    /// It fills the room the table gives it, so the lines join from cell to cell. The first
    /// and last columns have no outer padding, so the table starts where the paragraphs do.
    private func cell(_ text: String, column: Int) -> some View {
        let side = alignment(column)
        return Text(MarkdownText.inline(text))
            .monospacedDigit()
            .multilineTextAlignment(side == .center ? .center : side == .trailing ? .trailing : .leading)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, column == 0 ? 0 : chat.u(0.6))
            .padding(.trailing, column == table.header.count - 1 ? 0 : chat.u(0.6))
            .padding(.vertical, chat.u(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side == .center ? .top : side == .trailing ? .topTrailing : .topLeading)
    }
}

/// Places a table's cells, given row by row. A column is as wide as its longest cell when
/// there is room. When there is not, short columns keep their width and the long ones
/// share what is left and wrap, so a column of numbers never takes room from sentences.
struct TableLayout: Layout {
    let columns: Int

    /// The width of each column for the room there is.
    static func widths(natural: [CGFloat], available: CGFloat?) -> [CGFloat] {
        let total = natural.reduce(0, +)
        guard let available, total > available else { return natural }
        var widths = natural
        var open = Set(natural.indices)
        var room = available
        // A column narrower than an even share keeps its width; the share then grows for the rest.
        while let share = open.isEmpty ? nil : room / CGFloat(open.count), let fits = Optional(open.filter({ natural[$0] <= share })), !fits.isEmpty {
            for column in fits { open.remove(column); room -= natural[column] }
        }
        let wanted = open.reduce(0) { $0 + natural[$1] }
        for column in open { widths[column] = max(0, room) * natural[column] / wanted }
        return widths
    }

    /// The column widths and row heights for a proposed width.
    private func measure(_ subviews: Subviews, width: CGFloat?) -> (widths: [CGFloat], heights: [CGFloat]) {
        guard columns > 0 else { return ([], []) }
        var natural = Array(repeating: CGFloat(0), count: columns)
        for (index, cell) in subviews.enumerated() {
            natural[index % columns] = max(natural[index % columns], ceil(cell.sizeThatFits(.unspecified).width))
        }
        let widths = Self.widths(natural: natural, available: width)
        var heights = Array(repeating: CGFloat(0), count: (subviews.count + columns - 1) / columns)
        for (index, cell) in subviews.enumerated() {
            let height = cell.sizeThatFits(ProposedViewSize(width: widths[index % columns], height: nil)).height
            heights[index / columns] = max(heights[index / columns], ceil(height))
        }
        return (widths, heights)
    }

    /// The table's size: the sum of its columns and rows.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let measured = measure(subviews, width: proposal.width)
        return CGSize(width: measured.widths.reduce(0, +), height: measured.heights.reduce(0, +))
    }

    /// Puts each cell in its column and row, sized to fill both.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let measured = measure(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, height) in measured.heights.enumerated() {
            var x = bounds.minX
            for column in 0..<columns where row * columns + column < subviews.count {
                subviews[row * columns + column].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: measured.widths[column], height: height))
                x += measured.widths[column]
            }
            y += height
        }
    }
}
