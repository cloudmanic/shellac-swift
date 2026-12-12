//
// FileBrowser.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacProtocol
import ShellacSession

/// One thing in a folder.
public struct FileEntry: Equatable, Hashable, Sendable {
    public var name: String
    public var isDirectory: Bool

    /// Builds an entry from its parts.
    public init(name: String, isDirectory: Bool) {
        self.name = name
        self.isDirectory = isDirectory
    }
}

/// A text file as far as it was read.
public struct FileText: Equatable, Sendable {
    public var text: String
    /// How many lines the whole file has. More than the lines in `text` when the file was cut.
    public var totalLines: Int

    /// Builds a result from its parts.
    public init(text: String, totalLines: Int) {
        self.text = text
        self.totalLines = totalLines
    }
}

/// Why a file could not be shown.
public struct FileError: Error, LocalizedError, Equatable {
    public var message: String
    /// True when the file holds bytes that are not text.
    public var notText: Bool

    /// Wraps a message.
    public init(_ message: String, notText: Bool = false) {
        self.message = message
        self.notText = notText
    }

    public var errorDescription: String? { message }
}

/// Lists folders, finds files and reads files on a machine. It works the same on this Mac
/// and over SSH, because every step is a command that Core runs on the machine.
public enum FileBrowser {
    /// The most entries shown for one folder. A folder with more is cut, so one huge folder
    /// cannot stall the panel.
    public static let folderLimit = 3000
    /// The most file paths kept for search.
    public static let indexLimit = 40000
    /// The most lines read from one file.
    public static let lineLimit = 20000

    /// Folders that hold no work of the person and only add noise to the tree.
    static let hidden: Set<String> = [".git", ".DS_Store"]

    /// A path as a shell word. A leading `~` becomes the home folder, because a quoted `~`
    /// is not expanded by the shell.
    static func shellWord(_ path: String) -> String {
        if path == "~" { return "\"$HOME\"" }
        if path.hasPrefix("~/") { return "\"$HOME\"" + quoted(String(path.dropFirst(1))) }
        return quoted(path)
    }

    /// Text as one shell word that the shell does not change.
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The shell lines that list folders. Each folder starts with a `HPDIR` line that holds
    /// the path as it was asked for, then one line per entry: `d` or `f`, a tab, the name.
    public static func listScript(folders: [String]) -> String {
        var lines = ["l() { printf 'HPDIR\\t%s\\n' \"$2\"; cd \"$1\" 2>/dev/null || { echo HPFAIL; return; }; n=0",
                     "for f in .* *; do case \"$f\" in .|..) continue;; esac",
                     "if [ -d \"$f\" ]; then printf 'd\\t%s\\n' \"$f\"; elif [ -e \"$f\" ] || [ -L \"$f\" ]; then printf 'f\\t%s\\n' \"$f\"; else continue; fi",
                     "n=$((n+1)); [ $n -ge \(folderLimit) ] && break; done; }"]
        // The second word is the path as it was asked for, so the answer can be matched to the question.
        for folder in folders { lines.append("( l \(shellWord(folder)) \(quoted(folder)) )") }
        return lines.joined(separator: "\n")
    }

    /// Reads what `listScript` printed. A folder that could not be opened maps to nil.
    public static func parseListing(_ output: String) -> [String: [FileEntry]?] {
        var result: [String: [FileEntry]?] = [:]
        var current: String?
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("HPDIR\t") {
                current = String(line.dropFirst(6))
                result[current!] = .some([])
            } else if line == "HPFAIL", let current {
                result[current] = .some(nil)
            } else if let current, line.count > 2, line.dropFirst(1).hasPrefix("\t") {
                let name = String(line.dropFirst(2))
                guard !hidden.contains(name), var entries = result[current] ?? nil else { continue }
                entries.append(FileEntry(name: name, isDirectory: line.first == "d"))
                result[current] = .some(entries)
            }
        }
        return result.mapValues { $0.map(sorted) }
    }

    /// Folders first, then files, each by name without regard to case, the way Finder lists them.
    static func sorted(_ entries: [FileEntry]) -> [FileEntry] {
        entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// The shell lines that print every file under a folder, one path per line, from that
    /// folder. In a git project git gives the list, so ignored files such as build output
    /// stay out of search.
    public static func indexScript(folder: String) -> String {
        """
        cd \(shellWord(folder)) 2>/dev/null || exit 0
        if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then git ls-files -co --exclude-standard 2>/dev/null
        else find . -maxdepth 8 -type f -not -path '*/.git/*' -not -path '*/node_modules/*' -not -path '*/Library/*' -not -name .DS_Store 2>/dev/null | sed 's|^\\./||'
        fi | head -n \(indexLimit)
        """
    }

    /// Lists folders on a machine in one round trip.
    @MainActor public static func list(folders: [String], session: MachineSession) async throws -> [String: [FileEntry]?] {
        guard !folders.isEmpty else { return [:] }
        let result = try await session.exec(line: listScript(folders: folders), timeout: 20)
        return parseListing(result.stdoutText)
    }

    /// Every file path under a folder, for search.
    @MainActor public static func index(folder: String, session: MachineSession) async throws -> [String] {
        let result = try await session.exec(line: indexScript(folder: folder), timeout: 30)
        return result.stdoutText.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    /// Reads a text file. A long file is cut at `lineLimit` lines.
    @MainActor public static func read(path: String, session: MachineSession) async throws -> FileText {
        do {
            let result = try await session.call("file.read", ["path": .string(path), "limit": .number(Double(lineLimit))])
            return FileText(text: result["text"]?.stringValue ?? "", totalLines: result["lines"]?.intValue ?? 0)
        } catch let error as RPCError {
            throw FileError(error.kind == "not_text" ? "This file is not text." : error.message, notText: error.kind == "not_text")
        }
    }

    /// Reads a file's bytes, for a picture. Files over `limit` bytes are refused, because
    /// the bytes travel as text and a large one would stall the connection.
    @MainActor public static func readBytes(path: String, session: MachineSession, limit: Int = 12_000_000) async throws -> Data {
        let word = shellWord(path)
        let line = "s=$(wc -c < \(word) | tr -d ' '); [ \"$s\" -le \(limit) ] || { printf HPBIG; exit 0; }; cat \(word)"
        let result = try await session.exec(line: line, timeout: 30)
        // Core sends what the command wrote as base64, so the file's bytes arrive whole.
        guard let data = Data(base64Encoded: result.stdout), !data.isEmpty else { throw FileError("This file could not be read.") }
        if data.count == 5, String(decoding: data, as: UTF8.self) == "HPBIG" { throw FileError("This file is too large to show.") }
        return data
    }

    /// The paths that fit what the person typed, best first. A match in the file's name
    /// beats a match in its folders, and the start of the name beats the middle.
    public static func search(_ query: String, in paths: [String], limit: Int = 80) -> [String] {
        let needle = query.lowercased().filter { $0 != " " }
        guard !needle.isEmpty else { return [] }
        var hits: [(score: Int, path: String)] = []
        for path in paths {
            let lower = path.lowercased()
            let name = lower.split(separator: "/").last.map(String.init) ?? lower
            var score: Int
            if name == needle { score = 0 }
            else if name.hasPrefix(needle) { score = 1 }
            else if name.contains(needle) { score = 2 }
            else if lower.contains(needle) { score = 3 }
            else if inOrder(needle, in: name) { score = 4 }
            else if inOrder(needle, in: lower) { score = 5 }
            else { continue }
            // Among equal matches the shorter path is the more likely one.
            score = score * 1000 + min(path.count, 999)
            hits.append((score, path))
        }
        return hits.sorted { $0.score != $1.score ? $0.score < $1.score : $0.path < $1.path }.prefix(limit).map(\.path)
    }

    /// True when the letters of `needle` appear in `text` in the same order.
    static func inOrder(_ needle: String, in text: String) -> Bool {
        var rest = text[...]
        for letter in needle {
            guard let at = rest.firstIndex(of: letter) else { return false }
            rest = rest[rest.index(after: at)...]
        }
        return true
    }

    /// The highlight.js name of the language a file is written in, from its name. Nil when
    /// the name says nothing, and the file then shows as plain text.
    public static func language(forFile name: String) -> String? {
        let lower = name.lowercased()
        if let exact = byName[lower] { return exact }
        if lower.hasPrefix("dockerfile") { return "dockerfile" }
        if lower.hasPrefix(".env") { return "bash" }
        guard let dot = lower.lastIndex(of: "."), dot != lower.startIndex else { return nil }
        return byExtension[String(lower[lower.index(after: dot)...])]
    }

    /// True when the name is one of the picture kinds the app can draw.
    public static func isPicture(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "ico", "icns", "pdf"].contains(name[name.index(after: dot)...].lowercased())
    }

    static let byName: [String: String] = [
        "makefile": "makefile", "gnumakefile": "makefile", "dockerfile": "dockerfile", "containerfile": "dockerfile",
        "cmakelists.txt": "cmake", "gemfile": "ruby", "rakefile": "ruby", "podfile": "ruby", "fastfile": "ruby", "brewfile": "ruby",
        "vagrantfile": "ruby", "package.resolved": "json", ".gitignore": "bash", ".dockerignore": "bash", ".gitattributes": "bash",
        ".zshrc": "bash", ".bashrc": "bash", ".bash_profile": "bash", ".zprofile": "bash", ".profile": "bash", ".editorconfig": "ini",
        ".gitconfig": "ini", ".npmrc": "ini", "go.mod": "go", "go.sum": "plaintext", "nginx.conf": "nginx", "caddyfile": "nginx",
        "procfile": "yaml", "composer.lock": "json", ".prettierrc": "json", ".eslintrc": "json", ".babelrc": "json", "justfile": "makefile",
    ]

    static let byExtension: [String: String] = [
        "swift": "swift", "m": "objectivec", "mm": "objectivec", "h": "objectivec", "c": "c", "cc": "cpp", "cpp": "cpp", "cxx": "cpp",
        "hpp": "cpp", "hh": "cpp", "hxx": "cpp", "cs": "csharp", "fs": "fsharp", "fsx": "fsharp", "vb": "vbnet",
        "go": "go", "rs": "rust", "zig": "c", "java": "java", "kt": "kotlin", "kts": "kotlin", "scala": "scala", "sc": "scala",
        "groovy": "groovy", "gradle": "gradle", "clj": "clojure", "cljs": "clojure", "cljc": "clojure", "edn": "clojure",
        "py": "python", "pyi": "python", "pyw": "python", "rb": "ruby", "erb": "erb", "gemspec": "ruby", "rake": "ruby",
        "php": "php", "phtml": "php", "blade": "php", "pl": "perl", "pm": "perl", "lua": "lua", "r": "r", "jl": "julia",
        "dart": "dart", "ex": "elixir", "exs": "elixir", "erl": "erlang", "hrl": "erlang", "hs": "haskell", "lhs": "haskell",
        "ml": "ocaml", "mli": "ocaml", "elm": "elm", "nim": "nim", "cr": "crystal", "d": "d", "pas": "delphi", "pp": "puppet",
        "f": "fortran", "f90": "fortran", "f95": "fortran", "for": "fortran", "ada": "ada", "adb": "ada", "ads": "ada",
        "lisp": "lisp", "lsp": "lisp", "el": "lisp", "scm": "scheme", "ss": "scheme", "rkt": "scheme", "pro": "prolog",
        "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "javascript", "ts": "typescript", "mts": "typescript",
        "cts": "typescript", "tsx": "typescript", "coffee": "coffeescript", "vue": "xml", "svelte": "xml", "astro": "xml",
        "html": "xml", "htm": "xml", "xhtml": "xml", "xml": "xml", "svg": "xml", "plist": "xml", "xib": "xml", "storyboard": "xml",
        "xsl": "xml", "xsd": "xml", "rss": "xml", "atom": "xml", "entitlements": "xml", "csproj": "xml", "resx": "xml",
        "css": "css", "scss": "scss", "sass": "scss", "less": "less", "styl": "stylus",
        "json": "json", "jsonc": "json", "json5": "json", "jsonl": "json", "ndjson": "json", "geojson": "json", "webmanifest": "json",
        "ipynb": "json", "lock": "yaml", "yml": "yaml", "yaml": "yaml", "toml": "ini", "ini": "ini", "cfg": "ini", "conf": "ini",
        "properties": "properties", "env": "bash", "xcconfig": "ini", "pbxproj": "plaintext",
        "md": "markdown", "markdown": "markdown", "mdx": "markdown", "rst": "plaintext", "adoc": "asciidoc", "tex": "latex",
        "sty": "latex", "bib": "latex",
        "sh": "bash", "bash": "bash", "zsh": "bash", "ksh": "bash", "fish": "bash", "command": "bash", "ps1": "powershell",
        "psm1": "powershell", "bat": "dos", "cmd": "dos", "awk": "awk", "sed": "bash", "tcl": "tcl", "vim": "vim",
        "sql": "sql", "psql": "pgsql", "pgsql": "pgsql", "graphql": "graphql", "gql": "graphql", "proto": "protobuf",
        "thrift": "thrift", "tf": "ruby", "tfvars": "ruby", "hcl": "ruby", "nix": "nix", "cmake": "cmake", "mk": "makefile",
        "mak": "makefile", "dockerfile": "dockerfile", "diff": "diff", "patch": "diff", "log": "accesslog",
        "asm": "x86asm", "s": "armasm", "wasm": "wasm", "wat": "wasm", "glsl": "glsl", "vert": "glsl", "frag": "glsl", "metal": "cpp",
        "hlsl": "cpp", "v": "verilog", "sv": "verilog", "vhd": "vhdl", "vhdl": "vhdl", "sol": "javascript",
        "twig": "twig", "hbs": "handlebars", "handlebars": "handlebars", "mustache": "handlebars", "ejs": "xml", "haml": "haml",
        "pug": "plaintext", "jade": "plaintext", "liquid": "xml", "njk": "django", "jinja": "django", "j2": "django",
        "csv": "plaintext", "tsv": "plaintext", "txt": "plaintext", "text": "plaintext", "strings": "c", "applescript": "applescript",
        "scpt": "applescript", "gd": "python", "bas": "basic", "cob": "plaintext", "http": "http", "rest": "http",
        "matlab": "matlab", "mat": "matlab", "sas": "sas", "do": "stata", "smali": "smali", "qml": "qml", "ino": "arduino",
    ]
}
