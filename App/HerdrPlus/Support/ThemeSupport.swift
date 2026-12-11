//
// ThemeSupport.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import HerdrKit
import SwiftUI

extension NSColor {
    /// Builds an AppKit color from a theme color.
    convenience init(hex: HexColor) {
        let c = hex.rgba
        self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}

extension SwiftUI.Color {
    /// Builds a SwiftUI color from a theme color.
    init(_ hex: HexColor) {
        let c = hex.rgba
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }
}

extension Theme {
    /// The theme's color for an agent state.
    func color(for state: AgentState?) -> SwiftUI.Color {
        switch state {
        case .blocked: return SwiftUI.Color(status.blocked)
        case .error: return SwiftUI.Color(status.error)
        case .done: return SwiftUI.Color(status.done)
        case .working: return SwiftUI.Color(status.working)
        case .idle, .other, .none: return SwiftUI.Color(status.idle)
        }
    }
}

extension AgentState {
    /// The word shown for a state.
    var title: String {
        switch self {
        case .blocked: return "Needs you"
        case .error: return "Error"
        case .done: return "Done"
        case .working: return "Working"
        case .idle: return "Idle"
        case .other: return "Active"
        }
    }
}

/// Makes the theme available to every view below the root.
private struct ThemeKey: EnvironmentKey {
    static let defaultValue: Theme = .dark
}

extension EnvironmentValues {
    /// The current theme. Views read every color and size from here.
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// The small colored dot that shows an agent's state. A working agent pulses so it can be
/// told from an idle one at a glance; the pulse is dropped when the person asks for reduced motion.
struct StatusDot: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var state: AgentState?
    var unseen = false
    var size: CGFloat = 8
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(theme.color(for: state))
            .frame(width: size, height: size)
            .overlay {
                if unseen {
                    Circle().stroke(theme.color(for: state).opacity(0.35), lineWidth: 2).frame(width: size + 5, height: size + 5)
                }
            }
            .opacity(state == .working && pulse ? 0.35 : 1)
            .animation(state == .working && !reduceMotion ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: pulse)
            .onAppear { pulse = state == .working && !reduceMotion }
            .onChange(of: state) { _, new in pulse = new == .working && !reduceMotion }
            .accessibilityLabel(state?.title ?? "No status")
    }
}

/// A plain icon button that shows a hover background, used in the tab bar and sidebar.
struct IconButton: View {
    @Environment(\.theme) private var theme
    var symbol: String
    var help: String
    var size: CGFloat = 26
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius).fill(SwiftUI.Color(theme.interface.hover).opacity(hovering ? 1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
