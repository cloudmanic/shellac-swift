//
// ChatMetrics.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Every size of the chat view, in one place. All of them come from the reading size, so
/// the whole view grows and shrinks with the person's text size.
struct ChatMetrics: Equatable {
    /// The size of the words of an answer.
    var b: CGFloat
    var mac: Bool
    /// The width of the pane the chat is in.
    var width: CGFloat
    /// True when the person wants the conversation as wide as the pane.
    var fullWidth = false

    /// The kinds of rows, for the room between two of them.
    enum Row { case person, picture, command, words, tools, turnEnd, working }

    /// Sizes for a theme and a pane. A Mac reads one point larger than its controls, because
    /// the control size is too small for paragraphs.
    init(theme: Theme, mac: Bool, width: CGFloat, fullWidth: Bool = false) {
        self.b = CGFloat(theme.metrics.uiFontSize) + (mac ? 1 : 0)
        self.mac = mac
        self.width = width
        self.fullWidth = fullWidth
    }

    /// A length of `k` reading sizes, on whole points.
    func u(_ k: CGFloat) -> CGFloat { (k * b).rounded() }

    /// True in a pane as narrow as a phone held upright.
    var compact: Bool { width < 500 }
    /// The room added between the lines of a paragraph.
    var lineSpacing: CGFloat { u(0.3) }
    /// The height of one line of words.
    var lineHeight: CGFloat { ceil(b * 1.2) }
    /// The strip at the left of an answer that holds its dot and the tool icons.
    var gutter: CGFloat { min(max(u(compact ? 1.3 : 1.5), 20), 30) }
    /// Where the dot and the icons are centered in the strip.
    var railCenter: CGFloat { u(0.6) }
    /// The room at each side of the conversation.
    var margin: CGFloat { compact ? 16 : 24 }
    /// The widest a line of words gets, about 88 letters.
    var measure: CGFloat { fullWidth ? .infinity : 40 * b }
    /// The widest the conversation gets. Code and tables may use all of it.
    var column: CGFloat { fullWidth ? .infinity : gutter + 44 * b }
    /// The room an answer's blocks have, to the right of the strip.
    var contentWidth: CGFloat { max(120, min(column, width - 2 * margin) - gutter) }
    /// The widest one of the person's messages gets.
    var bubbleWidth: CGFloat { max(160, min(column, width - 2 * margin) * 0.8) }
    /// The size of code.
    var codeSize: CGFloat { u(compact ? 0.8 : 0.86) }
    /// The size of small labels.
    var smallSize: CGFloat { u(0.82) }

    /// The room between two rows of the conversation.
    func gap(after previous: Row?, before next: Row) -> CGFloat {
        guard let previous else { return 0 }
        let personSide: Set<Row> = [.person, .picture, .command]
        switch (personSide.contains(previous), personSide.contains(next)) {
        case (true, true):
            if previous == .picture { return next == .picture ? 4 : u(0.3) }
            return u(previous == .command || next == .command ? 0.8 : 0.6)
        case (true, false):
            return u(1.3)
        case (false, true):
            return u(previous == .turnEnd ? 2.3 : 2.6)
        case (false, false):
            if next == .turnEnd || next == .working { return u(0.85) }
            switch (previous, next) {
            case (.words, .tools): return u(mac ? 0.45 : 0.3)
            case (.tools, .words): return u(mac ? 0.75 : 0.5)
            case (.tools, .tools): return 0
            case (.turnEnd, _): return u(1.3)
            default: return u(0.8)
            }
        }
    }

    /// The room between two blocks of an answer. `tight` is for the blocks inside a list item.
    func gap(after previous: MarkdownNode, before next: MarkdownNode, tight: Bool) -> CGFloat {
        if tight {
            if case .list = next { return u(0.25) }
            return u(0.5)
        }
        // A heading and a label hold on to what comes after them: much air above, little below.
        switch (previous, next) {
        case (.heading, .heading), (.heading, .label), (.label, .heading), (.label, .label): return u(0.6)
        case (_, .heading(_, let level)): return u(level == 1 ? 1.7 : level == 2 ? 1.5 : level == 3 ? 1.3 : 1.15)
        case (_, .label): return u(1.15)
        case (.heading(_, let level), _): return u(level == 1 ? 0.6 : level == 2 ? 0.5 : level == 3 ? 0.4 : 0.3)
        case (.label, _): return u(0.3)
        case (.rule, _), (_, .rule): return u(1.3)
        case (.code, _), (_, .code), (.table, _), (_, .table), (.quote, _), (_, .quote): return u(0.85)
        case (.paragraph, .list): return u(0.45)
        default: return u(0.8)
        }
    }

    /// The size and weight of a heading.
    func heading(_ level: Int) -> (size: CGFloat, bold: Bool) {
        switch level {
        case 1: return (u(1.43), true)
        case 2: return (u(1.22), false)
        case 3: return (u(1.07), false)
        default: return (b, false)
        }
    }
}

private struct ChatMetricsKey: EnvironmentKey {
    static let defaultValue = ChatMetrics(theme: .light, mac: true, width: 700)
}

extension EnvironmentValues {
    /// The sizes of the chat view this view is in.
    var chat: ChatMetrics {
        get { self[ChatMetricsKey.self] }
        set { self[ChatMetricsKey.self] = newValue }
    }
}

/// Fetches the pictures one tool returned. They are not sent with the conversation.
typealias ToolPictures = @MainActor @Sendable (String) async -> [ChatImage]

private struct ToolPicturesKey: EnvironmentKey {
    static let defaultValue: ToolPictures? = nil
}

extension EnvironmentValues {
    /// How a tool's row gets its pictures, or nil where there is no conversation to ask.
    var toolPictures: ToolPictures? {
        get { self[ToolPicturesKey.self] }
        set { self[ToolPicturesKey.self] = newValue }
    }
}

extension Theme {
    /// The one neutral fill of the chat: the text color, very thin. A dark theme needs a
    /// little more of it to show.
    func wash(_ dark: Double, _ light: Double) -> SwiftUI.Color {
        SwiftUI.Color(interface.textPrimary).opacity(isDark ? dark : light)
    }

    /// The ink of code inside a sentence: the terminal's own violet, so code reads as code
    /// without a box around it.
    var codeInk: HexColor {
        let index = isDark ? 13 : 5
        return terminal.ansi.count > index ? terminal.ansi[index] : interface.textPrimary
    }
}

/// Switches for the app's own tests.
enum ChatTesting {
    /// Tool rows start open, so a test can take a picture of what is inside them.
    static var openTools = false
    /// Posted with a string, to put that text in the search box of the spaces list.
    static let spacesSearch = Notification.Name("ChatTesting.spacesSearch")
}

/// Puts text on the clipboard.
enum Clipboard {
    /// Copies `text`, replacing what the clipboard held.
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// One thin line, as thin as the screen can draw.
struct Hairline: View {
    @Environment(\.displayScale) private var scale
    let color: HexColor
    var vertical = false

    var body: some View {
        Rectangle().fill(SwiftUI.Color(color)).frame(width: vertical ? 1 / scale : nil, height: vertical ? nil : 1 / scale)
    }
}
