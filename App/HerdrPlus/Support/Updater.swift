//
// Updater.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import SwiftUI
import Sparkle

/// Owns the Sparkle updater, which checks the feed named in Info.plist and installs new
/// versions that carry the right signature.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    @Published var canCheck = true

    /// Mirrors Sparkle's own "can check" flag so the menu item can gray out during a check.
    private init() {
        controller.updater.publisher(for: \.canCheckForUpdates).receive(on: DispatchQueue.main).assign(to: &$canCheck)
    }

    /// Checks now and shows the result, because the person asked.
    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}

/// The "Check for Updates…" item of the app menu.
struct CheckForUpdatesButton: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }.disabled(!updater.canCheck)
    }
}
