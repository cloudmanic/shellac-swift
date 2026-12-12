//
// HerdrPlusMobileApp.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import HerdrKit
import SwiftUI

/// The iPhone and iPad app: one window on the same projects, spaces and agents as the Mac app.
@main
struct HerdrPlusMobileApp: App {
    @StateObject private var model = MobileModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environment(\.theme, model.theme)
                .preferredColorScheme(model.forcedScheme)
                .tint(SwiftUI.Color(model.theme.interface.accent))
                .task {
                    model.start()
                    #if DEBUG
                    DebugBridge.shared.start(model: model)
                    #endif
                }
        }
    }
}
