//
// GitStyle.swift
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

extension Theme {
    /// The color of lines that were added.
    var gitAdded: SwiftUI.Color { SwiftUI.Color(status.done) }
    /// The color of lines that were removed.
    var gitRemoved: SwiftUI.Color { SwiftUI.Color(status.error) }

    /// The color that marks a kind of change. Each kind has its own, so a list can be read by color.
    func gitColor(_ kind: GitChangeKind) -> SwiftUI.Color {
        let ansi = terminal.ansi
        switch kind {
        case .modified: return SwiftUI.Color(status.blocked)
        case .added: return SwiftUI.Color(status.done)
        case .deleted: return SwiftUI.Color(status.error)
        case .untracked: return ansi.count > 6 ? SwiftUI.Color(ansi[6]) : SwiftUI.Color(interface.accent)
        case .conflicted: return ansi.count > 5 ? SwiftUI.Color(ansi[5]) : SwiftUI.Color(status.error)
        }
    }

    /// A color for a person, always the same for the same name, so a history can be read by who wrote what.
    func gitColor(forAuthor name: String) -> SwiftUI.Color {
        let pool = [1, 2, 3, 4, 5, 6].compactMap { terminal.ansi.indices.contains($0) ? terminal.ansi[$0] : nil }
        guard !pool.isEmpty else { return SwiftUI.Color(interface.accent) }
        // Swift's own hash changes from launch to launch, and a person's color must not.
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        return SwiftUI.Color(pool[sum % pool.count])
    }
}

/// The sizes of the git views. A screen that is touched needs taller rows and larger type.
struct GitSizes {
    #if os(iOS)
    static let touch = true
    #else
    static let touch = false
    #endif
    /// The size of a list's main text.
    let text: Double
    /// The size of the small text under and beside it.
    let detail: Double
    /// The height of one line of a list.
    let row: Double
    /// The room at the sides of a list.
    let inset: Double
    /// The height of a button in a bar.
    let control: Double

    /// Takes the sizes from the theme's text size.
    init(_ theme: Theme) {
        let base = theme.metrics.uiFontSize
        text = Self.touch ? base - 1 : base
        detail = Self.touch ? base - 4 : base - 2
        row = Self.touch ? 46 : 26
        inset = Self.touch ? 16 : 10
        control = Self.touch ? 34 : 22
    }
}

/// Puts text on the clipboard of the device.
enum GitClipboard {
    /// Copies text.
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// The small colored square with the letter of a kind of change.
struct GitBadge: View {
    @Environment(\.theme) private var theme
    let kind: GitChangeKind

    var body: some View {
        let sizes = GitSizes(theme)
        let side = sizes.detail + 7
        Text(kind.letter)
            .font(.system(size: sizes.detail, weight: .bold, design: .rounded))
            .foregroundStyle(theme.gitColor(kind))
            .frame(width: side, height: side)
            .background(theme.gitColor(kind).opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel(kind.title)
    }
}

/// How many lines were added and removed, in their colors.
struct GitCounts: View {
    @Environment(\.theme) private var theme
    let additions: Int
    let deletions: Int
    var binary = false

    var body: some View {
        let sizes = GitSizes(theme)
        HStack(spacing: 5) {
            if binary {
                Text("binary").foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            } else {
                if additions > 0 { Text("+\(additions)").foregroundStyle(theme.gitAdded) }
                if deletions > 0 { Text("−\(deletions)").foregroundStyle(theme.gitRemoved) }
            }
        }
        .font(.system(size: sizes.detail, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(binary ? "Binary file" : "\(additions) lines added, \(deletions) removed")
    }
}

/// A thin bar that shows the share of added and removed lines.
struct GitShareBar: View {
    @Environment(\.theme) private var theme
    let additions: Int
    let deletions: Int

    var body: some View {
        GeometryReader { area in
            let total = max(additions + deletions, 1)
            HStack(spacing: additions > 0 && deletions > 0 ? 2 : 0) {
                Capsule().fill(theme.gitAdded).frame(width: area.size.width * Double(additions) / Double(total))
                Capsule().fill(theme.gitRemoved)
            }
        }
        .frame(height: 3)
        .opacity(additions + deletions > 0 ? 1 : 0)
        .accessibilityHidden(true)
    }
}

/// The round mark with a person's initials, in that person's color.
struct GitAvatar: View {
    @Environment(\.theme) private var theme
    let name: String
    let size: Double

    var body: some View {
        let color = theme.gitColor(forAuthor: name)
        Text(initials)
            .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.18), in: Circle())
            .accessibilityHidden(true)
    }

    /// The first letters of the first and last word of the name.
    private var initials: String {
        let words = name.split(separator: " ")
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first }
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }
}

/// One quiet message in place of a list that has nothing to show.
struct GitNote: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        let sizes = GitSizes(theme)
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: sizes.text * 2.2, weight: .light))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                .padding(.bottom, 4)
            Text(title)
                .font(.system(size: sizes.text, weight: .semibold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            Text(detail)
                .font(.system(size: sizes.detail))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

/// One line of a list, with the look of a line that can be picked.
struct GitRowBackground: ViewModifier {
    @Environment(\.theme) private var theme
    @State private var hovering = false

    /// Draws the hover shape behind the line, and makes all of the line take the click.
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius)
                    .fill(SwiftUI.Color(theme.interface.hover).opacity(hovering ? 1 : 0))
                    .padding(.horizontal, 4)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
