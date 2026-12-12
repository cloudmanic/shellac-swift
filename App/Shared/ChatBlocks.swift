//
// ChatBlocks.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import HerdrKit
import SwiftUI

/// One entry of the conversation.
struct ChatRow: View {
    @Environment(\.theme) private var theme
    let item: ChatItem

    var body: some View {
        switch item.kind {
        case .user(let text):
            UserBubble(text: text).frame(maxWidth: .infinity, alignment: .trailing)
        case .image(let picture):
            if let image = ChatPicture.decoded(picture) {
                ChatPicture(image: image).frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                UserBubble(text: "[Image]").frame(maxWidth: .infinity, alignment: .trailing)
            }
        case .assistant(let text):
            MarkdownText(text: text).frame(maxWidth: .infinity, alignment: .leading)
        case .command(let line):
            Text(line)
                .font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(SwiftUI.Color(theme.interface.hover), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
        case .tool(let call):
            ToolCard(call: call)
        }
    }
}

/// Something the person said.
struct UserBubble: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        RichText(text: MarkdownText.plain(text), size: theme.metrics.uiFontSize)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(SwiftUI.Color(theme.interface.selection), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius + 4))
            .padding(.leading, 60)
    }
}

/// A tool the agent used: one line that opens to show the input and what came back.
struct ToolCard: View {
    @Environment(\.theme) private var theme
    let call: ToolCall
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                    .foregroundStyle(SwiftUI.Color(call.failed ? theme.status.error : theme.interface.textSecondary))
                Text(call.name).fontWeight(.medium)
                Text(call.summary)
                    .font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if !call.finished { ProgressView().controlSize(.mini) }
                if hasBody {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
            .onTapGesture { if hasBody { withAnimation(.easeOut(duration: 0.12)) { open.toggle() } } }
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    if !call.detail.isEmpty { codeBlock(call.detail) }
                    if let removed = call.removed, !removed.isEmpty { codeBlock(removed, tint: theme.status.error, mark: "−") }
                    if let added = call.added, !added.isEmpty { codeBlock(added, tint: theme.status.done, mark: "+") }
                    if let result = call.result, !result.isEmpty {
                        ScrollView { codeBlock(result, tint: call.failed ? theme.status.error : nil) }.frame(maxHeight: 260)
                    }
                    ForEach(call.images, id: \.id) { picture in
                        if let image = ChatPicture.decoded(picture) { ChatPicture(image: image) }
                    }
                }
                .padding([.horizontal, .bottom], 10)
            }
        }
        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
        .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(call.name) \(call.summary)")
    }

    /// True when there is more to show than the one line.
    private var hasBody: Bool {
        !call.detail.isEmpty || !(call.removed ?? "").isEmpty || !(call.added ?? "").isEmpty || !(call.result ?? "").isEmpty || !call.images.isEmpty
    }

    /// A picture for the kind of tool.
    private var icon: String {
        if call.failed { return "exclamationmark.triangle" }
        switch call.name {
        case "Bash": return "terminal"
        case "Read": return "doc.text"
        case "Write", "Edit": return "pencil"
        case "Grep", "Glob": return "magnifyingglass"
        case "Agent": return "person.2"
        case "WebFetch", "WebSearch": return "globe"
        case "Plan": return "checklist"
        default: return "wrench.and.screwdriver"
        }
    }

    /// Text in the terminal's font, with an optional color wash for removed and added text.
    private func codeBlock(_ text: String, tint: HexColor? = nil, mark: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if let mark, let tint { Text(mark).foregroundStyle(SwiftUI.Color(tint)) }
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced))
        .padding(8)
        .background(SwiftUI.Color(tint ?? theme.interface.textPrimary).opacity(tint == nil ? 0.05 : 0.12), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
    }
}

/// One block of an agent's answer.
enum MarkdownBlock: Equatable {
    case paragraph(String)
    case heading(String, level: Int)
    case code(String)
    case table(MarkdownTable)
}

/// Shows an agent's answer. Agents write Markdown; this draws the parts that matter in a
/// chat: paragraphs with bold, italics, links and inline code, headings, lists, tables and
/// code blocks.
struct MarkdownText: View {
    @Environment(\.theme) private var theme
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(Self.blocks(of: text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let body):
                    RichText(text: Self.inline(body), size: theme.metrics.uiFontSize)
                case .heading(let title, let level):
                    RichText(text: Self.inline(title), size: theme.metrics.uiFontSize + (level == 1 ? 5 : level == 2 ? 3 : 1), weight: .semibold)
                        .padding(.top, 3)
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code).font(.system(size: theme.metrics.uiFontSize - 1, design: .monospaced)).padding(10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SwiftUI.Color(theme.interface.textPrimary).opacity(0.05), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
                case .table(let table):
                    TableBlock(table: table)
                }
            }
        }
        .textSelection(.enabled)
        .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
    }

    /// Splits an answer into paragraphs, headings and code blocks.
    static func blocks(of text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?
        /// Ends the paragraph being collected.
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        let lines = text.components(separatedBy: "\n")
        var skip = 0
        for (index, raw) in lines.enumerated() {
            // The lines of a table were all read when its first line was met.
            if skip > 0 { skip -= 1; continue }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if code == nil, let found = MarkdownTable.read(lines, at: index) {
                flush()
                blocks.append(.table(found.table))
                skip = found.count - 1
            } else if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
            } else if code != nil {
                code?.append(raw)
            } else if trimmed.isEmpty {
                flush()
            } else if trimmed.hasPrefix("#"), let space = trimmed.firstIndex(of: " "), trimmed[..<space].allSatisfy({ $0 == "#" }) {
                flush()
                blocks.append(.heading(String(trimmed[trimmed.index(after: space)...]), level: trimmed[..<space].count))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                // A list item keeps its indent, and gets a real bullet.
                let indent = String(raw.prefix { $0 == " " })
                paragraph.append(indent + "•  " + trimmed.dropFirst(2))
            } else {
                paragraph.append(raw)
            }
        }
        // An answer that is still being written can end inside a code block.
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        flush()
        return blocks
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

/// A table from an agent's answer. Columns are as wide as their text needs, and long cells
/// wrap when the chat is narrow. Only thin lines between rows, so the words stay in front.
struct TableBlock: View {
    @Environment(\.theme) private var theme
    let table: MarkdownTable

    var body: some View {
        TableLayout(columns: table.header.count) {
            ForEach(Array(table.header.enumerated()), id: \.offset) { column, title in
                cell(title, column: column)
                    .font(.system(size: theme.metrics.uiFontSize - 1.5, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .background(SwiftUI.Color(theme.interface.textPrimary).opacity(0.05))
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                    cell(text, column: column)
                        .font(.system(size: theme.metrics.uiFontSize))
                        // Each cell draws its part of the line above its row.
                        .overlay(alignment: .top) { Rectangle().fill(SwiftUI.Color(theme.interface.border)).frame(height: 1) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius).stroke(SwiftUI.Color(theme.interface.border)))
        .padding(.vertical, 2)
    }

    /// One cell, with its inline marks read and its text on the side its column asks for.
    /// It fills the room the table gives it, so shades and lines join from cell to cell.
    private func cell(_ text: String, column: Int) -> some View {
        let alignment = column < table.alignments.count ? table.alignments[column] : .leading
        return Text(MarkdownText.inline(text))
            .multilineTextAlignment(alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment == .center ? .top : alignment == .trailing ? .topTrailing : .topLeading)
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
