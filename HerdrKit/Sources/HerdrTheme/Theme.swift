//
// Theme.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// A color as `#rrggbb` or `#rrggbbaa`. Colors are stored as text so a theme is a plain file
/// a person can read and edit.
public struct HexColor: Codable, Equatable, Hashable, Sendable, ExpressibleByStringLiteral {
    public var hex: String

    /// Wraps a hex string.
    public init(_ hex: String) { self.hex = hex }
    /// Lets a string literal stand in for a color.
    public init(stringLiteral value: String) { self.hex = value }

    /// Decodes from a bare string.
    public init(from decoder: Decoder) throws {
        hex = try decoder.singleValueContainer().decode(String.self)
    }

    /// Encodes as a bare string.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(hex)
    }

    /// Red, green, blue and alpha as 0...1. An unreadable value becomes magenta so a broken
    /// theme is obvious instead of invisible.
    public var rgba: (r: Double, g: Double, b: Double, a: Double) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return (1, 0, 1, 1) }
        if s.count == 6 {
            return (Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255, 1)
        }
        return (Double((v >> 24) & 0xff) / 255, Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
    }

    /// The color as `#rrggbb`, which is the form Core's display facts use.
    public var rgbHex: String {
        let c = rgba
        return String(format: "#%02x%02x%02x", Int(c.r * 255), Int(c.g * 255), Int(c.b * 255))
    }
}

/// The colors of the app's own interface.
public struct InterfaceColors: Codable, Equatable, Sendable {
    public var window: HexColor
    public var sidebar: HexColor
    public var content: HexColor
    public var elevated: HexColor
    public var border: HexColor
    public var divider: HexColor
    public var textPrimary: HexColor
    public var textSecondary: HexColor
    public var textTertiary: HexColor
    public var accent: HexColor
    public var accentText: HexColor
    public var selection: HexColor
    public var hover: HexColor
    public var focusRing: HexColor
}

/// The colors that show an agent's state.
public struct StatusColors: Codable, Equatable, Sendable {
    public var blocked: HexColor
    public var error: HexColor
    public var done: HexColor
    public var working: HexColor
    public var idle: HexColor
}

/// The colors inside a terminal.
public struct TerminalColors: Codable, Equatable, Sendable {
    public var background: HexColor
    public var foreground: HexColor
    public var cursor: HexColor
    public var selection: HexColor
    /// The 16 ANSI colors: 8 normal, then 8 bright.
    public var ansi: [HexColor]
}

/// Sizes and spacing. Views read these instead of fixed numbers so a theme can change density.
public struct Metrics: Codable, Equatable, Sendable {
    public var cornerRadius: Double
    public var smallCornerRadius: Double
    public var spacing: Double
    public var sidebarRowHeight: Double
    public var tabBarHeight: Double
    public var paneGap: Double
    public var panePadding: Double
    public var uiFontSize: Double
}

/// One complete look for the app. Every visual value a view uses comes from here.
public struct Theme: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// True for a dark look, so system controls and the window match it.
    public var isDark: Bool
    public var interface: InterfaceColors
    public var status: StatusColors
    public var terminal: TerminalColors
    public var metrics: Metrics
}

extension Metrics {
    /// The standard sizes both built-in themes share.
    public static let standard = Metrics(
        cornerRadius: 10, smallCornerRadius: 6, spacing: 8, sidebarRowHeight: 30,
        tabBarHeight: 38, paneGap: 1, panePadding: 8, uiFontSize: 13
    )
}

extension Metrics {
    /// The sizes for a screen that is touched: larger text, and rows a finger can hit.
    public static let touch = Metrics(
        cornerRadius: 12, smallCornerRadius: 8, spacing: 10, sidebarRowHeight: 52,
        tabBarHeight: 44, paneGap: 1, panePadding: 4, uiFontSize: 16
    )
}

extension Theme {
    /// The built-in light look.
    public static let light = Theme(
        id: "light", name: "Light", isDark: false,
        interface: InterfaceColors(
            window: "#f5f5f7", sidebar: "#ececee", content: "#ffffff", elevated: "#ffffff",
            border: "#d9d9de", divider: "#e3e3e8",
            textPrimary: "#1d1d1f", textSecondary: "#5f5f66", textTertiary: "#9a9aa1",
            accent: "#0a72ef", accentText: "#ffffff", selection: "#0a72ef24", hover: "#0000000d",
            focusRing: "#0a72ef"
        ),
        status: StatusColors(blocked: "#f08c00", error: "#e03131", done: "#2f9e44", working: "#0a72ef", idle: "#a8a8ae"),
        terminal: TerminalColors(
            background: "#ffffff", foreground: "#24292f", cursor: "#0a72ef", selection: "#0a72ef33",
            ansi: [
                "#24292f", "#cf222e", "#116329", "#9a6700", "#0969da", "#8250df", "#1b7c83", "#6e7781",
                "#57606a", "#a40e26", "#1a7f37", "#7d4e00", "#218bff", "#a475f9", "#3192aa", "#8c959f",
            ]
        ),
        metrics: .standard
    )

    /// The built-in dark look.
    public static let dark = Theme(
        id: "dark", name: "Dark", isDark: true,
        interface: InterfaceColors(
            window: "#1c1c1e", sidebar: "#232326", content: "#161618", elevated: "#2c2c2f",
            border: "#3a3a3e", divider: "#2e2e32",
            textPrimary: "#f5f5f7", textSecondary: "#a1a1a8", textTertiary: "#6c6c73",
            accent: "#3b93ff", accentText: "#ffffff", selection: "#3b93ff33", hover: "#ffffff12",
            focusRing: "#3b93ff"
        ),
        status: StatusColors(blocked: "#ffb340", error: "#ff6961", done: "#40c463", working: "#3b93ff", idle: "#6c6c73"),
        terminal: TerminalColors(
            background: "#161618", foreground: "#e6e6ea", cursor: "#3b93ff", selection: "#3b93ff55",
            ansi: [
                "#3a3a3e", "#ff6b6b", "#51cf66", "#fcc419", "#4dabf7", "#b197fc", "#3bc9db", "#c9c9d1",
                "#6c6c73", "#ff8787", "#69db7c", "#ffd43b", "#74c0fc", "#d0bfff", "#66d9e8", "#f5f5f7",
            ]
        ),
        metrics: .standard
    )

    /// Every built-in theme.
    public static let builtIn: [Theme] = [.light, .dark]
}

/// Which theme the app uses.
public enum ThemeMode: String, Codable, CaseIterable, Sendable {
    /// Follow the Mac's appearance.
    case system
    case light
    case dark

    /// The name shown in Settings.
    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// Picks the theme for this mode, given whether the system is in dark appearance.
    public func resolve(systemIsDark: Bool) -> Theme {
        switch self {
        case .system: return systemIsDark ? .dark : .light
        case .light: return .light
        case .dark: return .dark
        }
    }
}
