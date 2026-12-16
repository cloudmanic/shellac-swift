//
// SpaceScreen.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// One space: its tabs in a strip, and the panes of the front tab. A wide screen shows all
/// the panes of a tab in their splits. A narrow screen shows one pane at a time.
struct SpaceScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.spaceChrome) private var chrome
    let ref: SpaceRef

    var body: some View {
        let space = model.space(ref)
        let tab = model.selectedTab(in: ref)
        VStack(spacing: 0) {
            if let space, let tab {
                HStack(spacing: 0) {
                    if chrome != .bar {
                        // The list's own button goes away with the list, so the row gives
                        // one in the same corner to bring the list back.
                        if chrome == .row, !model.sidebarShown { sidebarSwitch.padding(.leading, 10) }
                        title(space)
                    }
                    TabStrip(ref: ref, space: space, selected: tab.id)
                    if chrome == .row { controls(tab: tab) }
                    if narrowBar { fileButtons }
                }
                .background(SwiftUI.Color(theme.interface.window))
                Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                VStack(spacing: 0) { panes(of: tab) }
                    .connectionBanner(machineID: ref.machineID)
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if chrome == .bar { ToolbarItem(placement: .principal) { barTitle(space) } }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if width != .compact {
                    SidebarSwitch()
                } else if model.settings.showAgentsInbox {
                    AgentsButton()
                }
                if !narrowBar {
                    FilesButton(ref: ref)
                    if model.gitStatus(ref) != nil { GitButton(ref: ref) }
                }
                if let tab, let pane = model.focusedPane(in: tab) {
                    if canZoom(tab) { zoomSwitch(tab: tab, pane: pane) }
                    if !isBrowser(pane) { chatSwitch(pane) }
                    actions(tab: tab, pane: pane)
                }
            }
        }
        .toolbarBackground(SwiftUI.Color(theme.interface.window), for: .navigationBar)
        .toolbarBackground(chrome == .bar ? .visible : .hidden, for: .navigationBar)
        // In a row, the name and the buttons are in the tab row, so a bar would only take
        // height from the panes.
        .toolbar(chrome == .row ? .hidden : .visible, for: .navigationBar)
        // With a side strip the bar holds only the buttons the system moves into the strip.
        // What is left of it at the top is empty, so the tab row takes that place.
        .ignoresSafeArea(.container, edges: chrome == .strip ? .top : [])
    }

    /// True on an upright narrow phone, where the bar has the space's name in its middle and
    /// two more buttons would leave no room for it.
    private var narrowBar: Bool { chrome == .bar && width == .compact }

    /// The files and git buttons at the end of the tab row of a narrow phone.
    private var fileButtons: some View {
        HStack(spacing: 0) {
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(width: 1, height: theme.metrics.tabBarHeight - 18)
            FilesButton(ref: ref)
            if model.gitStatus(ref) != nil { GitButton(ref: ref) }
        }
        .font(.system(size: 17))
        .buttonStyle(RowButton(height: theme.metrics.tabBarHeight))
        .foregroundStyle(SwiftUI.Color(theme.interface.accent))
        .padding(.trailing, 4)
    }

    /// The bar title on a narrow screen: the space's name, with its machine under it.
    private func barTitle(_ space: Space?) -> some View {
        VStack(spacing: 1) {
            Text(space?.name ?? "")
                .font(.system(size: theme.metrics.uiFontSize, weight: .semibold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            Text(model.machine(ref.machineID)?.name ?? "")
                .font(.system(size: theme.metrics.uiFontSize - 5))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// Where there is no bar title, the space's name and its machine in small type at the start
    /// of the tab row. It is the only place that names the space while the spaces list is hidden.
    private func title(_ space: Space) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(space.name)
                .font(.system(size: theme.metrics.uiFontSize - 3, weight: .semibold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
            Text(model.machine(ref.machineID)?.name ?? "")
                .font(.system(size: theme.metrics.uiFontSize - 6))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
        }
        .lineLimit(1)
        .padding(.leading, chrome == .row && !model.sidebarShown ? 4 : 14)
        .padding(.trailing, 4)
        .frame(maxWidth: 170, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }

    /// On a wide screen, the buttons at the end of the tab row: the spaces list, the zoom,
    /// the chat and what can be done to the tab.
    @ViewBuilder private func controls(tab: LayoutTab) -> some View {
        HStack(spacing: 0) {
            sidebarSwitch
            FilesButton(ref: ref)
            if model.gitStatus(ref) != nil { GitButton(ref: ref) }
            if let pane = model.focusedPane(in: tab) {
                if canZoom(tab) { zoomSwitch(tab: tab, pane: pane) }
                if !isBrowser(pane) { chatSwitch(pane) }
                actions(tab: tab, pane: pane, inRow: true)
            }
        }
        .font(.system(size: 17))
        .buttonStyle(RowButton(height: theme.metrics.tabBarHeight))
        .foregroundStyle(SwiftUI.Color(theme.interface.accent))
        .padding(.trailing, 4)
    }

    /// The tab row's button that shows and hides the spaces list on a wide screen.
    private var sidebarSwitch: some View {
        SidebarSwitch()
            .font(.system(size: 17))
            .buttonStyle(RowButton(height: theme.metrics.tabBarHeight))
            .foregroundStyle(SwiftUI.Color(theme.interface.accent))
    }

    /// The panes of a tab. On a narrow screen only the pane the person works in shows, with a
    /// row to choose another one when the tab has several.
    @ViewBuilder private func panes(of tab: LayoutTab) -> some View {
        let ids = tab.root.paneIDs
        let focused = model.focusedPane(in: tab) ?? ids.first ?? ""
        if width == .compact {
            if ids.count > 1 { PanePicker(ref: ref, tab: tab, focused: focused) }
            PaneView(machineID: ref.machineID, paneID: focused, marked: false).id(focused)
        } else if let zoomed = model.zoomedPane(in: tab) {
            PaneView(machineID: ref.machineID, paneID: zoomed, marked: false).id(zoomed)
        } else {
            PaneTree(node: tab.root, machineID: ref.machineID, focused: focused, several: ids.count > 1)
        }
    }

    /// True when a zoom has something to do: the screen shows the tab's splits, and the tab
    /// has more than one pane. A narrow screen shows one pane at a time already.
    private func canZoom(_ tab: LayoutTab) -> Bool {
        width != .compact && tab.root.paneIDs.count > 1
    }

    /// The button that makes the pane the person works in fill the tab, and puts the other
    /// panes back.
    private func zoomSwitch(tab: LayoutTab, pane: String) -> some View {
        let zoomed = model.zoomedPane(in: tab) != nil
        return Button { model.toggleZoom(pane, in: tab) } label: {
            Image(systemName: zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        }
        .accessibilityLabel(zoomed ? "Show All Panes" : "Zoom Pane")
    }

    /// True when a pane shows a web page. A browser has no agent, so it has no chat to show.
    private func isBrowser(_ pane: String) -> Bool {
        model.web(machineID: ref.machineID, paneID: pane) != nil
    }

    /// The button that shows the pane the person works in the next way: the terminal, the
    /// terminal with the message box under it, or the chat. Its symbol is the next way. A long
    /// press lists all three, to go straight to one.
    private func chatSwitch(_ pane: String) -> some View {
        let now = model.paneMode(machineID: ref.machineID, paneID: pane)
        let all = MobileModel.PaneMode.allCases
        let next = all[((all.firstIndex(of: now) ?? 0) + 1) % all.count]
        return Button { model.nextPaneMode(machineID: ref.machineID, paneID: pane) } label: {
            Image(systemName: Self.symbol(of: next))
        }
        .contextMenu {
            ForEach(all, id: \.self) { mode in
                Button { model.setPaneMode(mode, machineID: ref.machineID, paneID: pane) } label: {
                    Label(Self.title(of: mode), systemImage: mode == now ? "checkmark" : Self.symbol(of: mode))
                }
            }
        }
        .accessibilityLabel("Show \(Self.title(of: next))")
    }

    /// The symbol of a way to show a pane.
    private static func symbol(of mode: MobileModel.PaneMode) -> String {
        switch mode {
        case .terminal: "terminal"
        case .messageBox: "keyboard"
        case .chat: "bubble.left.and.bubble.right"
        }
    }

    /// The name of a way to show a pane.
    private static func title(of mode: MobileModel.PaneMode) -> String {
        switch mode {
        case .terminal: "Terminal"
        case .messageBox: "Terminal with Message Box"
        case .chat: "Chat"
        }
    }

    /// What can be done to the front tab and its pane. In the tab row the menu takes the same
    /// touch area as the buttons beside it, which a button style cannot give to a menu.
    private func actions(tab: LayoutTab, pane: String, inRow: Bool = false) -> some View {
        Menu {
            if let page = model.web(machineID: ref.machineID, paneID: pane) {
                Section {
                    Button("Reload Page", systemImage: "arrow.clockwise") { model.reloadPage(machineID: ref.machineID, paneID: pane) }
                    Button(page.isChromeless ? "Show Toolbar" : "Hide Toolbar", systemImage: page.isChromeless ? "eye" : "eye.slash") {
                        model.setChromeless(!page.isChromeless, machineID: ref.machineID, paneID: pane)
                    }
                    if WebAddress.isShareable(page.url), let url = URL(string: page.url) {
                        Button("Open in Safari", systemImage: "safari") { UIApplication.shared.open(url) }
                    }
                }
            }
            Section {
                Button("New Terminal Tab", systemImage: "terminal") { model.addTab(to: ref) }
                Button("New Browser Tab", systemImage: "globe") { model.addBrowserTab(to: ref) }
            }
            Section {
                Button("Split Right", systemImage: "rectangle.split.2x1") { model.splitPane(machineID: ref.machineID, paneID: pane, axis: .horizontal) }
                Button("Split Down", systemImage: "rectangle.split.1x2") { model.splitPane(machineID: ref.machineID, paneID: pane, axis: .vertical) }
                if canZoom(tab) {
                    let zoomed = model.zoomedPane(in: tab) != nil
                    Button(zoomed ? "Show All Panes" : "Zoom Pane", systemImage: zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                        model.toggleZoom(pane, in: tab)
                    }
                }
            }
            Section {
                Button("Rename Tab", systemImage: "pencil") {
                    model.prompt = MobilePrompt(title: "Rename Tab", value: tab.name) { model.renameTab(tab.id, in: ref, to: $0) }
                }
                if tab.root.paneIDs.count > 1 {
                    Button("Close Pane", systemImage: "xmark.rectangle", role: .destructive) { model.confirmClosePane(machineID: ref.machineID, paneID: pane) }
                }
                Button("Close Tab", systemImage: "xmark", role: .destructive) { model.confirmCloseTab(tab.id, in: ref) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: inRow ? 40 : nil, height: inRow ? theme.metrics.tabBarHeight : nil)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Tab Actions")
    }
}

/// Gives each button of the tab row a touch area as tall as the row.
private struct RowButton: ButtonStyle {
    let height: Double

    /// Draws the button's symbol in the middle of its area, and dims it while it is pressed.
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 40, height: height)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// The tabs of a space, side by side. The strip scrolls when the tabs do not fit.
private struct TabStrip: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let space: Space
    let selected: String

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(space.tabs) { tab in chip(tab).id(tab.id) }
                    }
                    .padding(.horizontal, 10)
                }
                .onChange(of: selected) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
            Menu {
                Button("Open Terminal", systemImage: "terminal") { model.addTab(to: ref) }
                Button("Open Browser", systemImage: "globe") { model.addBrowserTab(to: ref) }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 44, height: theme.metrics.tabBarHeight)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            .accessibilityLabel("New Tab")
        }
        .frame(height: theme.metrics.tabBarHeight)
        .background(SwiftUI.Color(theme.interface.window))
    }

    /// One tab: the state of its agents and its name. A long press opens what can be done to it.
    private func chip(_ tab: LayoutTab) -> some View {
        let on = tab.id == selected
        return Button { model.selectTab(tab.id, in: ref) } label: {
            HStack(spacing: 7) {
                StatusDot(state: model.aggregateState(machineID: ref.machineID, paneIDs: tab.root.paneIDs), size: 7)
                Text(tab.name)
                    .font(.system(size: theme.metrics.uiFontSize - 2, weight: on ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: theme.metrics.tabBarHeight - 12)
            .foregroundStyle(SwiftUI.Color(on ? theme.interface.textPrimary : theme.interface.textSecondary))
            .background(SwiftUI.Color(on ? theme.interface.selection : theme.interface.hover), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            Button("Rename", systemImage: "pencil") {
                model.prompt = MobilePrompt(title: "Rename Tab", value: tab.name) { model.renameTab(tab.id, in: ref, to: $0) }
            }
            Button("Close Tab", systemImage: "xmark", role: .destructive) { model.confirmCloseTab(tab.id, in: ref) }
        }
    }
}

/// On a narrow screen, the row that chooses which pane of the tab shows.
private struct PanePicker: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let tab: LayoutTab
    let focused: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(tab.root.paneIDs.enumerated()), id: \.element) { index, pane in
                    let terminal = model.terminal(machineID: ref.machineID, paneID: pane)
                    let page = model.web(machineID: ref.machineID, paneID: pane)
                    let on = pane == focused
                    Button { model.paneFocused(machineID: ref.machineID, paneID: pane) } label: {
                        HStack(spacing: 6) {
                            StatusDot(state: terminal?.agentState, size: 6)
                            Text(page.map { WebAddress.host(of: $0.url) ?? "Browser" } ?? terminal?.displayName ?? "Pane \(index + 1)").lineLimit(1)
                        }
                        .font(.system(size: theme.metrics.uiFontSize - 4, weight: on ? .semibold : .regular))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .foregroundStyle(SwiftUI.Color(on ? theme.interface.textPrimary : theme.interface.textSecondary))
                        .overlay(Capsule().stroke(SwiftUI.Color(on ? theme.interface.accent : theme.interface.border)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(SwiftUI.Color(theme.interface.content))
    }
}

/// Draws a tab's panes in their splits, each with the share of the room that was saved for it.
private struct PaneTree: View {
    @Environment(\.theme) private var theme
    let node: PaneNode
    let machineID: String
    let focused: String
    let several: Bool

    var body: some View {
        switch node {
        case .pane(let pane):
            PaneView(machineID: machineID, paneID: pane.id, marked: several && pane.id == focused).id(pane.id)
        case .split(let split):
            GeometryReader { area in
                let gap = CGFloat(theme.metrics.paneGap)
                let horizontal = split.axis == .horizontal
                let room = (horizontal ? area.size.width : area.size.height) - gap * CGFloat(max(split.children.count - 1, 0))
                let layout = horizontal ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))
                layout {
                    ForEach(Array(split.children.enumerated()), id: \.offset) { index, child in
                        let share = index < split.fractions.count ? split.fractions[index] : 1 / Double(split.children.count)
                        PaneTree(node: child, machineID: machineID, focused: focused, several: several)
                            .frame(width: horizontal ? max(room * share, 0) : nil, height: horizontal ? nil : max(room * share, 0))
                    }
                }
            }
            .background(SwiftUI.Color(theme.interface.divider))
        }
    }
}

/// One pane: its terminal, with or without the message box, or its chat, or a note on why
/// there is nothing to show.
struct PaneView: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let machineID: String
    let paneID: String
    /// True to mark this pane as the one the person works in, among several.
    let marked: Bool

    var body: some View {
        Group {
            if let page = model.web(machineID: machineID, paneID: paneID) {
                WebPaneScreen(browser: model.webController(machineID: machineID, paneID: paneID), page: page, machineID: machineID, paneID: paneID)
            } else if let terminal = model.terminal(machineID: machineID, paneID: paneID) {
                let mode = model.paneMode(machineID: machineID, paneID: paneID)
                if mode == .chat, let feed = model.chatFeed(machineID: machineID, paneID: paneID) {
                    ChatScreen(
                        machineID: machineID, paneID: paneID, terminal: terminal, feed: feed,
                        input: model.chatComposer(machineID: machineID, paneID: paneID)
                    )
                } else if mode == .messageBox {
                    TerminalBoxScreen(
                        machineID: machineID, paneID: paneID, terminal: terminal,
                        input: model.chatComposer(machineID: machineID, paneID: paneID)
                    )
                } else {
                    TerminalSurface(controller: model.paneTerminal(machineID: machineID, paneID: paneID))
                        .padding(.horizontal, theme.metrics.panePadding)
                        .background(SwiftUI.Color(theme.terminal.background))
                }
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            if marked { Rectangle().fill(SwiftUI.Color(theme.interface.accent)).frame(height: 2) }
        }
        .simultaneousGesture(TapGesture().onEnded { model.paneFocused(machineID: machineID, paneID: paneID) })
        .onAppear { model.markSeen(machineID: machineID, paneID: paneID) }
        .onChange(of: model.terminal(machineID: machineID, paneID: paneID)?.turn) { _, _ in
            // An agent that finishes while its pane is on screen has been seen.
            model.markSeen(machineID: machineID, paneID: paneID)
        }
    }

    /// Shown when the pane has no terminal: the machine is away, or the shell has ended.
    private var empty: some View {
        let connected = model.session(machineID)?.phase == .connected
        return VStack(spacing: 12) {
            if connected {
                Image(systemName: "terminal")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                Text("No terminal in this pane")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                Button("Start a Terminal") { model.startTerminal(machineID: machineID, paneID: paneID) }
                    .buttonStyle(.bordered)
            } else {
                ProgressView()
                Text(model.machine(machineID).map { model.statusText($0) } ?? "Not connected")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .multilineTextAlignment(.center)
            }
        }
        .font(.system(size: theme.metrics.uiFontSize))
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SwiftUI.Color(theme.interface.content))
    }
}
