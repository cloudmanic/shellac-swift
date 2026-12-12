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
