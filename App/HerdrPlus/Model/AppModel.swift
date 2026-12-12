//
// AppModel.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import Combine
import HerdrKit
import Network
import SwiftUI

/// A sheet the main window can show.
enum ActiveSheet: Identifiable, Equatable {
    case newSpace(project: String?)
    case addMachine
    case newWorktree(parent: SpaceRef)
    case textPrompt(TextPrompt)
    case picture(PicturePreview)

    var id: String {
        switch self {
        case .newSpace: return "newSpace"
        case .addMachine: return "addMachine"
        case .newWorktree(let p): return "wt-\(p.spaceID)"
        case .textPrompt(let p): return "prompt-\(p.id)"
        case .picture(let p): return "picture-\(p.id)"
        }
    }
}

/// A picture to show large, over the window.
struct PicturePreview: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var image: NSImage

    /// Two previews are the same only when they are the same request.
    static func == (a: PicturePreview, b: PicturePreview) -> Bool { a.id == b.id }
}

/// A one-field question, such as "rename this tab".
/// Something in the sidebar that can be dragged, or dropped on.
enum SidebarItem: Hashable {
    case project(String)
    case space(SpaceRef)
}

/// Where a dragged sidebar item will land: before or after another item. A space dropped
/// "after" a project becomes that project's first space.
struct SidebarDrop: Equatable {
    var target: SidebarItem
    var after: Bool
}

struct TextPrompt: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String = ""
    var placeholder: String = ""
    var initial: String = ""
    var confirm: String = "Save"
    var action: (String) -> Void

    /// Two prompts are the same prompt only when they are the same instance.
    static func == (a: TextPrompt, b: TextPrompt) -> Bool { a.id == b.id }
}

/// A yes/no question shown before something that cannot be undone.
struct ConfirmPrompt: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirm: String
    var destructive = true
    var action: () -> Void
}

/// Why a chat message with pictures could not be sent.
enum ChatSendError: LocalizedError {
    case agentIsAsking
    case terminalNotReady

    var errorDescription: String? {
        switch self {
        case .agentIsAsking: return "The agent is waiting for an answer. Answer it in the terminal first."
        case .terminalNotReady: return "The terminal is not connected yet. Try again in a moment."
        }
    }
}

/// A tab in the middle of a drag: which tab, where the pointer is in the tab strip, and
/// how far the tab has come.
struct TabDrag: Equatable {
    var tabID: String
    var x: CGFloat
    var translation: CGFloat
}

/// One entry of a pane's right-click menu.
struct PaneAction {
    var title: String
    var symbol: String
    /// The key of the same command in the menu bar, shown next to the title.
    var key: String?
    var shift = false
    var action: () -> Void
}

/// The whole app's state: machines, their connections and layouts, what is selected, and
/// every action the person can take. Views read from here and call into here.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let config: ConfigStore
    @Published var settings: AppSettings { didSet { config.save(settings); applyTheme() } }
    @Published private(set) var machines: [MachineConfig]
    @Published var state: LocalState { didSet { scheduleStateSave() } }
    @Published private(set) var theme: Theme = .dark
    @Published var sheet: ActiveSheet?
    @Published var confirm: ConfirmPrompt?
    @Published var paletteVisible = false
    @Published var inboxVisible = false
    @Published var errorMessage: String?

    private(set) var sessions: [String: MachineSession] = [:]
    private(set) var stores: [String: LayoutStore] = [:]
    private var terminalControllers: [String: TerminalController] = [:]
    #if DEBUG
    /// The last link a test opened.
    var lastOpenedLink: URL?
    #endif
    /// The conversation reader of each pane that has shown the chat view.
    /// Installs and updates Herdr Core on the machines.
    let cores = CoreManager()
    let links = LinkManager()
    /// The machine the next New Space sheet starts on, when the person chose one first.
    var newSpaceMachine: String?
    /// The tab the Settings window shows.
    @Published var settingsTab = "general"
    /// The git state of each space's folder, by machine id and folder.
    @Published var git: [String: GitStatus] = [:]
    /// The sidebar item being dragged, and where it would land if dropped now.
    @Published var sidebarDrag: SidebarItem?
    @Published var sidebarDrop: SidebarDrop?
    /// Where each sidebar row is, so a drag can tell which row the pointer is over.
    var sidebarFrames: [SidebarItem: CGRect] = [:]
    /// The tab being dragged in the tab bar, while a drag is under way.
    @Published var tabDrag: TabDrag?
    /// The pane that fills its tab for now, by tab id. It is not saved: a zoom is a
    /// passing view, not part of the layout.
    @Published var zoomedPanes: [String: String] = [:]
    /// The files of the focused terminal's folder, for the panel on the right.
    let files = FilePanel()
    private var chatFeeds: [String: ChatFeed] = [:]
    /// What is typed in each pane's chat box. Kept here so a draft outlives its view.
    private var chatComposers: [String: ChatComposer] = [:]
    private var cancellables: [String: Set<AnyCancellable>] = [:]
    private var globalCancellables = Set<AnyCancellable>()
    private var stateSave: DispatchWorkItem?
    private let pathMonitor = NWPathMonitor()
    private var lastPathSignature = ""
    let notifier = Notifier()

    /// Loads saved configuration. Connections start in `start()`, once the app is running.
    init(config: ConfigStore = ConfigStore()) {
        self.config = config
        self.settings = config.loadSettings()
        self.machines = config.loadMachines()
        self.state = config.loadState()
        applyTheme()
    }

    // MARK: - Lifecycle

    /// Connects every machine and starts listening for wake, network and appearance changes.
    func start() {
        for machine in machines { connect(machine) }

        // After sleep every line is dead but may not have noticed, so all are redialed at once.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.sessions.values.forEach { $0.forceReconnect() } } }
            .store(in: &globalCancellables)

        DistributedNotificationCenter.default().publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))
            .sink { [weak self] _ in Task { @MainActor in self?.applyTheme() } }
            .store(in: &globalCancellables)

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let signature = "\(path.status)-\(path.availableInterfaces.map(\.name).joined(separator: ","))"
            Task { @MainActor in self?.networkChanged(signature: signature, usable: path.status == .satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "herdrplus.network"))

        notifier.onOpen = { [weak self] machineID, address in self?.reveal(machineID: machineID, address: address) }
        notifier.requestPermission()
    }

    /// Reacts to a network change: waiting machines retry now, connected ones are checked.
    private func networkChanged(signature: String, usable: Bool) {
        guard signature != lastPathSignature else { return }
        lastPathSignature = signature
        guard usable else { return }
        for session in sessions.values {
            if session.phase == .connected { session.probe() } else { session.reconnectNow() }
        }
    }

    /// Creates the session and layout store for a machine and starts connecting.
    private func connect(_ machine: MachineConfig) {
        let target: MachineTarget = machine.sshHost.map { .ssh(host: $0) } ?? .local
        let sessionName = machine.session
        let session = MachineSession(id: machine.id) {
            try TransportFactory.make(target: target, session: sessionName)
        }
        let store = LayoutStore(session: session)
        sessions[machine.id] = session
        stores[machine.id] = store

        var bag = Set<AnyCancellable>()
        // Views observe only this model, so changes inside sessions and stores are forwarded.
        session.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        session.$terminals.combineLatest(session.$epoch, store.$document)
            .debounce(for: .milliseconds(30), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncTerminalControllers(machineID: machine.id) }
            .store(in: &bag)
        cores.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        links.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        // A machine that connects may now reach others, or be reached, so the links are checked.
        session.$phase.removeDuplicates().filter { $0 == .connected }
            .sink { [weak self] _ in Task { @MainActor in if let self { self.links.schedule(self) } } }
            .store(in: &bag)
        // A machine is asked what it is each time it connects, until it has answered once.
        session.$phase.removeDuplicates().filter { $0 == .connected }
            .sink { [weak self, weak session] _ in
                guard let self, let session else { return }
                Task { await self.cores.checkLatest(); await self.cores.learn(machine.id, session: session) }
            }.store(in: &bag)
        // A machine with no Herdr Core gets it installed without a question.
        session.$phase.removeDuplicates()
            .sink { [weak self, weak session] phase in
                guard let self, let session, case .waiting(.coreMissing, _) = phase else { return }
                self.cores.installIfMissing(machine, session: session)
            }.store(in: &bag)
        session.notices.sink { [weak self] notice in
            Task { @MainActor in self?.handle(notice, machineID: machine.id) }
        }.store(in: &bag)
        cancellables[machine.id] = bag
        session.start()
    }

    /// Reacts to things a machine reports: status changes become notifications, and a shell
    /// the person exited closes its pane, as any terminal app would.
    private func handle(_ notice: SessionNotice, machineID: String) {
        switch notice {
        case .statusChanged(let terminal, _, let to):
            notifier.statusChanged(model: self, machineID: machineID, terminal: terminal, state: to)
        case .terminalFinished(let terminal, let reason):
            guard reason == "exited", let paneID = terminal.labels?[LayoutLabels.pane] else { return }
            closePane(machineID: machineID, paneID: paneID, killTerminal: false)
        default:
            break
        }
    }

    // MARK: - Theme

    /// Picks the theme for the current setting and system appearance.
    func applyTheme() {
        let mode = ThemeMode(rawValue: settings.themeMode) ?? .system
        let systemDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let next = mode.resolve(systemIsDark: systemDark)
        if next != theme { theme = next }
        NSApp?.appearance = NSAppearance(named: next.isDark ? .darkAqua : .aqua)
        terminalControllers.values.forEach { $0.applyAppearance() }
    }

    // MARK: - Lookups

    /// The session for a machine.
    func session(_ machineID: String) -> MachineSession? { sessions[machineID] }
    /// The layout store for a machine.
    func store(_ machineID: String) -> LayoutStore? { stores[machineID] }
    /// The saved description of a machine.
    func machine(_ machineID: String) -> MachineConfig? { machines.first { $0.id == machineID } }

    /// The sidebar's tree: projects, their spaces from every machine, and nested worktrees.
    var projects: [ProjectEntry] {
        ProjectTree.build(
            machines: machines.map { ($0.id, $0.name, stores[$0.id]?.document.spaces ?? []) },
            order: state.projectOrder,
            extraProjects: state.emptyProjects
        )
    }

    /// Every project name, for pickers.
    var projectNames: [String] { projects.map(\.name).filter { $0 != ProjectTree.unnamedProject } }

    /// The selected space, if it still exists.
    var selection: SpaceRef? {
        guard let m = state.selectedMachineID, let s = state.selectedSpaceID,
              stores[m]?.document.space(s) != nil else { return nil }
        return SpaceRef(machineID: m, spaceID: s)
    }

    /// The space a reference points to.
    func space(_ ref: SpaceRef) -> Space? { stores[ref.machineID]?.document.space(ref.spaceID) }

    /// The tab in front for a space: the remembered one, else the first.
    func selectedTab(in ref: SpaceRef) -> LayoutTab? {
        guard let space = space(ref) else { return nil }
        let remembered = state.selectedTabs["\(ref.machineID)/\(ref.spaceID)"]
        return space.tabs.first { $0.id == remembered } ?? space.tabs.first
    }

    /// The pane with keyboard focus in a tab: the remembered one, else the first.
    func focusedPane(in tab: LayoutTab) -> String? {
        let ids = tab.root.paneIDs
        if let remembered = state.focusedPanes[tab.id], ids.contains(remembered) { return remembered }
        return ids.first
    }

    /// The live terminal shown in a pane.
    func terminal(machineID: String, paneID: String) -> CoreTerminal? {
        stores[machineID]?.terminal(forPane: paneID)
    }

    /// The most urgent agent state among a set of panes, for a tab or space badge.
    func aggregateState(machineID: String, paneIDs: [String]) -> AgentState? {
        paneIDs.compactMap { terminal(machineID: machineID, paneID: $0)?.agentState }
            .filter { $0 != .other }
            .min { $0.urgency < $1.urgency }
    }

    // MARK: - Selection

    /// Brings a space to the front.
    func select(_ ref: SpaceRef) {
        state.selectedMachineID = ref.machineID
        state.selectedSpaceID = ref.spaceID
        focusCurrentTerminal()
    }

    /// Brings a tab to the front.
    func selectTab(_ tabID: String, in ref: SpaceRef) {
        state.selectedTabs["\(ref.machineID)/\(ref.spaceID)"] = tabID
        focusCurrentTerminal()
    }

    /// Records which pane has focus, and marks its agent's latest turn as seen.
    func paneFocused(machineID: String, paneID: String) {
        guard let located = stores[machineID]?.document.location(ofPane: paneID) else { return }
        if state.focusedPanes[located.tab.id] != paneID { state.focusedPanes[located.tab.id] = paneID }
        markSeen(machineID: machineID, paneID: paneID)
    }

    /// True when the pane is the focused pane of the tab the person is looking at.
    func isCurrentPane(machineID: String, paneID: String) -> Bool {
        guard let ref = selection, ref.machineID == machineID, let tab = selectedTab(in: ref) else { return false }
        return focusedPane(in: tab) == paneID
    }

    /// Gives keyboard focus to the focused pane of the front tab.
    func focusCurrentTerminal() {
        DispatchQueue.main.async { [self] in
            guard let ref = selection, let tab = selectedTab(in: ref), let pane = focusedPane(in: tab) else { return }
            controller(machineID: ref.machineID, paneID: pane).focus()
            markSeen(machineID: ref.machineID, paneID: pane)
        }
    }

    /// The pane that fills the tab, if one is zoomed. A zoom holds only while its pane has
    /// the focus, so anything that takes the person to another pane shows that pane.
    func zoomedPane(in tab: LayoutTab) -> String? {
        guard let zoomed = zoomedPanes[tab.id], tab.root.paneIDs.count > 1, focusedPane(in: tab) == zoomed else { return nil }
        return zoomed
    }

    /// True when the pane the person is in fills its tab.
    var focusedPaneIsZoomed: Bool {
        guard let ref = selection, let tab = selectedTab(in: ref) else { return false }
        return zoomedPane(in: tab) != nil
    }

    /// Makes a pane fill its tab, or puts all the panes back.
    func toggleZoom(machineID: String, paneID: String) {
        guard let located = stores[machineID]?.document.location(ofPane: paneID), located.tab.root.paneIDs.count > 1 else { return }
        if zoomedPane(in: located.tab) == paneID {
            zoomedPanes[located.tab.id] = nil
        } else {
            state.focusedPanes[located.tab.id] = paneID
            zoomedPanes[located.tab.id] = paneID
        }
        focusCurrentTerminal()
    }

    /// Zooms the focused pane of the front tab, or puts all the panes back.
    func toggleZoomFocused() {
        guard let ref = selection, let tab = selectedTab(in: ref), let pane = focusedPane(in: tab) else { return }
        toggleZoom(machineID: ref.machineID, paneID: pane)
    }

    /// Moves focus to the next or previous pane in the front tab.
    func focusAdjacentPane(forward: Bool) {
        guard let ref = selection, let tab = selectedTab(in: ref), let current = focusedPane(in: tab) else { return }
        let ids = tab.root.paneIDs
        guard ids.count > 1, let i = ids.firstIndex(of: current) else { return }
        let next = ids[(i + (forward ? 1 : ids.count - 1)) % ids.count]
        // A zoom follows the focus, so the person can walk through the panes one at a time.
        if zoomedPane(in: tab) != nil { zoomedPanes[tab.id] = next }
        state.focusedPanes[tab.id] = next
        focusCurrentTerminal()
    }

    /// Moves to the next or previous tab of the front space.
    func selectAdjacentTab(forward: Bool) {
        guard let ref = selection, let space = space(ref), let current = selectedTab(in: ref),
              let i = space.tabs.firstIndex(where: { $0.id == current.id }), space.tabs.count > 1 else { return }
        selectTab(space.tabs[(i + (forward ? 1 : space.tabs.count - 1)) % space.tabs.count].id, in: ref)
    }

    /// Selects a tab of the front space by its position, for ⌘1…⌘9.
    func selectTab(index: Int) {
        guard let ref = selection, let space = space(ref), space.tabs.indices.contains(index) else { return }
        selectTab(space.tabs[index].id, in: ref)
    }

    /// Jumps to wherever a terminal is shown. Used by notifications and the inbox.
    func reveal(machineID: String, address: String) {
        guard let terminal = sessions[machineID]?.terminals[address],
              let paneID = terminal.labels?[LayoutLabels.pane],
              let located = stores[machineID]?.document.location(ofPane: paneID) else { return }
        state.selectedMachineID = machineID
        state.selectedSpaceID = located.space.id
        state.selectedTabs["\(machineID)/\(located.space.id)"] = located.tab.id
        state.focusedPanes[located.tab.id] = paneID
        inboxVisible = false
        NSApp.activate(ignoringOtherApps: true)
        focusCurrentTerminal()
    }

    // MARK: - Seen tracking

    /// The key that identifies a terminal across machines in saved state.
    private func seenKey(_ machineID: String, _ address: String) -> String { "\(machineID)/\(address)" }

    /// Remembers that the person has looked at a pane's terminal at its current turn.
    func markSeen(machineID: String, paneID: String) {
        guard let t = terminal(machineID: machineID, paneID: paneID), let turn = t.turn else { return }
        let key = seenKey(machineID, t.address)
        if state.seenTurns[key] != turn { state.seenTurns[key] = turn }
    }

    /// True when an agent has finished a turn the person has not looked at yet.
    func isUnseen(machineID: String, terminal: CoreTerminal) -> Bool {
        guard let turn = terminal.turn, turn > 0 else { return false }
        return (state.seenTurns[seenKey(machineID, terminal.address)] ?? 0) < turn
    }

    /// True when the terminal is on screen in the front window right now.
    func isVisible(machineID: String, terminal: CoreTerminal) -> Bool {
        guard NSApp.isActive, let ref = selection, ref.machineID == machineID,
              let tab = selectedTab(in: ref), let paneID = terminal.labels?[LayoutLabels.pane] else { return false }
        return tab.root.contains(pane: paneID)
    }

    // MARK: - Terminal controllers

    /// The controller that owns a pane's terminal view. Controllers are kept while their pane
    /// exists, so switching tabs or spaces keeps scrollback and does not re-attach.
    func controller(machineID: String, paneID: String) -> TerminalController {
        let key = "\(machineID)/\(paneID)"
        if let existing = terminalControllers[key] { return existing }
        let made = TerminalController(model: self, machineID: machineID, paneID: paneID)
        terminalControllers[key] = made
        return made
    }

    /// Re-checks every controller of a machine after its terminals, connection or layout
    /// changed, and drops controllers whose pane is gone.
    private func syncTerminalControllers(machineID: String) {
        let panes = stores[machineID]?.document.allPaneIDs ?? []
        let loaded = stores[machineID]?.loaded ?? false
        for (key, controller) in terminalControllers where controller.machineID == machineID {
            if loaded, !panes.contains(controller.paneID) {
                controller.shutdown()
                terminalControllers.removeValue(forKey: key)
                chatFeeds.removeValue(forKey: key)?.stop()
                chatComposers.removeValue(forKey: key)
            } else {
                controller.sync()
            }
        }
    }

    // MARK: - Chat view

    /// True when a pane shows the chat view. The choice lives in the machine's layout, so it
    /// holds after a restart and on every device.
    func isChat(machineID: String, paneID: String) -> Bool {
        stores[machineID]?.document.isChat(pane: paneID) ?? false
    }

    /// Switches a pane between the terminal and the chat view. Both show the same agent, so
    /// nothing is lost either way.
    func setChat(_ on: Bool, machineID: String, paneID: String) {
        guard on != isChat(machineID: machineID, paneID: paneID) else { return }
        stores[machineID]?.mutate { $0.setChat(pane: paneID, to: on) }
        if !on {
            chatFeeds["\(machineID)/\(paneID)"]?.stop()
            // The chat's text box holds the keyboard, and the terminal will not take it from a text box.
            NSApp.keyWindow?.makeFirstResponder(nil)
            focusCurrentTerminal()
        }
    }

    /// Shows a picture large, over the window.
    func preview(_ image: NSImage, name: String = "Picture") {
        sheet = .picture(PicturePreview(name: name, image: image))
    }

    /// Switches the focused pane of the front tab between the terminal and the chat view.
    func toggleChat() {
        guard let ref = selection, let tab = selectedTab(in: ref), let pane = focusedPane(in: tab) else { return }
        setChat(!isChat(machineID: ref.machineID, paneID: pane), machineID: ref.machineID, paneID: pane)
    }

    /// True when the focused pane of the front tab shows the chat view.
    var focusedPaneIsChat: Bool {
        guard let ref = selection, let tab = selectedTab(in: ref), let pane = focusedPane(in: tab) else { return false }
        return isChat(machineID: ref.machineID, paneID: pane)
    }

    /// The process id of the Claude Code that runs in a terminal, or nil when something else runs there.
    func claudeProcess(in terminal: CoreTerminal) -> Int? {
        guard let foreground = terminal.foreground else { return nil }
        let program = (foreground.argv.first.map { ($0 as NSString).lastPathComponent }) ?? ""
        return program == "claude" || terminal.status?.app == "claude-code" ? foreground.pid : nil
    }

    /// The conversation reader for a pane. One is kept per pane so the chat is there at once
    /// when the person switches back to it.
    func chatFeed(machineID: String, paneID: String) -> ChatFeed? {
        let key = "\(machineID)/\(paneID)"
        if let existing = chatFeeds[key] { return existing }
        guard let session = sessions[machineID] else { return nil }
        let made = ChatFeed(session: session)
        chatFeeds[key] = made
        return made
    }

    // MARK: - File panel

    /// The folder the file panel shows: where the focused terminal of the front tab is.
    /// A pane with no terminal shows its space's folder.
    var fileTarget: (machineID: String, folder: String)? {
        guard let ref = selection, let space = space(ref) else { return nil }
        let pane = selectedTab(in: ref).flatMap { focusedPane(in: $0) }
        let folder = pane.flatMap { terminal(machineID: ref.machineID, paneID: $0)?.currentDirectory } ?? space.cwd
        return folder.isEmpty ? nil : (ref.machineID, folder)
    }

    /// Shows or hides the file panel.
    func toggleFilePanel() {
        state.filePanelVisible.toggle()
        if !state.filePanelVisible {
            files.fullScreen = false
            focusCurrentPane()
        }
    }

    /// Shows the file panel's list and puts the keyboard in its search box.
    func findFile() {
        guard selection != nil else { return }
        state.filePanelVisible = true
        files.closeFile()
        // The box does not exist until the panel is drawn.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.files.focusSearch() }
    }

    /// Gives the file viewer the theme's colors and the terminal's font.
    func styleFiles() {
        files.setStyle(CodeStyle(theme: theme, fontName: settings.terminalFontName, fontSize: settings.terminalFontSize))
    }

    /// Gives the keyboard back to the focused pane of the front tab.
    func focusCurrentPane() {
        guard let ref = selection, let tab = selectedTab(in: ref), let pane = focusedPane(in: tab) else { return }
        if isChat(machineID: ref.machineID, paneID: pane) { return }
        let view = controller(machineID: ref.machineID, paneID: pane).view
        view.window?.makeFirstResponder(view)
    }

    /// The chat box state of a pane, made on first use.
    func chatComposer(machineID: String, paneID: String) -> ChatComposer {
        let key = "\(machineID)/\(paneID)"
        if let existing = chatComposers[key] { return existing }
        let made = ChatComposer()
        chatComposers[key] = made
        return made
    }

    /// Sends a chat message to the agent in a pane, the way a person pastes and presses Return.
    ///
    /// Each picture is copied to the agent's machine and its path is pasted alone, which is
    /// how the agent knows to attach it as a picture.
    func sendChat(_ text: String, attachments: [ChatAttachment] = [], machineID: String, paneID: String) async throws {
        guard let session = sessions[machineID], let terminal = terminal(machineID: machineID, paneID: paneID) else { throw SessionError.notConnected }
        // A paste would go into the agent's question and not into a new message.
        guard terminal.agentState != .blocked else { throw ChatSendError.agentIsAsking }
        let controller = controller(machineID: machineID, paneID: paneID)
        // The message is typed through the terminal's own stream. Core's send waits up to a
        // minute when someone typed in the terminal a moment ago, and a chat must not wait.
        // What was left in the agent's input line is cleared, so it does not join the message.
        guard controller.clearLine() else {
            guard attachments.isEmpty else { throw ChatSendError.terminalNotReady }
            _ = try await session.call("terminal.send", ["terminal": .string(terminal.address), "text": .string(text)])
            return
        }
        try await Task.sleep(nanoseconds: 80_000_000)
        for attachment in attachments {
            let path = try await session.putFile(terminal: terminal.address, name: attachment.name, data: attachment.data)
            guard controller.paste(path) else { throw ChatSendError.terminalNotReady }
            // The agent reads the picture file before it shows it as attached.
            try await Task.sleep(nanoseconds: 700_000_000)
        }
        if !text.isEmpty {
            guard controller.paste(text) else { throw ChatSendError.terminalNotReady }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        controller.pressReturn()
    }

    /// True when the agent's terminal shows a screen that waits for a key, such as a list to
    /// pick from or a yes-or-no question. Core does not report these, so the footer that the
    /// agent draws under every such screen is looked for.
    func agentShowsDialog(machineID: String, paneID: String) async -> Bool {
        guard let session = sessions[machineID], let terminal = terminal(machineID: machineID, paneID: paneID),
              let answer = try? await session.call("terminal.read", ["terminal": .string(terminal.address)]),
              let screen = answer["text"]?.stringValue else { return false }
        let foot = screen.split(separator: "\n").suffix(6).joined(separator: "\n").lowercased()
        return ["to confirm", "esc to cancel", "esc to close", "esc to exit", "esc to go back", "to select"].contains { foot.contains($0) }
    }

    /// Presses the agent's stop key.
    func interruptAgent(machineID: String, paneID: String) {
        guard let session = sessions[machineID], let terminal = terminal(machineID: machineID, paneID: paneID) else { return }
        Task { _ = try? await session.call("terminal.interrupt", ["terminal": .string(terminal.address), "timeout": 3]) }
    }

    // MARK: - Terminals

    /// Starts a shell for a pane, in the space's folder, labelled so it shows in that pane.
    func startTerminal(machineID: String, spaceID: String, tabID: String, paneID: String, cwd: String?) {
        guard let session = sessions[machineID] else { return }
        let size = controller(machineID: machineID, paneID: paneID).gridSize
        Task {
            do {
                _ = try await session.runTerminal(
                    cwd: cwd,
                    labels: LayoutStore.labels(space: spaceID, tab: tabID, pane: paneID),
                    cols: size.cols, rows: size.rows
                )
            } catch {
                self.report(error)
            }
        }
    }

    /// Starts a shell in a pane that has none, using the space's folder.
    func startTerminal(machineID: String, paneID: String) {
        guard let located = stores[machineID]?.document.location(ofPane: paneID) else { return }
        startTerminal(machineID: machineID, spaceID: located.space.id, tabID: located.tab.id, paneID: paneID, cwd: located.space.cwd)
    }

    /// Ends the terminals shown in the given panes.
    private func killTerminals(machineID: String, paneIDs: [String]) {
        guard let session = sessions[machineID] else { return }
        let addresses = paneIDs.compactMap { terminal(machineID: machineID, paneID: $0)?.address }
        Task { for address in addresses { try? await session.killTerminal(address) } }
    }

    // MARK: - Spaces

    /// Creates a space with one tab and one terminal, and brings it to the front.
    func createSpace(machineID: String, name: String, project: String, cwd: String, parentID: String? = nil, worktree: WorktreeInfo? = nil) {
        guard let store = stores[machineID] else { return }
        let space = Space(name: name, project: project, cwd: cwd, parentID: parentID, worktree: worktree)
        store.mutate { $0.spaces.append(space) }
        state.emptyProjects.removeAll { $0 == project }
        select(SpaceRef(machineID: machineID, spaceID: space.id))
        let tab = space.tabs[0]
        startTerminal(machineID: machineID, spaceID: space.id, tabID: tab.id, paneID: tab.root.paneIDs[0], cwd: cwd)
    }

    /// Renames a space.
    func renameSpace(_ ref: SpaceRef, to name: String) {
        stores[ref.machineID]?.mutate { $0.updateSpace(ref.spaceID) { $0.name = name } }
    }

    /// Moves a space to another project.
    func moveSpace(_ ref: SpaceRef, toProject project: String) {
        stores[ref.machineID]?.mutate { doc in
            doc.updateSpace(ref.spaceID) { $0.project = project }
            // Worktrees stay with the space they belong to.
            for i in doc.spaces.indices where doc.spaces[i].parentID == ref.spaceID { doc.spaces[i].project = project }
        }
        state.emptyProjects.removeAll { $0 == project }
    }

    /// Removes a space and ends its terminals. Files on the machine are not touched.
    func deleteSpace(_ ref: SpaceRef) {
        guard let space = space(ref) else { return }
        killTerminals(machineID: ref.machineID, paneIDs: space.paneIDs)
        stores[ref.machineID]?.mutate { $0.spaces.removeAll { $0.id == ref.spaceID } }
        if selection == nil, let first = projects.flatMap(\.spaces).first { select(first.ref) }
    }

    /// Asks before removing a space, because its terminals are ended.
    func confirmDeleteSpace(_ ref: SpaceRef) {
        guard let space = space(ref) else { return }
        if space.worktree != nil { return confirmRemoveWorktree(ref) }
        confirm = ConfirmPrompt(
            title: "Remove “\(space.name)”?",
            message: "Its terminals will be closed. Files on the machine are not changed.",
            confirm: "Remove"
        ) { [weak self] in self?.deleteSpace(ref) }
    }

    // MARK: - Projects

    /// Adds a project that has no spaces yet.
    func createProject(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !projectNames.contains(name) else { return }
        state.emptyProjects.append(name)
        // A project that was here before keeps its old place in the order.
        if !state.projectOrder.contains(name) { state.projectOrder.append(name) }
    }

    /// Renames a project on every machine that has spaces in it.
    func renameProject(_ old: String, to new: String) {
        let new = new.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != old else { return }
        for store in stores.values where store.document.spaces.contains(where: { $0.project == old }) {
            store.mutate { doc in
                for i in doc.spaces.indices where doc.spaces[i].project == old { doc.spaces[i].project = new }
            }
        }
        state.projectOrder = state.projectOrder.map { $0 == old ? new : $0 }
        state.emptyProjects = state.emptyProjects.map { $0 == old ? new : $0 }
        state.collapsedProjects = state.collapsedProjects.map { $0 == old ? new : $0 }
    }

    /// Removes a project that has no spaces.
    func deleteEmptyProject(_ name: String) {
        state.emptyProjects.removeAll { $0 == name }
        state.projectOrder.removeAll { $0 == name }
    }

    /// Shows or hides a project's spaces in the sidebar.
    func toggleCollapsed(_ project: String) {
        if state.collapsedProjects.contains(project) {
            state.collapsedProjects.removeAll { $0 == project }
        } else {
            state.collapsedProjects.append(project)
        }
    }

    // MARK: - Sidebar order

    /// The project a space is shown under, by the name the sidebar uses.
    private func shownProject(_ space: Space) -> String { space.project.isEmpty ? ProjectTree.unnamedProject : space.project }

    /// The space a row stands under: itself, or the space it is a worktree of.
    private func root(of ref: SpaceRef) -> SpaceRef? {
        guard let space = space(ref) else { return nil }
        if let parent = space.parentID, self.space(SpaceRef(machineID: ref.machineID, spaceID: parent)) != nil {
            return SpaceRef(machineID: ref.machineID, spaceID: parent)
        }
        return ref
    }

    /// Where the dragged item would land for the row the pointer is over, or nil when it
    /// cannot land there. A project lands before the project whose heading it is over, and
    /// after the project whose spaces it is over. A worktree only moves among the worktrees
    /// of its own space.
    func sidebarLanding(for hovered: SidebarItem, upperHalf: Bool) -> SidebarDrop? {
        switch (sidebarDrag, hovered) {
        case (.project(let name), .project(let over)):
            return name == over ? nil : SidebarDrop(target: .project(over), after: false)
        case (.project(let name), .space(let over)):
            guard let space = root(of: over).flatMap(space), shownProject(space) != name else { return nil }
            return SidebarDrop(target: .project(shownProject(space)), after: true)
        case (.space(let ref), .project(let over)):
            guard root(of: ref) == ref else { return nil }
            return SidebarDrop(target: .project(over), after: true)
        case (.space(let ref), .space(let over)):
            guard ref != over, let dragged = root(of: ref), let target = root(of: over) else { return nil }
            if dragged != ref {
                // A worktree: only another worktree of the same space is a place for it.
                return target == dragged && over != target ? SidebarDrop(target: .space(over), after: !upperHalf) : nil
            }
            if target == ref { return nil }
            // Over a worktree, the place is after the space that worktree belongs to.
            return SidebarDrop(target: .space(target), after: over == target ? !upperHalf : true)
        case (nil, _): return nil
        }
    }

    /// Follows a drag of a sidebar row: finds the row at the pointer's height and notes where
    /// a drop would land. Only the height counts, so the pointer can stray to the side.
    func dragSidebar(_ item: SidebarItem, to y: CGFloat) {
        if sidebarDrag != item { sidebarDrag = item }
        guard let (hovered, frame) = sidebarFrames.first(where: { $0.value.minY <= y && y < $0.value.maxY }) else {
            // Between two rows the last landing place holds, so the line does not flicker.
            if !sidebarFrames.values.contains(where: { abs($0.midY - y) < $0.height / 2 + 12 }) { sidebarDrop = nil }
            return
        }
        hoverSidebar(hovered, upperHalf: y < frame.midY)
    }

    /// Notes the row the pointer is over during a drag, and where a drop would land.
    func hoverSidebar(_ hovered: SidebarItem, upperHalf: Bool) {
        let landing = sidebarLanding(for: hovered, upperHalf: upperHalf)
        if landing != sidebarDrop { sidebarDrop = landing }
    }

    /// Ends a sidebar drag: moves the dragged item to the landing place, if there is one.
    @discardableResult
    func dropSidebarItem() -> Bool {
        defer { sidebarDrag = nil; sidebarDrop = nil }
        guard let drag = sidebarDrag, let drop = sidebarDrop else { return false }
        switch (drag, drop.target) {
        case (.project(let name), .project(let target)):
            state.projectOrder = SidebarOrder.projects(projects.map(\.name), moving: name, beside: target, after: drop.after)
        case (.space(let ref), .project(let target)):
            place(ref, in: target, beside: nil, after: false)
        case (.space(let ref), .space(let target)):
            guard let targetSpace = space(target) else { return false }
            place(ref, in: shownProject(targetSpace), beside: target, after: drop.after)
        case (.project, .space): return false
        }
        return true
    }

    /// Puts a space beside another among its neighbors, or first when there is no other.
    /// The neighbors of a worktree are its space's other worktrees; the neighbors of a
    /// space are the project's spaces on every machine.
    private func place(_ ref: SpaceRef, in project: String, beside target: SpaceRef?, after: Bool) {
        guard let moving = space(ref) else { return }
        let isWorktree = root(of: ref) != ref
        var neighbors: [SpaceEntry] = []
        if isWorktree {
            neighbors = projects.flatMap(\.spaces).first { $0.ref == root(of: ref) }?.worktrees ?? []
        } else {
            if shownProject(moving) != project {
                let old = moving.project
                moveSpace(ref, toProject: project == ProjectTree.unnamedProject ? "" : project)
                // A drag that takes a project's last space must not make the project vanish.
                if !old.isEmpty, !projects.contains(where: { $0.name == old }) { state.emptyProjects.append(old) }
            }
            neighbors = projects.first { $0.name == project }?.spaces ?? []
        }
        /// One text for a space on a machine, for the order math.
        func key(_ ref: SpaceRef) -> String { ref.machineID + "|" + ref.spaceID }
        let siblings = neighbors.filter { $0.ref != ref }.map { (id: key($0.ref), key: $0.space.sortKey) }
        let changes = SidebarOrder.keys(placing: key(ref), among: siblings, beside: target.map(key), after: after)
        for changed in neighbors.map(\.ref) + [ref] {
            guard let order = changes[key(changed)] else { continue }
            stores[changed.machineID]?.mutate { $0.updateSpace(changed.spaceID) { $0.order = order } }
        }
    }

    // MARK: - Tabs

    /// Adds a tab with one terminal to a space and brings it to the front.
    func addTab(to ref: SpaceRef) {
        guard let space = space(ref) else { return }
        let tab = LayoutTab(name: "Tab \(space.tabs.count + 1)")
        stores[ref.machineID]?.mutate { $0.updateSpace(ref.spaceID) { $0.tabs.append(tab) } }
        selectTab(tab.id, in: ref)
        startTerminal(machineID: ref.machineID, spaceID: space.id, tabID: tab.id, paneID: tab.root.paneIDs[0], cwd: space.cwd)
    }

    /// Renames a tab.
    func renameTab(_ tabID: String, in ref: SpaceRef, to name: String) {
        stores[ref.machineID]?.mutate { $0.updateTab(space: ref.spaceID, tab: tabID) { $0.name = name } }
    }

    /// Asks before closing a tab, because its terminals are ended and that cannot be undone.
    func confirmCloseTab(_ tabID: String, in ref: SpaceRef) {
        guard let tab = space(ref)?.tabs.first(where: { $0.id == tabID }) else { return }
        let count = tab.root.paneIDs.count
        confirm = ConfirmPrompt(
            title: "Close “\(tab.name)”?",
            message: count == 1 ? "Its terminal will be closed." : "Its \(count) terminals will be closed.",
            confirm: "Close Tab"
        ) { [weak self] in self?.closeTab(tabID, in: ref) }
    }

    /// Closes a tab and ends its terminals. A space always keeps at least one tab.
    func closeTab(_ tabID: String, in ref: SpaceRef) {
        guard let space = space(ref), let tab = space.tabs.first(where: { $0.id == tabID }) else { return }
        killTerminals(machineID: ref.machineID, paneIDs: tab.root.paneIDs)
        if space.tabs.count == 1 {
            // The last tab is replaced by a fresh one, so the space is never left with nothing to show.
            let fresh = LayoutTab(name: "Tab 1")
            stores[ref.machineID]?.mutate { $0.updateSpace(ref.spaceID) { $0.tabs = [fresh] } }
            startTerminal(machineID: ref.machineID, spaceID: space.id, tabID: fresh.id, paneID: fresh.root.paneIDs[0], cwd: space.cwd)
        } else {
            stores[ref.machineID]?.mutate { $0.updateSpace(ref.spaceID) { $0.tabs.removeAll { $0.id == tabID } } }
        }
        focusCurrentTerminal()
    }

    /// Moves a tab into a gap between tabs, after a drag.
    func moveTab(_ tabID: String, toSlot slot: Int, in ref: SpaceRef) {
        stores[ref.machineID]?.mutate { doc in
            doc.updateSpace(ref.spaceID) { space in
                guard let from = space.tabs.firstIndex(where: { $0.id == tabID }) else { return }
                space.tabs = TabOrder.moved(space.tabs, from: from, toSlot: slot)
            }
        }
    }

    // MARK: - Panes

    /// Splits the focused pane of the front tab. `before` puts the new pane to the left or above.
    func splitFocusedPane(axis: SplitAxis, before: Bool = false) {
        guard let ref = selection, let tab = selectedTab(in: ref), let target = focusedPane(in: tab) else { return }
        splitPane(machineID: ref.machineID, paneID: target, axis: axis, before: before)
    }

    /// Splits a pane and starts a terminal in the new half.
    func splitPane(machineID: String, paneID target: String, axis: SplitAxis, before: Bool = false) {
        guard let located = stores[machineID]?.document.location(ofPane: target) else { return }
        let space = located.space, tab = located.tab
        let pane = Pane()
        // A new terminal opens where the person is working now, not at the space's root folder.
        let cwd = terminal(machineID: machineID, paneID: target)?.currentDirectory ?? space.cwd
        stores[machineID]?.mutate { doc in
            doc.updateTab(space: space.id, tab: tab.id) { $0.root = $0.root.splitting(pane: target, axis: axis, newPane: pane, before: before) }
        }
        // The new pane must be seen, so a zoom ends here.
        zoomedPanes[tab.id] = nil
        state.focusedPanes[tab.id] = pane.id
        startTerminal(machineID: machineID, spaceID: space.id, tabID: tab.id, paneID: pane.id, cwd: cwd)
        focusCurrentTerminal()
    }

    /// Closes the focused pane of the front tab.
    func closeFocusedPane() {
        guard let ref = selection, let tab = selectedTab(in: ref), let pane = focusedPane(in: tab) else { return }
        closePaneAsking(machineID: ref.machineID, paneID: pane)
    }

    /// Closes a pane, and asks first when an agent is still running in it.
    func closePaneAsking(machineID: String, paneID pane: String) {
        let running = terminal(machineID: machineID, paneID: pane)
        let busy = running?.agentState == .working || running?.agentState == .blocked
        if settings.confirmCloseRunningTerminal, busy {
            confirm = ConfirmPrompt(
                title: "Close this terminal?",
                message: "An agent is still running in it. Closing the terminal stops the agent.",
                confirm: "Close"
            ) { [weak self] in self?.closePane(machineID: machineID, paneID: pane, killTerminal: true) }
        } else {
            closePane(machineID: machineID, paneID: pane, killTerminal: true)
        }
    }

    /// What a right-click on a pane offers. A nil entry is a line between groups.
    func paneActions(machineID: String, paneID: String) -> [PaneAction?] {
        guard let located = stores[machineID]?.document.location(ofPane: paneID) else { return [] }
        let zoomed = zoomedPane(in: located.tab) == paneID
        var actions: [PaneAction?] = [
            PaneAction(title: "Split Right", symbol: "rectangle.righthalf.inset.filled", key: "d") { [weak self] in self?.splitPane(machineID: machineID, paneID: paneID, axis: .horizontal) },
            PaneAction(title: "Split Left", symbol: "rectangle.lefthalf.inset.filled") { [weak self] in self?.splitPane(machineID: machineID, paneID: paneID, axis: .horizontal, before: true) },
            PaneAction(title: "Split Down", symbol: "rectangle.bottomhalf.inset.filled", key: "d", shift: true) { [weak self] in self?.splitPane(machineID: machineID, paneID: paneID, axis: .vertical) },
            PaneAction(title: "Split Up", symbol: "rectangle.tophalf.inset.filled") { [weak self] in self?.splitPane(machineID: machineID, paneID: paneID, axis: .vertical, before: true) },
        ]
        // The chat view only has something to show for an agent, so it is offered for one.
        let chat = isChat(machineID: machineID, paneID: paneID)
        if chat || terminal(machineID: machineID, paneID: paneID).flatMap({ claudeProcess(in: $0) }) != nil {
            actions.append(nil)
            actions.append(PaneAction(title: chat ? "Show Terminal" : "Show Chat", symbol: chat ? "terminal" : "bubble.left.and.bubble.right", key: "/") { [weak self] in
                self?.setChat(!chat, machineID: machineID, paneID: paneID)
            })
        }
        if located.tab.root.paneIDs.count > 1 {
            if !(actions.last.map { $0 == nil } ?? true) { actions.append(nil) }
            actions.append(PaneAction(title: zoomed ? "Show All Panes" : "Zoom", symbol: zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", key: "\r", shift: true) { [weak self] in
                self?.toggleZoom(machineID: machineID, paneID: paneID)
            })
        }
        actions.append(nil)
        actions.append(PaneAction(title: "Close Pane", symbol: "xmark", key: "w") { [weak self] in self?.closePaneAsking(machineID: machineID, paneID: paneID) })
        return actions
    }

    /// Removes a pane. The last pane of a tab closes the tab instead.
    func closePane(machineID: String, paneID: String, killTerminal: Bool) {
        guard let located = stores[machineID]?.document.location(ofPane: paneID) else { return }
        let ref = SpaceRef(machineID: machineID, spaceID: located.space.id)
        if located.tab.root.paneIDs.count == 1 {
            closeTab(located.tab.id, in: ref)
            return
        }
        if killTerminal { killTerminals(machineID: machineID, paneIDs: [paneID]) }
        stores[machineID]?.mutate { doc in
            doc.updateTab(space: located.space.id, tab: located.tab.id) { tab in
                if let next = tab.root.removing(pane: paneID) { tab.root = next }
            }
        }
        state.focusedPanes.removeValue(forKey: located.tab.id)
        focusCurrentTerminal()
    }

    /// Saves new divider positions after a drag.
    func setFractions(_ fractions: [Double], split splitID: String, tabID: String, in ref: SpaceRef) {
        stores[ref.machineID]?.mutate { doc in
            doc.updateTab(space: ref.spaceID, tab: tabID) { $0.root = $0.root.settingFractions(split: splitID, to: fractions) }
        }
    }

    /// Puts a terminal that is in no pane into a new tab of the front space.
    func adopt(terminal: CoreTerminal, machineID: String, into ref: SpaceRef) {
        guard ref.machineID == machineID, let session = sessions[machineID], let space = space(ref) else { return }
        let tab = LayoutTab(name: terminal.displayName)
        stores[machineID]?.mutate { $0.updateSpace(ref.spaceID) { $0.tabs.append(tab) } }
        let labels = LayoutStore.labels(space: space.id, tab: tab.id, pane: tab.root.paneIDs[0])
        Task {
            do { try await session.setLabels(terminal.address, labels.mapValues { Optional($0) }) } catch { self.report(error) }
        }
        selectTab(tab.id, in: ref)
    }

    /// Opens a terminal that is in no space, in the place a person would expect: the space
    /// for the folder the terminal is in, else the space in front, else a new space.
    func open(terminal: CoreTerminal, machineID: String) {
        let folder = terminal.currentDirectory ?? ""
        let spaces = stores[machineID]?.document.spaces ?? []
        // The space with the longest matching folder is the closest one to the terminal.
        let match = spaces
            .filter { !folder.isEmpty && (folder == $0.cwd || folder.hasPrefix($0.cwd.hasSuffix("/") ? $0.cwd : $0.cwd + "/")) }
            .max { $0.cwd.count < $1.cwd.count }
        if let match {
            let ref = SpaceRef(machineID: machineID, spaceID: match.id)
            select(ref)
            adopt(terminal: terminal, machineID: machineID, into: ref)
        } else if let ref = selection, ref.machineID == machineID {
            adopt(terminal: terminal, machineID: machineID, into: ref)
        } else {
            openInNewSpace(terminal: terminal, machineID: machineID)
        }
    }

    /// Makes a space for a terminal that is in no space, named after the terminal's folder,
    /// and puts the terminal in its first tab.
    func openInNewSpace(terminal: CoreTerminal, machineID: String) {
        guard let store = stores[machineID], let session = sessions[machineID] else { return }
        let folder = terminal.currentDirectory ?? "~"
        let name = (folder as NSString).lastPathComponent
        var space = Space(name: name.isEmpty || name == "~" ? terminal.displayName : name, project: "", cwd: folder)
        space.tabs[0].name = terminal.displayName
        let tab = space.tabs[0]
        store.mutate { $0.spaces.append(space) }
        let labels = LayoutStore.labels(space: space.id, tab: tab.id, pane: tab.root.paneIDs[0])
        Task {
            do { try await session.setLabels(terminal.address, labels.mapValues { Optional($0) }) } catch { self.report(error) }
        }
        select(SpaceRef(machineID: machineID, spaceID: space.id))
    }

    /// Opens a link from a terminal or a chat in the person's default browser.
    func openLink(_ url: URL) {
        #if DEBUG
        // A test reads the link from here, so that it does not open pages in the person's browser.
        if ProcessInfo.processInfo.environment["HERDR_PLUS_DEBUG_BRIDGE"] != nil {
            lastOpenedLink = url
            return
        }
        #endif
        NSWorkspace.shared.open(url)
    }

    /// Ends a terminal that is in no pane.
    func kill(terminal: CoreTerminal, machineID: String) {
        Task { try? await sessions[machineID]?.killTerminal(terminal.address) }
    }

    // MARK: - Worktrees

    /// Creates a git worktree for a space and shows it as a child space.
    func createWorktree(parent ref: SpaceRef, branch: String, base: String?) async throws {
        guard let session = sessions[ref.machineID], let parent = space(ref) else { return }
        let service = WorktreeService(session: session)
        guard let root = await service.repoRoot(for: parent.cwd) else {
            throw WorktreeError("“\(parent.cwd)” is not inside a git repository.")
        }
        let made = try await service.create(repoRoot: root, branch: branch, base: base)
        createSpace(
            machineID: ref.machineID, name: branch, project: parent.project, cwd: made.path,
            // A worktree made from a worktree is shown beside it, under the same main space.
            parentID: parent.parentID ?? parent.id,
            worktree: WorktreeInfo(repoRoot: made.repoRoot, branch: made.branch, path: made.path)
        )
    }

    /// Asks before removing a worktree, warning when it has changes that would be lost.
    func confirmRemoveWorktree(_ ref: SpaceRef) {
        guard let session = sessions[ref.machineID], let space = space(ref), let info = space.worktree else { return }
        Task {
            let dirty = await WorktreeService(session: session).hasUncommittedChanges(path: info.path)
            self.confirm = ConfirmPrompt(
                title: "Remove worktree “\(space.name)”?",
                message: dirty
                    ? "This worktree has uncommitted changes. They will be lost. The branch “\(info.branch)” is kept."
                    : "The checkout folder is deleted. The branch “\(info.branch)” is kept.",
                confirm: dirty ? "Remove and Discard Changes" : "Remove"
            ) { [weak self] in self?.removeWorktree(ref, force: dirty) }
        }
    }

    /// Removes a worktree's checkout and its space.
    private func removeWorktree(_ ref: SpaceRef, force: Bool) {
        guard let session = sessions[ref.machineID], let space = space(ref), let info = space.worktree else { return }
        Task {
            // Terminals inside the folder must end first, or the folder cannot be removed cleanly.
            for pane in space.paneIDs {
                if let t = self.terminal(machineID: ref.machineID, paneID: pane) { try? await session.killTerminal(t.address) }
            }
            do {
                try await WorktreeService(session: session).remove(repoRoot: info.repoRoot, path: info.path, force: force)
                self.stores[ref.machineID]?.mutate { $0.spaces.removeAll { $0.id == ref.spaceID } }
                if self.selection == nil, let parentID = space.parentID {
                    self.select(SpaceRef(machineID: ref.machineID, spaceID: parentID))
                }
            } catch {
                self.report(error)
            }
        }
    }

    // MARK: - Machines

    /// Adds a machine and starts connecting to it.
    func addMachine(name: String, sshHost: String?, session: String? = nil) {
        let machine = MachineConfig(name: name, sshHost: sshHost, session: session)
        machines.append(machine)
        config.save(machines)
        connect(machine)
    }

    /// The git state of a space's folder, or nil when the folder is not in a git checkout.
    func gitStatus(_ ref: SpaceRef) -> GitStatus? {
        guard let space = space(ref) else { return nil }
        return git["\(ref.machineID)|\(space.cwd)"]
    }

    /// What runs in front in every terminal. It changes when a command starts or ends,
    /// which is when a checkout is most likely to have changed.
    var foregroundSignature: [String] {
        machines.flatMap { machine in
            (sessions[machine.id]?.terminals ?? [:]).map { "\(machine.id)/\($0.key):\($0.value.foreground?.pid ?? 0)" }
        }.sorted()
    }

    /// Reads the git state of every space again, one question per connected machine. A
    /// machine that is offline keeps what was last known about it.
    func refreshGit() async {
        for machine in machines {
            guard let session = sessions[machine.id], session.phase == .connected else { continue }
            let folders = Array(Set((stores[machine.id]?.document.spaces ?? []).map(\.cwd).filter { !$0.isEmpty })).sorted()
            guard let found = await GitProbe.read(folders: folders, session: session) else { continue }
            var next = git.filter { !$0.key.hasPrefix(machine.id + "|") }
            for (folder, status) in found { next["\(machine.id)|\(folder)"] = status }
            if next != git { git = next }
        }
    }

    /// The machines whose Herdr Core is older than the newest one.
    var outdatedMachines: [MachineConfig] {
        machines.filter { cores.isOutdated(sessions[$0.id]) }
    }

    /// Renames a machine. Only the name shown here changes.
    func renameMachine(_ id: String, to name: String) {
        guard let i = machines.firstIndex(where: { $0.id == id }) else { return }
        machines[i].name = name
        config.save(machines)
    }

    /// Sets what the other machines give `ssh` to reach a machine. Empty text goes back to
    /// the address this Mac uses.
    func setLinkAddress(_ id: String, to address: String) {
        guard let i = machines.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = address.trimmingCharacters(in: .whitespaces)
        machines[i].linkAddress = trimmed.isEmpty ? nil : trimmed
        config.save(machines)
        links.schedule(self)
    }

    /// Forgets a machine. Its terminals keep running there.
    func removeMachine(_ id: String) {
        // The machine's own list is cleaned before its connection ends; the other
        // machines drop it at the next check.
        if let machine = machines.first(where: { $0.id == id }), let session = sessions[id] {
            Task { await links.unlink(machine, session: session); session.stop(); links.schedule(self) }
        }
        sessions.removeValue(forKey: id)
        stores.removeValue(forKey: id)
        cancellables.removeValue(forKey: id)
        for (key, controller) in terminalControllers where controller.machineID == id {
            controller.shutdown()
            terminalControllers.removeValue(forKey: key)
        }
        machines.removeAll { $0.id == id }
        config.save(machines)
    }

    // MARK: - Inbox

    /// One row of the inbox.
    struct InboxItem: Identifiable {
        var machineID: String
        var machineName: String
        var terminal: CoreTerminal
        var state: AgentState
        var unseen: Bool
        var location: String

        var id: String { "\(machineID)/\(terminal.address)" }
        /// True when the agent waits for the person: blocked, failed, or finished and not yet looked at.
        var needsYou: Bool { state == .blocked || state == .error || (state == .done && unseen) }
    }

    /// Every terminal that reports a status, most urgent first.
    var inbox: [InboxItem] {
        var items: [InboxItem] = []
        for machine in machines {
            guard let session = sessions[machine.id], let store = stores[machine.id] else { continue }
            for terminal in session.terminals.values where terminal.isLive {
                guard let state = terminal.agentState, state != .other else { continue }
                var location = "Unsorted"
                // A terminal in no space has no tab to go to, so it could never become seen.
                var placed = false
                if let pane = terminal.labels?[LayoutLabels.pane], let found = store.document.location(ofPane: pane) {
                    location = found.space.project.isEmpty ? found.space.name : "\(found.space.project) › \(found.space.name)"
                    placed = true
                }
                items.append(InboxItem(
                    machineID: machine.id, machineName: machine.name, terminal: terminal, state: state,
                    unseen: placed && isUnseen(machineID: machine.id, terminal: terminal), location: location
                ))
            }
        }
        return items.sorted {
            // The agents that wait for the person come first, so the badge's count is easy to find.
            if $0.needsYou != $1.needsYou { return $0.needsYou }
            if $0.state.urgency != $1.state.urgency { return $0.state.urgency < $1.state.urgency }
            return ($0.terminal.statusMs ?? 0) > ($1.terminal.statusMs ?? 0)
        }
    }

    /// How many agents are waiting for the person: blocked, failed, or finished and not yet looked at.
    var needsYouCount: Int {
        inbox.filter(\.needsYou).count
    }

    // MARK: - Helpers

    /// Shows an error to the person in plain words.
    func report(_ error: Error) {
        if let rpc = error as? RPCError {
            errorMessage = rpc.description
        } else {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    /// Saves window state shortly after it changes, so a burst of changes is one write.
    private func scheduleStateSave() {
        stateSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.config.save(self.state)
        }
        stateSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Writes state now and waits for layout saves, for when the app is about to quit.
    func flush() async {
        stateSave?.cancel()
        config.save(state)
        for store in stores.values { await store.flush() }
    }
}
