//
// ShellacMobileApp.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The iPhone and iPad app: one window on the same projects, spaces and agents as the Mac app.
@main
struct ShellacMobileApp: App {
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
