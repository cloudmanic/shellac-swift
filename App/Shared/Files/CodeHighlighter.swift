//
// CodeHighlighter.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import JavaScriptCore
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage

extension UIColor {
    /// Builds a UIKit color from a theme color.
    convenience init(hex: HexColor) {
        let c = hex.rgba
        self.init(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}
#endif

/// The look of code: the font and the colors. Every color comes from the theme.
struct CodeStyle: Equatable {
    var theme: Theme
    var fontName: String
    var fontSize: Double

    /// The code font, or the system's fixed-width font when the named one is not installed.
    var font: PlatformFont {
        PlatformFont(name: fontName, size: fontSize) ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    /// The code font slanted, for comments.
    var italicFont: PlatformFont {
        #if os(macOS)
        NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        #else
        font.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: fontSize) } ?? font
        #endif
    }

    /// The code font heavy, for headings.
    var boldFont: PlatformFont {
        #if os(macOS)
        NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        #else
        font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: fontSize) } ?? font
        #endif
    }

    /// The color of one kind of word, by its highlight.js name. Nil means the plain text color.
    func color(for scope: String) -> HexColor? {
        let ansi = theme.terminal.ansi
        guard ansi.count >= 8 else { return nil }
        switch scope {
        case "comment", "quote": return theme.interface.textTertiary
        case "meta", "doctag", "punctuation", "operator": return theme.interface.textSecondary
        case "keyword", "selector-tag", "selector-pseudo", "selector-attr": return ansi[5]
        case "string", "regexp", "addition", "char": return ansi[2]
        case "number", "literal", "symbol", "bullet", "link": return ansi[3]
        case "title", "section", "name", "selector-id", "selector-class": return ansi[4]
        case "type", "built_in", "class", "tag": return ansi[6]
        case "attr", "attribute", "property", "variable", "template-variable", "deletion", "subst": return ansi[1]
        default: return nil
        }
    }
}

/// Colors source code with highlight.js, which knows about 190 languages. The script runs
/// in the system's JavaScript engine, on its own queue, so a long file never stalls the window.
final class CodeHighlighter: @unchecked Sendable {
    static let shared = CodeHighlighter()

    private let queue = DispatchQueue(label: "com.cloudmanic.shellac.highlight", qos: .userInitiated)
    private var context: JSContext?
    private var loaded = false

    /// Files over this many characters show without colors, because coloring them takes
    /// too long to be worth the wait.
    static let limit = 600_000

    /// The text with the plain look: the code font and the theme's text color.
    static func plain(_ text: String, style: CodeStyle) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: style.font, .foregroundColor: PlatformColor(hex: style.theme.terminal.foreground)])
    }

    /// The text with the colors of its language. Nil when the language is not known or
    /// the file is too long, and the caller keeps the plain look.
    func highlight(_ text: String, language: String, style: CodeStyle) async -> NSAttributedString? {
        guard language != "plaintext", text.utf16.count <= Self.limit else { return nil }
        return await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.render(text, language: language, style: style)) }
        }
    }

    /// Loads highlight.js once. It is a large script, so it is not read until a file is opened.
    private func engine() -> JSContext? {
        if loaded { return context }
        loaded = true
        guard let url = Bundle.main.url(forResource: "highlight.min", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8), let made = JSContext() else { return nil }
        made.evaluateScript(script)
        made.evaluateScript("function highlightCode(code, lang) { if (!hljs.getLanguage(lang)) return null; try { return hljs.highlight(code, {language: lang, ignoreIllegals: true}).value } catch (e) { return null } }")
        context = made
        return made
    }

    /// Runs highlight.js and turns its marked-up answer into styled text.
    private func render(_ text: String, language: String, style: CodeStyle) -> NSAttributedString? {
        guard let html = engine()?.objectForKeyedSubscript("highlightCode")?.call(withArguments: [text, language]), html.isString,
              let marked = html.toString() else { return nil }
        let (plain, runs) = Self.parse(marked)
        let result = NSMutableAttributedString(attributedString: Self.plain(plain, style: style))
        let italic = style.italicFont
        let bold = style.boldFont
        for run in runs where run.range.length > 0 {
            if let color = style.color(for: run.scope) { result.addAttribute(.foregroundColor, value: PlatformColor(hex: color), range: run.range) }
            if run.scope == "comment" || run.scope == "emphasis" { result.addAttribute(.font, value: italic, range: run.range) }
            if run.scope == "strong" || run.scope == "section" { result.addAttribute(.font, value: bold, range: run.range) }
        }
        return result
    }

    /// Reads highlight.js markup: text with `<span class="hljs-…">` around each colored part.
    /// Gives the bare text and where each kind of word is in it. An inner part comes after
    /// the part around it, so its color wins.
    static func parse(_ html: String) -> (text: String, runs: [(scope: String, range: NSRange)]) {
        var text = ""
        var length = 0
        var runs: [(scope: String, range: NSRange)] = []
        var open: [(scope: String?, start: Int, slot: Int)] = []
        var rest = html[...]

        /// Adds bare text and keeps count of its length the way NSRange counts.
        func add(_ piece: Substring) {
            guard !piece.isEmpty else { return }
            let plain = piece.contains("&") ? unescape(piece) : String(piece)
            text += plain
            length += plain.utf16.count
        }

        while let lt = rest.firstIndex(of: "<") {
            add(rest[..<lt])
            guard let gt = rest[lt...].firstIndex(of: ">") else { rest = rest[lt...]; break }
            let tag = rest[rest.index(after: lt)..<gt]
            if tag.hasPrefix("/") {
                if let last = open.popLast(), last.scope != nil { runs[last.slot].range = NSRange(location: last.start, length: length - last.start) }
            } else {
                // The first class names the kind of word. Later classes only refine it.
                var scope: String?
                if let from = tag.range(of: "class=\"") {
                    let names = tag[from.upperBound...].prefix { $0 != "\"" }
                    scope = names.split(separator: " ").first { $0.hasPrefix("hljs-") }.map { String($0.dropFirst(5)) }
                }
                if let scope { runs.append((scope, NSRange(location: length, length: 0))) }
                open.append((scope, length, runs.count - 1))
            }
            rest = rest[rest.index(after: gt)...]
        }
        add(rest)
        return (text, runs)
    }

    /// Turns the few HTML codes highlight.js writes back into their characters.
    static func unescape(_ piece: Substring) -> String {
        piece.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }
}
