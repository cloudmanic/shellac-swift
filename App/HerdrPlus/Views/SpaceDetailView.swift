//
// SpaceDetailView.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import HerdrKit
import SwiftUI

/// Hosts a pane's terminal view inside SwiftUI. The terminal view itself lives in its
/// controller and is only moved into this container, so SwiftUI rebuilding the tree never
/// destroys a terminal or its scrollback.
struct TerminalHost: NSViewRepresentable {
    let controller: TerminalController

    /// Creates the empty container.
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        return container
    }

    /// Moves the controller's terminal view into the container if it is not there already.
    func updateNSView(_ container: NSView, context: Context) {
        let terminal = controller.view
        guard terminal.superview !== container else { return }
        terminal.removeFromSuperview()
        terminal.frame = container.bounds
        terminal.autoresizingMask = [.width, .height]
        container.addSubview(terminal)
    }
}

/// One pane: its terminal, or a message when it has none.
struct PaneView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let tab: LayoutTab
    let paneID: String

    var body: some View {
        let terminal = model.terminal(machineID: ref.machineID, paneID: paneID)
        let focused = model.focusedPane(in: tab) == paneID
        let multiple = tab.root.paneIDs.count > 1
        let chat = terminal != nil && model.isChat(machineID: ref.machineID, paneID: paneID)
        ZStack {
            SwiftUI.Color(theme.terminal.background)
            if chat, let terminal, let feed = model.chatFeed(machineID: ref.machineID, paneID: paneID) {
                // The terminal view is taken out of the window while the chat shows, because it
                // would still catch the mouse from under the chat.
                ChatPaneView(ref: ref, paneID: paneID, terminal: terminal, feed: feed, input: model.chatComposer(machineID: ref.machineID, paneID: paneID))
            } else {
                TerminalHost(controller: model.controller(machineID: ref.machineID, paneID: paneID))
                    .padding(theme.metrics.panePadding)
                    .opacity(terminal == nil ? 0 : 1)
            }
            if terminal == nil { emptyState }
        }
        // With several panes, a thin accent line shows which one the keyboard goes to.
        .overlay(alignment: .top) {
            Rectangle()
                .fill(SwiftUI.Color(theme.interface.accent))
                .frame(height: 2)
                .opacity(multiple && focused ? 1 : 0)
        }
        .opacity(multiple && !focused ? 0.82 : 1)
        .animation(.easeOut(duration: 0.12), value: focused)
    }

    /// What a pane shows when no terminal is in it.
    @ViewBuilder private var emptyState: some View {
        let connected = model.session(ref.machineID)?.phase == .connected
        VStack(spacing: 10) {
            if connected {
                Image(systemName: "terminal")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                Text("No terminal here")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                Button("Start Terminal") { model.startTerminal(machineID: ref.machineID, paneID: paneID) }
                    .controlSize(.regular)
            } else {
                ProgressView().controlSize(.small)
                Text("Waiting for the machine…")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
        }
        .font(.system(size: theme.metrics.uiFontSize))
    }
}

/// Draws a tab's tree of panes with draggable dividers.
struct PaneTreeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let tab: LayoutTab
    let node: PaneNode

    var body: some View {
        switch node {
        case .pane(let pane):
            PaneView(ref: ref, tab: tab, paneID: pane.id).id(pane.id)
        case .split(let split):
            SplitView(ref: ref, tab: tab, split: split)
        }
    }
}

/// One split: its children laid out by share, with a divider between each pair.
struct SplitView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let tab: LayoutTab
    let split: Split
    /// Shares while a divider is being dragged; saved to Core only when the drag ends.
    @State private var liveFractions: [Double]?

    private let handle: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            let horizontal = split.axis == .horizontal
            let fractions = liveFractions ?? split.fractions
            let total = (horizontal ? geo.size.width : geo.size.height) - handle * CGFloat(split.children.count - 1)
            let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                ForEach(Array(split.children.enumerated()), id: \.offset) { index, child in
                    PaneTreeView(ref: ref, tab: tab, node: child)
                        .frame(
                            width: horizontal ? max(total * fractions[index], 40) : nil,
                            height: horizontal ? nil : max(total * fractions[index], 30)
                        )
                    if index < split.children.count - 1 {
                        divider(index: index, total: total, horizontal: horizontal)
                    }
                }
            }
        }
    }

    /// The line between two children. The strip takes real room in the layout, because a
    /// terminal is an AppKit view and would take the mouse from anything drawn over it.
    private func divider(index: Int, total: CGFloat, horizontal: Bool) -> some View {
        Rectangle()
            .fill(SwiftUI.Color(theme.terminal.background))
            .frame(width: horizontal ? handle : nil, height: horizontal ? nil : handle)
            .overlay {
                Rectangle()
                    .fill(SwiftUI.Color(theme.interface.divider))
                    .frame(width: horizontal ? theme.metrics.paneGap : nil, height: horizontal ? nil : theme.metrics.paneGap)
            }
            .overlay {
                Rectangle()
                    .fill(SwiftUI.Color.clear)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { (horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = split.fractions
                                let delta = Double((horizontal ? value.translation.width : value.translation.height) / max(total, 1))
                                let pair = start[index] + start[index + 1]
                                // Neither neighbor may shrink below a sliver, or it could not be grabbed again.
                                let first = min(max(start[index] + delta, 0.08), pair - 0.08)
                                var next = start
                                next[index] = first
                                next[index + 1] = pair - first
                                liveFractions = next
                            }
                            .onEnded { _ in
                                if let final = liveFractions {
                                    model.setFractions(final, split: split.id, tabID: tab.id, in: ref)
                                }
                                liveFractions = nil
                            }
                    )
            }
            .zIndex(1)
    }
}

/// One tab in the tab bar.
struct TabItemView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let tab: LayoutTab
    let selected: Bool
    let index: Int
    @State private var hovering = false

    var body: some View {
        let state = model.aggregateState(machineID: ref.machineID, paneIDs: tab.root.paneIDs)
        HStack(spacing: 6) {
            if state != nil { StatusDot(state: state, size: 7) }
            Text(tab.name)
                .lineLimit(1)
                .font(.system(size: theme.metrics.uiFontSize - 1, weight: selected ? .medium : .regular))
                .foregroundStyle(SwiftUI.Color(selected ? theme.interface.textPrimary : theme.interface.textSecondary))
            Button {
                model.closeTab(tab.id, in: ref)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovering || selected ? 1 : 0)
            .help("Close Tab")
            .accessibilityLabel("Close tab \(tab.name)")
        }
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .frame(height: theme.metrics.tabBarHeight - 12)
        .background(
            RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 1)
                .fill(SwiftUI.Color(selected ? theme.interface.elevated : theme.interface.hover).opacity(selected || hovering ? 1 : 0))
                .shadow(color: .black.opacity(selected ? (theme.isDark ? 0.3 : 0.08) : 0), radius: 1.5, y: 0.5)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.selectTab(tab.id, in: ref) }
        .draggable(tab.id)
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first else { return false }
            model.moveTab(dragged, before: tab.id, in: ref)
            return true
        }
        .contextMenu {
            Button("Rename Tab…") {
                model.sheet = .textPrompt(TextPrompt(title: "Rename Tab", placeholder: "Tab name", initial: tab.name) { name in
                    model.renameTab(tab.id, in: ref, to: name)
                })
            }
            Button("Close Tab") { model.closeTab(tab.id, in: ref) }
        }
        .help(index < 9 ? "\(tab.name)  ⌘\(index + 1)" : tab.name)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// The strip of tabs above the panes.
struct TabBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let space: Space
    let selectedTabID: String?

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(Array(space.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabItemView(ref: ref, tab: tab, selected: tab.id == selectedTabID, index: index)
                    }
                }
                .padding(.horizontal, 8)
            }
            IconButton(symbol: "plus", help: "New Tab  ⌘T") { model.addTab(to: ref) }
            IconButton(symbol: "rectangle.split.2x1", help: "Split Right  ⌘D") { model.splitFocusedPane(axis: .horizontal) }
            IconButton(symbol: "rectangle.split.1x2", help: "Split Down  ⇧⌘D") { model.splitFocusedPane(axis: .vertical) }
                .padding(.trailing, 8)
        }
        .frame(height: theme.metrics.tabBarHeight)
        .background(SwiftUI.Color(theme.interface.window))
        .overlay(alignment: .bottom) {
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
        }
    }
}

/// A banner over the panes while a machine is not connected. The terminals stay visible
/// underneath, because they are still running on the machine.
struct ConnectionBanner: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let machineID: String

    var body: some View {
        if let session = model.session(machineID), session.phase != .connected {
            let info = ConnectionText(phase: session.phase, machine: model.machine(machineID))
            HStack(spacing: 10) {
                if info.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: info.symbol).foregroundStyle(SwiftUI.Color(theme.status.blocked))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title).font(.system(size: theme.metrics.uiFontSize, weight: .medium))
                    if let detail = info.detail {
                        Text(detail)
                            .font(.system(size: theme.metrics.uiFontSize - 1))
                            .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                if let working = model.cores.working[machineID] {
                    ProgressView().controlSize(.small)
                    Text(working).font(.system(size: theme.metrics.uiFontSize - 1))
                } else if case .waiting(.coreMissing, _) = session.phase, let machine = model.machine(machineID) {
                    Button("Install Herdr Core") { Task { await model.cores.install(machine, session: session, updating: false) } }
                } else if !info.busy {
                    Button("Try Now") { session.reconnectNow() }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: theme.metrics.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.cornerRadius).stroke(SwiftUI.Color(theme.interface.border), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
            .padding(.top, 14)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// The words for a connection state, shared by the banner and the machine list.
struct ConnectionText {
    var title: String
    var detail: String?
    var symbol: String
    var busy: Bool

    /// Describes a phase in plain words, with what to do about it when there is something to do.
    init(phase: ConnectionPhase, machine: MachineConfig?) {
        let name = machine?.name ?? "the machine"
        let host = machine?.sshHost ?? ""
        switch phase {
        case .idle:
            (title, detail, symbol, busy) = ("Not connected", nil, "bolt.slash", false)
        case .connecting:
            (title, detail, symbol, busy) = ("Connecting to \(name)…", nil, "bolt", true)
        case .connected:
            (title, detail, symbol, busy) = ("Connected", nil, "bolt.fill", false)
        case .waiting(let failure, _):
            switch failure {
            case .needsLogin(let text):
                title = "\(name) needs a login"
                detail = "SSH could not log in by itself (\(text)). Run “ssh \(host)” in a terminal once, or add your key to your SSH agent. Herdr Plus never asks for passwords."
                symbol = "key"
            case .coreMissing:
                title = "Herdr Core is not installed on \(name)"
                detail = "Herdr Plus installs it there by itself. If that did not work, you can run Herdr's installer on the machine:  \(CoreInstaller.installLine)"
                symbol = "shippingbox"
            case .unreachable(let text):
                title = "Reconnecting to \(name)…"
                detail = text
                symbol = "wifi.exclamationmark"
            case .other(let text):
                title = "Reconnecting to \(name)…"
                detail = text
                symbol = "exclamationmark.triangle"
            }
            // A dropped line is retried within seconds, so it reads as "busy", not as an error.
            if case .unreachable = failure { busy = true } else if case .other = failure { busy = true } else { busy = false }
        }
    }
}

/// The right side of the window: a space's tabs and panes.
struct SpaceDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    @ObservedObject var files: FilePanel
    @State private var liveWidth: Double?

    var body: some View {
        if let space = model.space(ref), let tab = model.selectedTab(in: ref) {
            let showFiles = model.state.filePanelVisible
            Group {
                if showFiles, files.fullScreen, files.open != nil {
                    // The panes are taken out while a file is large, because a terminal is an
                    // AppKit view and would take the mouse from a file drawn over it.
                    FileViewer(panel: files)
                } else {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            TabBarView(ref: ref, space: space, selectedTabID: tab.id)
                            PaneTreeView(ref: ref, tab: tab, node: tab.root)
                                .id(tab.id)
                                .overlay(alignment: .top) { ConnectionBanner(machineID: ref.machineID) }
                                .animation(.easeOut(duration: 0.2), value: model.session(ref.machineID)?.phase)
                        }
                        .frame(minWidth: 260)
                        .layoutPriority(1)
                        if showFiles {
                            FilePanelDivider(liveWidth: $liveWidth)
                            FilePanelView(panel: files)
                                .frame(width: FilePanelDivider.clamp(liveWidth ?? model.state.filePanelWidth))
                        }
                    }
                }
            }
            .background(SwiftUI.Color(theme.terminal.background))
            .onChange(of: model.settings.terminalFontSize, initial: true) { _, _ in model.styleFiles() }
            .onChange(of: model.settings.terminalFontName) { _, _ in model.styleFiles() }
            .onChange(of: theme.id) { _, _ in model.styleFiles() }
        }
    }
}
