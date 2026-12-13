//
// ConnectionBanner.swift
// Shellac
//
// Created on 2026-12-13.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// A small card that says the network or a machine's line is down and that the app is
/// getting it back. It shows on every screen, so a message that cannot be sent is never a
/// mystery. A tap tries again at once.
struct ConnectionBanner: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    /// The one machine this screen is about, or nil for a screen about every machine.
    var machineID: String?

    var body: some View {
        Group {
            if let words {
                Button { model.retryLines() } label: { card(words) }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Tries to connect again now")
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: words)
    }

    /// The card: a spinner or a symbol, and two lines of text.
    private func card(_ words: Words) -> some View {
        HStack(spacing: 10) {
            if words.offline {
                Image(systemName: "wifi.slash")
                    .font(.system(size: theme.metrics.uiFontSize - 1, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.status.blocked))
            } else {
                ProgressView().controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(words.title)
                    .font(.system(size: theme.metrics.uiFontSize - 2, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                Text(words.detail)
                    .font(.system(size: theme.metrics.uiFontSize - 4))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 3)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// What the card says, or nil when there is nothing wrong to show.
    private var words: Words? {
        if model.offline {
            return Words(offline: true, title: "No internet connection", detail: "Shellac reconnects when it is back.")
        }
        let names = model.machines
            .filter { model.reconnecting.contains($0.id) && (machineID == nil || $0.id == machineID) }
            .map(\.name)
        guard !names.isEmpty else { return nil }
        let who: String
        switch names.count {
        case 1: who = names[0]
        case 2: who = "\(names[0]) and \(names[1])"
        default: who = "\(names.count) machines"
        }
        return Words(offline: false, title: "Reconnecting to \(who)…", detail: "The connection dropped. Nothing can be sent until it is back.")
    }

    /// The text of the card.
    private struct Words: Equatable {
        var offline: Bool
        var title: String
        var detail: String
    }
}

extension View {
    /// Floats the connection card at the top of this view, over its content. It takes no
    /// room, so a terminal under it keeps its size and is not redrawn.
    func connectionBanner(machineID: String? = nil) -> some View {
        overlay(alignment: .top) { ConnectionBanner(machineID: machineID) }
    }

    /// Puts the connection card under the screen's bar and moves the content down to make
    /// room, so it covers no row and no button. For screens with no terminal in them.
    func connectionBar(machineID: String? = nil, enabled: Bool = true) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if enabled { ConnectionBanner(machineID: machineID) }
        }
    }
}
