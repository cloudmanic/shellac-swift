//
// RootView.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The app's main screen. On an iPad the spaces list stays at the side and the chosen space
/// fills the rest. On an iPhone the same two parts are a list and the screen it opens.
struct RootView: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columns) {
            SpacesList()
        } detail: {
            if let ref = model.selection, model.space(ref) != nil {
                SpaceScreen(ref: ref).id(ref)
            } else {
                NoSpaceChosen()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear { model.systemAppearance(isDark: scheme == .dark) }
        .onChange(of: scheme) { _, new in model.systemAppearance(isDark: new == .dark) }
        .onChange(of: typeSize) { _, _ in model.applyTheme() }
        .onChange(of: phase) { _, new in
            if new == .active { model.becameActive() }
            if new == .background { model.wentToBackground() }
        }
        .sheet(item: $model.sheet) { sheet in
            Group {
                switch sheet {
                case .settings: SettingsScreen()
                case .agents: AgentsScreen()
                case .newSpace(let project): NewSpaceSheet(project: project)
                case .addMachine: NavigationStack { AddMachineScreen(standsAlone: true) }
                case .machine(let id): NavigationStack { MachineScreen(machineID: id, fresh: true) }
                }
            }
            .environmentObject(model)
            .environment(\.theme, theme)
            .tint(SwiftUI.Color(theme.interface.accent))
        }
        .alert(model.confirm?.title ?? "", isPresented: Binding(get: { model.confirm != nil }, set: { if !$0 { model.confirm = nil } }), presenting: model.confirm) { ask in
            Button(ask.confirm, role: .destructive) { ask.action() }
            Button("Cancel", role: .cancel) {}
        } message: { ask in
            Text(ask.message)
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .background(PromptAlert(prompt: $model.prompt))
    }
}

/// Shows a one-field question as an alert. It has its own text state, so typing does not
/// redraw the screens behind it.
private struct PromptAlert: View {
    @Binding var prompt: MobilePrompt?
    @State private var text = ""

    var body: some View {
        SwiftUI.Color.clear
            .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }), presenting: prompt) { ask in
                TextField("Name", text: $text)
                Button("Save") {
                    let name = text.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { ask.action(name) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: prompt?.id) { _, _ in text = prompt?.value ?? "" }
    }
}

/// What the wide side of an iPad shows before a space is chosen.
private struct NoSpaceChosen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            Text(model.machines.isEmpty ? "Add a machine to start" : "Choose a space")
                .font(.system(size: theme.metrics.uiFontSize + 1, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SwiftUI.Color(theme.interface.content))
    }
}
