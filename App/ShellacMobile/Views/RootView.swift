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
    @Environment(\.horizontalSizeClass) private var width
    @State private var shape = ScreenShape()

    /// True on an iPhone that is wide enough for the spaces list beside a space, and is held
    /// upright. Its status items take a whole band at the top there, which the panes need more.
    private var hidesStatusBar: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && width == .regular && shape.upright
    }

    /// The width of the spaces list on an upright iPhone: half of the screen, because the
    /// list covers the space there and its rows need the room. Other screens keep the
    /// system's width.
    private var listWidth: CGFloat? {
        hidesStatusBar ? min(shape.size.width * 0.5, 400) : nil
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columns) {
            SpacesList().modifier(ListWidth(width: listWidth))
        } detail: {
            if let ref = model.selection, model.space(ref) != nil {
                SpaceScreen(ref: ref).id(ref)
            } else {
                NoSpaceChosen()
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: ScreenShape.self) { ScreenShape($0) } action: { shape = $0 }
        .environment(\.spaceChrome, shape.chrome(width: width))
        .environment(\.listBesideSpace, width == .regular)
        .statusBarHidden(hidesStatusBar)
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
                case .usage: AgentUsageScreen(usage: model.usage)
                case .newSpace(let project): NewSpaceSheet(project: project)
                case .addMachine: NavigationStack { AddMachineScreen(standsAlone: true) }
                case .machine(let id): NavigationStack { MachineScreen(machineID: id, fresh: true) }
                case .git(let ref): GitScreen(git: model.gitPanel, ref: ref)
                case .files(let ref): FilesScreen(panel: model.files, ref: ref)
                }
            }
            .environmentObject(model)
            .environment(\.theme, theme)
            .tint(SwiftUI.Color(theme.interface.accent))
        }
        .fullScreenCover(item: $model.picture) { PictureViewer(image: $0.image) }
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
        .modifier(SkillQuestion(skills: model.skills, name: { model.machine($0)?.name }, free: model.sheet == nil && model.picture == nil))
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
                    .textInputAutocapitalization(.never)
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
    @Environment(\.spaceChrome) private var chrome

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
        .connectionBanner()
        .background(SwiftUI.Color(theme.interface.content))
        .toolbar {
            // The side strip has no system button for the list, so this one brings it back.
            if chrome == .strip, !model.sidebarShown {
                ToolbarItem(placement: .topBarTrailing) { SidebarSwitch() }
            }
        }
    }
}

/// Gives the spaces list a set width, or leaves the width to the system.
private struct ListWidth: ViewModifier {
    let width: CGFloat?

    /// The system has no value that means "your own width", so the width is set only when
    /// there is one.
    func body(content: Content) -> some View {
        if let width {
            content.navigationSplitViewColumnWidth(width)
        } else {
            content
        }
    }
}

/// A button that shows and hides the spaces list on a wide screen.
struct SidebarSwitch: View {
    @EnvironmentObject private var model: MobileModel

    var body: some View {
        Button { withAnimation { model.toggleSidebar() } } label: { Image(systemName: "sidebar.left") }
            .accessibilityLabel(model.sidebarShown ? "Hide Spaces" : "Show Spaces")
    }
}
