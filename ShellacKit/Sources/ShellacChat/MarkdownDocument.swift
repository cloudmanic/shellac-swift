//
// MarkdownDocument.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// One block of an agent's answer. Lists and quotes hold blocks of their own, so a list
/// item can carry a paragraph, a code block and a list under it.
public indirect enum MarkdownNode: Equatable, Sendable {
    case paragraph(String)
    case heading(String, level: Int)
    /// A paragraph that is one bold line. Agents use it as the title of a section.
    case label(String)
    case code(String, language: String?)
    case table(MarkdownTable)
    case list([MarkdownListItem])
    case quote([MarkdownNode])
    case rule
}

/// One item of a list.
public struct MarkdownListItem: Equatable, Sendable {
    /// What stands in front of the item.
    public enum Marker: Equatable, Sendable {
        case bullet
        case number(Int)
        /// A task, done or not.
        case task(Bool)
    }

    public var marker: Marker
    public var blocks: [MarkdownNode]

    /// Builds a list item.
    public init(marker: Marker, blocks: [MarkdownNode]) {
        self.marker = marker
        self.blocks = blocks
    }
}

/// Reads the Markdown that agents write into blocks. It covers what shows up in a chat:
/// paragraphs, headings, lists inside lists, tasks, quotes, code blocks, tables and rules.
/// An answer that is still being written reads without errors; a block with no end runs
/// to the end of the text.
public enum MarkdownDocument {
    /// The blocks of a text.
    public static func parse(_ text: String) -> [MarkdownNode] {
        parse(lines: text.components(separatedBy: "\n"), depth: 0)
    }

    /// How far a line is indented, with a tab going to the next stop of four.
    static func indent(of line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " { count += 1 } else if character == "\t" { count += 4 - count % 4 } else { break }
        }
        return count
    }

    /// The line without its first `count` columns of indent. A line with less indent loses all of it.
    static func dropIndent(_ line: String, _ count: Int) -> String {
        var left = count
        var index = line.startIndex
        while left > 0, index < line.endIndex {
            if line[index] == " " { left -= 1 } else if line[index] == "\t" { left -= min(left, 4) } else { break }
            index = line.index(after: index)
        }
        return String(line[index...])
    }

    /// The start of a list item: its indent, its marker, the column its text starts at, and the text.
    static func listStart(_ line: String) -> (indent: Int, marker: MarkdownListItem.Marker, content: Int, text: String)? {
        let indent = indent(of: line)
        let rest = line.drop { $0 == " " || $0 == "\t" }
        var width = 0
        var marker = MarkdownListItem.Marker.bullet
        if let first = rest.first, "-*+".contains(first) {
            width = 1
        } else {
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, digits.count <= 9, let number = Int(digits) else { return nil }
            let after = rest.dropFirst(digits.count)
            guard let mark = after.first, mark == "." || mark == ")" else { return nil }
            width = digits.count + 1
            marker = .number(number)
        }
        let after = rest.dropFirst(width)
        // A marker needs a space after it, or `*bold*` and `1.5` would read as list items.
        guard after.isEmpty || after.first == " " || after.first == "\t" else { return nil }
        var text = String(after.drop { $0 == " " || $0 == "\t" })
        if case .bullet = marker {
            for (box, done) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where text.hasPrefix(box) {
                marker = .task(done)
                text = String(text.dropFirst(4))
            }
        }
        return (indent, marker, indent + width + 1, text)
    }

    /// True for a line of three or more `-`, `*` or `_`, which draws a rule.
    static func isRule(_ trimmed: String) -> Bool {
        let marks = trimmed.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    /// The fence that opens a code block on this line, and the language named after it.
    static func fence(_ trimmed: String) -> (mark: String, language: String?)? {
        for mark in ["```", "~~~"] where trimmed.hasPrefix(mark) {
            let name = trimmed.drop { $0 == mark.first }.trimmingCharacters(in: .whitespaces)
            // A fence with the mark again on the same line is inline code, not a block.
            guard !name.contains(mark) else { return nil }
            let word = name.split(separator: " ").first.map(String.init)
            return (mark, word?.isEmpty == false ? word : nil)
        }
        return nil
    }

    /// True for a paragraph that is one bold line and nothing else.
    static func labelText(_ lines: [String]) -> String? {
        guard lines.count == 1 else { return nil }
        var line = lines[0].trimmingCharacters(in: .whitespaces)
        var tail = ""
        if line.hasSuffix(":") { tail = ":"; line.removeLast() }
        guard line.count > 4, line.hasPrefix("**"), line.hasSuffix("**") else { return nil }
        let inner = String(line.dropFirst(2).dropLast(2))
        guard !inner.contains("**"), inner.first != " ", inner.last != " " else { return nil }
        return inner + tail
    }

    /// Reads lines into blocks. `depth` stops a text of nothing but nested marks from going too deep.
    static func parse(lines: [String], depth: Int) -> [MarkdownNode] {
        var nodes: [MarkdownNode] = []
        var paragraph: [String] = []
        /// Ends the paragraph being collected.
        func flush() {
            guard !paragraph.isEmpty else { return }
            if let label = labelText(paragraph) { nodes.append(.label(label)) } else { nodes.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        var index = 0
        while index < lines.count {
            let raw = lines[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flush()
                index += 1
            } else if let open = fence(trimmed) {
                flush()
                let inset = indent(of: raw)
                var body: [String] = []
                index += 1
                while index < lines.count {
                    let line = lines[index]
                    index += 1
                    let closing = line.trimmingCharacters(in: .whitespaces)
                    if closing.hasPrefix(open.mark), closing.allSatisfy({ $0 == open.mark.first }) { break }
                    body.append(dropIndent(line, inset))
                }
                nodes.append(.code(body.joined(separator: "\n"), language: open.language))
            } else if let found = MarkdownTable.read(lines, at: index) {
                flush()
                nodes.append(.table(found.table))
                index += found.count
            } else if trimmed.hasPrefix("#"), let space = trimmed.firstIndex(of: " "), trimmed[..<space].count <= 6, trimmed[..<space].allSatisfy({ $0 == "#" }) {
                flush()
                var title = trimmed[trimmed.index(after: space)...].trimmingCharacters(in: .whitespaces)
                // Closing marks after the title are part of the mark-up, not of the title.
                while title.hasSuffix("#") { title.removeLast() }
                nodes.append(.heading(title.trimmingCharacters(in: .whitespaces), level: trimmed[..<space].count))
                index += 1
            } else if isRule(trimmed) {
                flush()
                nodes.append(.rule)
                index += 1
            } else if trimmed.hasPrefix(">"), depth < 8 {
                flush()
                var inner: [String] = []
                while index < lines.count {
                    let line = lines[index].trimmingCharacters(in: .whitespaces)
                    guard line.hasPrefix(">") else { break }
                    let body = line.dropFirst()
                    inner.append(String(body.first == " " ? body.dropFirst() : body))
                    index += 1
                }
                nodes.append(.quote(parse(lines: inner, depth: depth + 1)))
            } else if let start = listStart(raw), depth < 8 {
                flush()
                let (items, next) = list(lines, from: index, base: start.indent, ordered: start.marker.isNumber, depth: depth)
                nodes.append(.list(items))
                index = next
            } else {
                paragraph.append(trimmed)
                index += 1
            }
        }
        flush()
        return nodes
    }

    /// Reads one list that starts at `from`. Gives its items and the line after the list.
    private static func list(_ lines: [String], from: Int, base: Int, ordered: Bool, depth: Int) -> (items: [MarkdownListItem], next: Int) {
        var items: [MarkdownListItem] = []
        var index = from
        while index < lines.count, let start = listStart(lines[index]), start.indent >= base, start.indent <= base + 1, start.marker.isNumber == ordered {
            var body = [start.text]
            index += 1
            // True while the last line taken is text that a line without indent can go on from.
            var inText = !start.text.isEmpty
            while index < lines.count {
                let line = lines[index]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    // A blank line stays in the item only when indented text or a deeper item follows it.
                    var ahead = index + 1
                    while ahead < lines.count, lines[ahead].trimmingCharacters(in: .whitespaces).isEmpty { ahead += 1 }
                    guard ahead < lines.count, indent(of: lines[ahead]) > base + 1, indent(of: lines[ahead]) >= min(start.content, base + 2) else { break }
                    body.append("")
                    inText = false
                    index += 1
                    continue
                }
                let inset = indent(of: line)
                if let other = listStart(line), other.indent <= base + 1 { break }
                if inset >= min(start.content, base + 2) {
                    body.append(dropIndent(line, min(inset, start.content)))
                    inText = fence(trimmed) == nil
                    // A code block inside the item is taken whole, so its lines are never read as marks.
                    if let open = fence(trimmed) {
                        index += 1
                        while index < lines.count {
                            let inner = lines[index]
                            body.append(dropIndent(inner, min(indent(of: inner), start.content)))
                            index += 1
                            let closing = inner.trimmingCharacters(in: .whitespaces)
                            if closing.hasPrefix(open.mark), closing.allSatisfy({ $0 == open.mark.first }) { break }
                        }
                        continue
                    }
                } else if inText, !trimmed.hasPrefix("#"), !trimmed.hasPrefix(">"), fence(trimmed) == nil, !isRule(trimmed) {
                    // Text with no indent right under an item's text is the same sentence, wrapped by hand.
                    body.append(trimmed)
                } else {
                    break
                }
                index += 1
            }
            items.append(MarkdownListItem(marker: start.marker, blocks: parse(lines: body, depth: depth + 1)))
            // Blank lines between items do not end the list.
            var ahead = index
            while ahead < lines.count, lines[ahead].trimmingCharacters(in: .whitespaces).isEmpty { ahead += 1 }
            if ahead < lines.count, ahead > index, let next = listStart(lines[ahead]), next.indent >= base, next.indent <= base + 1, next.marker.isNumber == ordered { index = ahead }
        }
        return (items, index)
    }
}

extension MarkdownListItem.Marker {
    /// True for a numbered item.
    var isNumber: Bool {
        if case .number = self { return true }
        return false
    }
}
