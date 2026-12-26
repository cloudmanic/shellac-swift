//
// AgentButtonRow.swift
// Shellac
//
// Created on 2026-12-26.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The answer buttons an agent offers, over the place where the person types. The first one
/// stands out, because the agent puts the answer it recommends first.
struct AgentButtonRow: View {
    let buttons: [String]
    let press: (String) -> Void

    var body: some View {
        WrappingRow(spacing: 8) {
            ForEach(Array(buttons.enumerated()), id: \.element) { index, text in
                Button(text) { press(text) }
                    .buttonStyle(AgentButtonStyle(first: index == 0))
                    .accessibilityHint("Sends this answer to the agent")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The look of an answer button. On a phone it is as tall as a finger needs.
private struct AgentButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    let first: Bool

    /// Draws the button in the accent color when it is the first, and as an outline when not.
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        let height: CGFloat = 28, side: CGFloat = 14
        #else
        let height: CGFloat = 44, side: CGFloat = 18
        #endif
        configuration.label
            .font(.system(size: theme.metrics.uiFontSize, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(SwiftUI.Color(first ? theme.interface.accentText : theme.interface.textPrimary))
            .padding(.horizontal, side)
            .frame(minHeight: height)
            .background(SwiftUI.Color(first ? theme.interface.accent : theme.interface.elevated), in: Capsule())
            .overlay(Capsule().strokeBorder(SwiftUI.Color(theme.interface.border), lineWidth: first ? 0 : 1))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Puts views side by side and starts a new line when the next one does not fit.
private struct WrappingRow: Layout {
    let spacing: CGFloat

    /// The place of each view in a given width, and the size of all of them.
    private func arrange(_ subviews: Subviews, width: CGFloat) -> (places: [CGRect], size: CGSize) {
        var places: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            // A text wider than the pane is cut at the end and does not leave the pane.
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            places.append(CGRect(x: x, y: y, width: min(size.width, width), height: size.height))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return (places, CGSize(width: min(widest, width), height: y + line))
    }

    /// The room the lines need.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    /// Puts each view in its place.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, arrange(subviews, width: bounds.width).places) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}
