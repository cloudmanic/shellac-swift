//
// PicturePaths.swift
// Shellac
//
// Created on 2026-12-24.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// Finds the picture files that terminal text names. An agent prints a file's path above the
/// small copy it draws, so the path leads back to the full-size picture.
public enum PicturePaths {
    /// The most rows one path may be wrapped over.
    private static let wrapLimit = 4

    /// The picture paths in some rows of text, the lowest row first, each path once. A path may
    /// be a wrong guess, so the caller must check that the file is the picture it wants.
    public static func find(in rows: [String], limit: Int = 8) -> [String] {
        var found: [String] = []
        for index in rows.indices.reversed() {
            for path in paths(startingAt: index, in: rows) where !found.contains(path) {
                found.append(path)
                if found.count == limit { return found }
            }
        }
        return found
    }

    /// A path as a full path. One that is not full starts at `folder`, as the agent shows it.
    public static func absolute(_ path: String, folder: String?) -> String? {
        if path.hasPrefix("/") || path.hasPrefix("~/") { return path }
        guard let folder, !folder.isEmpty else { return nil }
        return (folder as NSString).appendingPathComponent(path)
    }

    /// The paths that start in one row. A tool call such as `Read(/a/b.png)` may run on into
    /// the next rows, where the program indents it.
    private static func paths(startingAt index: Int, in rows: [String]) -> [String] {
        let row = rows[index]
        guard let open = row.range(of: #"\w\("#, options: .regularExpression), !row[open.upperBound...].contains(")") else {
            return paths(in: row)
        }
        var glued = row.trimmingCharacters(in: .whitespaces)
        var spaced = glued
        for next in rows[(index + 1)...].prefix(wrapLimit - 1) {
            let part = next.trimmingCharacters(in: .whitespaces)
            glued += part
            spaced += " " + part
            if part.contains(")") {
                // The wrap may have split a name, or taken the place of a space in it.
                return paths(in: glued) + paths(in: spaced)
            }
        }
        return paths(in: row)
    }

    /// The paths in one line: whole tool-call arguments and quoted text first, since those may
    /// hold spaces, then single words.
    private static func paths(in line: String) -> [String] {
        // Most rows name no file, and the patterns below cost more than this check.
        guard line.contains(".") else { return [] }
        let patterns = [#"\w\(([^()"']+)\)"#, #""([^"]+)""#, #"'([^']+)'"#, #"([^\s'"`()\[\]{}<>,;:=]+)"#]
        var found: [String] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let range = Range(match.range(at: 1), in: line) else { continue }
                let path = String(line[range])
                if FileBrowser.isPicture(path), !found.contains(path) { found.append(path) }
            }
        }
        return found
    }
}
