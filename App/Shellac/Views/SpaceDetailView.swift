//
// SpaceDetailView.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import ShellacKit
import SwiftUI

/// Hosts a pane's terminal view inside SwiftUI. The terminal view itself lives in its
/// controller and is only moved into this container, so SwiftUI rebuilding the tree never
/// destroys a terminal or its scrollback.
struct TerminalHost: NSViewRepresentable {
    let controller: TerminalController

    /// Creates the empty container and makes it the terminal's home.
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        controller.host = container
        return container
    }

    /// Moves the controller's terminal view into the container if it is not there already.
    /// Only the newest container takes it: when a pane moves to another place in the
    /// window, the old container is still updated for a moment and must not take it back.
    func updateNSView(_ container: NSView, context: Context) {
        let terminal = controller.view
        guard controller.host === container, terminal.superview !== container else { return }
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
        // A zoomed pane is alone on screen, so it needs no mark to tell it from the others.
        let multiple = tab.root.paneIDs.count > 1 && model.zoomedPane(in: tab) == nil
        let chat = terminal != nil && model.isChat(machineID: ref.machineID, paneID: paneID)
        let page = model.web(machineID: ref.machineID, paneID: paneID)
        ZStack {
            SwiftUI.Color(theme.terminal.background)
            if let page {
                WebPaneView(browser: model.webController(machineID: ref.machineID, paneID: paneID), page: page, machineID: ref.machineID, paneID: paneID)
            } else if chat, let terminal, let feed = model.chatFeed(machineID: ref.machineID, paneID: paneID) {
                // The terminal view is taken out of the window while the chat shows, because it
                // would still catch the mouse from under the chat.
                ChatPaneView(ref: ref, paneID: paneID, terminal: terminal, feed: feed, input: model.chatComposer(machineID: ref.machineID, paneID: paneID))
                    .contextMenu {
                        ForEach(Array(model.paneActions(machineID: ref.machineID, paneID: paneID).enumerated()), id: \.offset) { _, action in
                            if let action {
                                Button { action.action() } label: { Label(action.title, systemImage: action.symbol) }
                            } else {
                                Divider()
                            }
                        }
                    }
            } else {
                let buttons = terminal?.offeredButtons ?? []
                VStack(spacing: 0) {
                    TerminalHost(controller: model.controller(machineID: ref.machineID, paneID: paneID))
                        .padding(theme.metrics.panePadding)
                        .opacity(terminal == nil ? 0 : 1)
                    if !buttons.isEmpty {
                        AgentButtonRow(buttons: buttons) { model.pressButton($0, machineID: ref.machineID, paneID: paneID) }
                            .padding(.horizontal, theme.metrics.panePadding + 4)
                            .padding(.vertical, 8)
                            .background(SwiftUI.Color(theme.interface.content))
                            .overlay(alignment: .top) { Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1) }
                    }
                }
            }
            if terminal == nil, page == nil { emptyState }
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
        let fill = SwiftUI.Color(selected ? theme.interface.elevated : theme.interface.hover)
        HStack(spacing: 6) {
            if state != nil { StatusDot(state: state, size: 7) }
            Text(tab.name)
                .lineLimit(1)
                .font(.system(size: theme.metrics.uiFontSize - 1, weight: selected ? .medium : .regular))
                .foregroundStyle(SwiftUI.Color(selected ? theme.interface.textPrimary : theme.interface.textSecondary))
            if model.zoomedPane(in: tab) != nil {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                    .help("One pane fills this tab")
            }
            // Only the front tab keeps room for its close button. The other tabs sit close
            // together and show the button over their own edge under the pointer.
            if selected { close }
        }
        .padding(.leading, 11)
        .padding(.trailing, selected ? 5 : 11)
        .frame(height: theme.metrics.tabBarHeight - 12)
        .background(
            RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 1)
                .fill(fill.opacity(selected || hovering ? 1 : 0))
                .shadow(color: .black.opacity(selected ? (theme.isDark ? 0.3 : 0.08) : 0), radius: 1.5, y: 0.5)
        )
        .overlay(alignment: .trailing) {
            if !selected, hovering, model.tabDrag == nil {
                close
                    .padding(.leading, 10)
                    .padding(.trailing, 4)
                    .frame(maxHeight: .infinity)
                    // The name fades out under the button, so the two never run together.
                    .background(LinearGradient(colors: [fill.opacity(0), fill, fill], startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius + 1))
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.selectTab(tab.id, in: ref) }
        .contextMenu {
            Button("Rename Tab…") {
                model.sheet = .textPrompt(TextPrompt(title: "Rename Tab", placeholder: "Tab name", initial: tab.name) { name in
                    model.renameTab(tab.id, in: ref, to: name)
                })
            }
            Button("Close Tab") { model.confirmCloseTab(tab.id, in: ref) }
        }
        .help(index < 9 ? "\(tab.name)  \(Shortcuts.tab(index + 1).label)" : tab.name)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// The button that closes the tab.
    private var close: some View {
        Button {
            model.confirmCloseTab(tab.id, in: ref)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Close Tab")
        .accessibilityLabel("Close tab \(tab.name)")
    }
}

/// Collects where each tab is in the tab strip, by tab id.
struct TabFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    /// Joins the frames reported by each tab.
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The strip of tabs above the panes.
struct TabBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let ref: SpaceRef
    let space: Space
    let selectedTabID: String?
    @State private var frames: [String: CGRect] = [:]

    private static let strip = "tab-strip"

    var body: some View {
        let drag = model.tabDrag.flatMap { d in space.tabs.contains { $0.id == d.tabID } ? d : nil }
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(Array(space.tabs.enumerated()), id: \.element.id) { index, tab in
                        let dragged = drag?.tabID == tab.id
                        TabItemView(ref: ref, tab: tab, selected: tab.id == selectedTabID, index: index)
                            // The tab stays in its place and fades, so nothing covers the line
                            // that shows where it will land.
                            .opacity(dragged ? 0.4 : 1)
                            .background(GeometryReader { geo in
                                SwiftUI.Color.clear.preference(key: TabFramesKey.self, value: [tab.id: geo.frame(in: .named(Self.strip))])
                            })
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.strip))
                                    .onChanged { value in
                                        model.tabDrag = TabDrag(tabID: tab.id, x: value.location.x, translation: value.translation.width)
                                    }
                                    .onEnded { _ in
                                        if let slot = dropSlot(drag: model.tabDrag) { model.moveTab(tab.id, toSlot: slot, in: ref) }
                                        model.tabDrag = nil
                                    }
                            )
                    }
                }
                .padding(.horizontal, 8)
                .coordinateSpace(name: Self.strip)
                .onPreferenceChange(TabFramesKey.self) { frames = $0 }
                .overlay(alignment: .topLeading) {
                    if let slot = dropSlot(drag: drag), let x = TabOrder.lineX(slot: slot, spans: spans, edge: 1.5) {
                        Capsule()
                            .fill(SwiftUI.Color(theme.interface.accent))
                            .frame(width: 2, height: theme.metrics.tabBarHeight - 14)
                            .offset(x: x - 1, y: 7)
                            .allowsHitTesting(false)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: space.tabs.map(\.id))
            }
            if let tab = space.tabs.first(where: { $0.id == selectedTabID }), let zoomed = model.zoomedPane(in: tab) {
                Button {
                    model.toggleZoom(machineID: ref.machineID, paneID: zoomed)
                } label: {
                    Label("Zoomed · \(tab.root.paneIDs.count) panes", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: theme.metrics.uiFontSize - 2, weight: .medium))
                        .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                        .padding(.horizontal, 8)
                        .frame(height: theme.metrics.tabBarHeight - 16)
                        .background(SwiftUI.Color(theme.interface.accent).opacity(0.14), in: RoundedRectangle(cornerRadius: theme.metrics.smallCornerRadius))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Show All Panes  \(Shortcuts.zoomPane.label)")
            }
            IconButton(symbol: "plus", help: "New Tab") { model.showNewTabMenu(for: ref) }
            IconButton(symbol: "rectangle.split.2x1", help: "Split Right  \(Shortcuts.splitRight.label)") { model.splitFocusedPane(axis: .horizontal) }
            IconButton(symbol: "rectangle.split.1x2", help: "Split Down  \(Shortcuts.splitDown.label)") { model.splitFocusedPane(axis: .vertical) }
            // A browser pane has no agent, so it has no chat to switch to.
            if model.focusedBrowser == nil {
                IconButton(symbol: model.focusedPaneIsChat ? "terminal" : "bubble.left.and.bubble.right", help: "\(model.focusedPaneIsChat ? "Show Terminal" : "Show Chat")  \(Shortcuts.toggleChat.label)") { model.toggleChat() }
            }
            Spacer().frame(width: 4)
        }
        .frame(height: theme.metrics.tabBarHeight)
        .background(SwiftUI.Color(theme.interface.window))
        .overlay(alignment: .bottom) {
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
        }
    }

    /// Where each tab starts and ends, in tab order.
    private var spans: [ClosedRange<Double>] {
        space.tabs.compactMap { tab in frames[tab.id].map { Double($0.minX)...Double($0.maxX) } }
    }

    /// The gap a dragged tab would land in, or nil when the drop would change nothing.
    private func dropSlot(drag: TabDrag?) -> Int? {
        guard let drag, spans.count == space.tabs.count, let from = space.tabs.firstIndex(where: { $0.id == drag.tabID }) else { return nil }
        let slot = TabOrder.slot(at: Double(drag.x), spans: spans)
        return TabOrder.changes(from: from, toSlot: slot) ? slot : nil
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
                } else if case .waiting(.needsLogin, _) = session.phase, model.machine(machineID)?.usesSystemSSH != true {
                    Button("Open Setup…") { model.sheet = .machineSetup(machineID) }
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
                if machine?.usesSystemSSH == true {
                    title = "\(name) needs a login"
                    detail = "SSH could not log in by itself (\(text)). Run “ssh \(host)” in a terminal once, or add your key to your SSH agent."
                } else if text.lowercased().contains("host key") {
                    title = "\(name) shows a different identity"
                    detail = "A machine shows a new identity after its system was set up again. Open the setup to trust it."
                } else {
                    title = "\(name) does not know the Shellac key yet"
                    detail = "Shellac adds its key to the machine one time. Open the setup to finish."
                }
                symbol = "key"
            case .coreMissing:
                title = "Herdr Core is not installed on \(name)"
                detail = "Shellac installs it there by itself. If that did not work, you can run Herdr's installer on the machine:  \(CoreInstaller.installLine)"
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
    @ObservedObject var git: GitPanel
    @State private var liveWidth: Double?

    var body: some View {
        if let space = model.space(ref), let tab = model.selectedTab(in: ref) {
            let showFiles = model.state.filePanelVisible
            let mode = model.panelMode
            Group {
                if showFiles, mode == .files, files.fullScreen, files.open != nil {
                    // The panes are taken out while a file is large, because a terminal is an
                    // AppKit view and would take the mouse from a file drawn over it.
                    FileViewer(panel: files)
                } else if showFiles, mode != .files, git.large, !git.route.isEmpty {
                    GitDetailView(git: git)
                } else {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            TabBarView(ref: ref, space: space, selectedTabID: tab.id)
                            Group {
                                if let zoomed = model.zoomedPane(in: tab) {
                                    PaneView(ref: ref, tab: tab, paneID: zoomed).id(zoomed)
                                } else {
                                    PaneTreeView(ref: ref, tab: tab, node: tab.root)
                                }
                            }
                                .id(tab.id)
                                .overlay(alignment: .top) { ConnectionBanner(machineID: ref.machineID) }
                                .animation(.easeOut(duration: 0.2), value: model.session(ref.machineID)?.phase)
                        }
                        .frame(minWidth: 260)
                        .layoutPriority(1)
                        if showFiles {
                            FilePanelDivider(liveWidth: $liveWidth)
                            FilePanelView(panel: files, git: git)
                                .frame(width: FilePanelDivider.clamp(liveWidth ?? model.state.filePanelWidth))
                        }
                    }
                }
            }
            .background(SwiftUI.Color(theme.terminal.background))
            // The git views stay on the space's own folder, whatever folder its terminals are in.
            .task(id: "\(ref.machineID)|\(space.cwd)|\(showFiles)") {
                guard showFiles, !space.cwd.isEmpty else { return }
                // Files change while agents work, so the checkout is read again and again.
                while !Task.isCancelled {
                    git.point(session: model.session(ref.machineID), machineID: ref.machineID, folder: space.cwd)
                    await git.refresh()
                    try? await Task.sleep(for: .seconds(model.panelMode == .files ? 8 : 3))
                }
            }
            .onChange(of: model.settings.terminalFontSize, initial: true) { _, _ in model.styleFiles() }
            .onChange(of: model.settings.terminalFontName) { _, _ in model.styleFiles() }
            .onChange(of: theme.id) { _, _ in model.styleFiles() }
        }
    }
}
