//
// MarkdownTable.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// A table an agent wrote in Markdown: a header row, a divider row, then the rows.
public struct MarkdownTable: Equatable, Sendable {
    /// Which side of its column a cell's text sits on.
    public enum Alignment: Equatable, Sendable { case leading, center, trailing }

    public var header: [String]
    public var alignments: [Alignment]
    /// Every row has as many cells as the header.
    public var rows: [[String]]

    /// Describes a table.
    public init(header: [String], alignments: [Alignment], rows: [[String]]) {
        self.header = header
        self.alignments = alignments
        self.rows = rows
    }

    /// Splits a table line into its cells. A `|` inside inline code or after a backslash is
    /// text, not the end of a cell.
    public static func cells(of line: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var inCode = false
        var escaped = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                if character != "|" { cell.append("\\") }
                cell.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|", !inCode {
                cells.append(cell)
                cell = ""
            } else {
                if character == "`" { inCode.toggle() }
                cell.append(character)
            }
        }
        if escaped { cell.append("\\") }
        cells.append(cell)
        // The pipes at the two ends of a line are optional, and make an empty cell each.
        if cells.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeFirst() }
        if cells.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The column alignments when the line is a table's divider row (`|---|:-:|--:|`),
    /// or nil when it is not one.
    public static func divider(_ line: String) -> [Alignment]? {
        guard line.contains("-"), line.contains("|") else { return nil }
        let cells = cells(of: line)
        var alignments: [Alignment] = []
        for cell in cells {
            let dashes = cell.drop { $0 == ":" }.reversed().drop { $0 == ":" }
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            alignments.append(cell.hasSuffix(":") ? (cell.hasPrefix(":") ? .center : .trailing) : .leading)
        }
        return alignments.isEmpty ? nil : alignments
    }

    /// Reads a table that starts at a line, and tells how many lines it takes. It is a
    /// table only when the next line is a divider row with the same number of columns,
    /// which is what tells a table from a sentence that has a `|` in it.
    public static func read(_ lines: [String], at start: Int) -> (table: MarkdownTable, count: Int)? {
        guard start + 1 < lines.count, lines[start].contains("|"), let alignments = divider(lines[start + 1]) else { return nil }
        let header = cells(of: lines[start])
        guard header.count == alignments.count else { return nil }
        var rows: [[String]] = []
        var next = start + 2
        while next < lines.count, lines[next].contains("|"), !lines[next].trimmingCharacters(in: .whitespaces).isEmpty {
            var row = Array(cells(of: lines[next]).prefix(header.count))
            row += Array(repeating: "", count: header.count - row.count)
            rows.append(row)
            next += 1
        }
        return (MarkdownTable(header: header, alignments: alignments, rows: rows), next - start)
    }
}
