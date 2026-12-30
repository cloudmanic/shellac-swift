//
// MobileModel.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Combine
import ShellacKit
import ShellacSSH
import Network
import SwiftUI
import UIKit

/// A sheet the app can show over its main screen.
enum MobileSheet: Identifiable, Equatable {
    case settings
    case agents
    case usage
    case newSpace(project: String?)
    case addMachine
    case machine(String)
    case git(SpaceRef)
    case files(SpaceRef)

    var id: String {
        switch self {
        case .settings: return "settings"
        case .agents: return "agents"
        case .usage: return "usage"
        case .newSpace: return "newSpace"
        case .addMachine: return "addMachine"
        case .machine(let id): return "machine-\(id)"
        case .git(let ref): return "git-\(ref.machineID)-\(ref.spaceID)"
        case .files(let ref): return "files-\(ref.machineID)-\(ref.spaceID)"
        }
    }
}

/// A picture from a terminal, shown over the whole screen.
struct ShownPicture: Identifiable {
    let id = UUID()
    var image: UIImage
}

/// A question the person must answer before something that cannot be undone.
struct MobileConfirm: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirm: String
    var action: () -> Void
}

/// A one-field question, such as "rename this tab".
struct MobilePrompt: Identifiable {
    let id = UUID()
    var title: String
    var value: String
    var action: (String) -> Void
}

/// An agent in the Agents list.
struct AgentEntry: Identifiable {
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

/// Why a chat message could not be sent.
enum ChatSendError: LocalizedError {
    case agentIsAsking
    case terminalNotReady
    case lineDown(machine: String)

    var errorDescription: String? {
        switch self {
        case .agentIsAsking: return "The agent is waiting for an answer. Answer it in the terminal first."
        case .terminalNotReady: return "The terminal is not connected yet. Try again in a moment."
        case .lineDown(let machine): return "The connection to \(machine) is down. Shellac is reconnecting. Send it again when it is back."
        }
    }
}

/// The state of the iPhone and iPad app: the machines, their connections and layouts, and
/// what the person is looking at. Every view reads from here.
@MainActor
final class MobileModel: ObservableObject {
    let config: ConfigStore
    /// The identity each machine showed the first time.
    let hostKeys: KnownHosts

    @Published var settings: AppSettings { didSet { config.save(settings); applyTheme() } }
    @Published private(set) var machines: [MachineConfig]
    @Published var state: LocalState { didSet { scheduleStateSave() } }
    @Published private(set) var theme: Theme = .dark
    /// Which columns a wide screen shows. The spaces list starts in view.
    @Published var columns: NavigationSplitViewVisibility = .all
    @Published var sheet: MobileSheet?
    @Published var confirm: MobileConfirm?
    @Published var prompt: MobilePrompt?
    @Published var errorMessage: String?
    /// The terminal picture shown over the whole screen, if any.
    @Published var picture: ShownPicture?
    /// The git state of each space's folder, keyed by `machineID|folder`.
    @Published var git: [String: GitStatus] = [:]
    /// The changes and the history of the space whose git sheet is open.
    let gitPanel = GitPanel()
    /// The file tree and the open file of the space whose files sheet is open.
    let files = FilePanel()
    /// The Claude accounts on the machines, and how much of each plan limit is used.
    let usage: AgentUsageStore
    /// Installs and updates the Shellac skill on the machines.
    let skills = SkillManager()
    /// The machines that get Herdr Core installed right now.
    @Published private(set) var installingCore: Set<String> = []
    /// The pane that fills its tab for now, by tab id. It is not saved: a zoom is a way to
    /// look closer for a moment.
    @Published var zoomedPanes: [String: String] = [:]
    /// The one-time work to let the app's key into a machine, for the machines where it runs
    /// or ran in this session.
    @Published private(set) var setups: [String: MachineSetup] = [:]
    /// What the person's devices share, or nil when this run does not share.
    private var cloud: CloudStore?
    /// True when the device has had no network for more than a moment.
    @Published private(set) var offline = false
    /// The machines whose line dropped more than a moment ago and that the app tries to get back.
    @Published private(set) var reconnecting: Set<String> = []
    /// The machines whose attempts have failed for more than a moment. A machine stays here
    /// through each new attempt until one succeeds, so the list does not blink with every try.
    @Published private(set) var unreachable: Set<String> = []
    /// When the network went away, or nil while there is one.
    private var offlineSince: Date?
    /// When each machine's line dropped, for the machines that are still trying to get it back.
    private var droppedAt: [String: Date] = [:]
    /// When each machine's attempts started to fail, for the machines not connected since.
    private var failingSince: [String: Date] = [:]
    /// How long a problem must last before the banner shows it. A line that comes back at
    /// once, as after the app returns to the screen, does not flash a banner.
    private static let bannerDelay: TimeInterval = 2

    private var sessions: [String: MachineSession] = [:]
    private var stores: [String: LayoutStore] = [:]
    private var cancellables: [String: Set<AnyCancellable>] = [:]
    private var terminals: [String: PaneTerminal] = [:]
    /// The web view of each browser pane, kept while its pane exists so a page is not
    /// loaded again each time it shows.
    private var webControllers: [String: WebPaneController] = [:]
    private var chatFeeds: [String: ChatFeed] = [:]
    private var chatComposers: [String: ChatComposer] = [:]
    /// The machines where an install of Core was tried in this run, so it is tried once.
    private var triedInstall: Set<String> = []
    private var stateSave: DispatchWorkItem?
    private var systemIsDark = true
    private let pathMonitor = NWPathMonitor()
    private var lastPathSignature = ""
    private var leftAt: Date?

    /// The line a machine needs in `~/.ssh/authorized_keys` to allow the app, or nil when
    /// no key was made yet.
    var publicKeyLine: String? { AppKeys.publicKeyLine(paths: config.paths) }

    /// Loads what was saved on this device.
    init() {
        config = ConfigStore()
        let firstRun = !FileManager.default.fileExists(atPath: config.paths.config.appendingPathComponent("settings.json").path)
        var loaded = config.loadSettings()
        // A phone is narrow, so its terminal starts with smaller text than a Mac's.
        if firstRun { loaded.terminalFontSize = UIDevice.current.userInterfaceIdiom == .phone ? 11 : 13 }
        settings = loaded
        machines = config.loadMachines().filter { !$0.isLocal }
        state = config.loadState()
        hostKeys = KnownHosts(url: config.paths.config.appendingPathComponent("known-hosts.json"))
        usage = AgentUsageStore(cache: config.paths.cache)
        if firstRun { config.save(loaded) }
        applyTheme()
    }

    // MARK: - Lifecycle

    /// Connects every machine and starts listening for network changes.
    func start() {
        skills.session = { [weak self] in self?.sessions[$0] }
        skills.declined = { [weak self] in self?.state.declinedSkills[$0] }
        skills.decline = { [weak self] in self?.state.declinedSkills[$0] = $1 }
        cloud = CloudStore()
        cloud?.onChange = { [weak self] in self?.syncMachines(); self?.syncProjects() }
        syncMachines()
        syncProjects()
        for machine in machines where sessions[machine.id] == nil { connect(machine) }
        usage.source = { [weak self] in (self?.machines ?? [], self?.sessions ?? [:]) }
        usage.start()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let signature = "\(path.status)-\(path.availableInterfaces.map(\.name).joined(separator: ","))"
            Task { @MainActor in self?.networkChanged(signature: signature, usable: path.status == .satisfied) }
        }
        pathMonitor.start(queue: DispatchQueue(label: "shellac.network"))
    }

    /// Reacts to a network change: waiting machines retry now, connected ones are checked.
    /// When the network goes away, the lines are checked at once, because a line does not
    /// close by itself when the network under it is gone.
    private func networkChanged(signature: String, usable: Bool) {
        guard signature != lastPathSignature else { return }
        lastPathSignature = signature
        if usable {
            offlineSince = nil
            checkConnections(force: false)
        } else {
            if offlineSince == nil { offlineSince = Date() }
            sessions.values.forEach { $0.probe() }
        }
        linesChanged()
    }

    /// Works out what the connection banner and the spaces list show. A problem shows only
    /// once it has lasted `bannerDelay`, and goes away as soon as it is over.
    private func linesChanged() {
        let now = Date()
        var dropped: [String: Date] = [:]
        for machine in machines {
            guard let session = sessions[machine.id], Self.isReconnecting(session) else { continue }
            dropped[machine.id] = droppedAt[machine.id] ?? now
        }
        droppedAt = dropped
        let shown = Set(dropped.filter { now.timeIntervalSince($0.value) >= Self.bannerDelay }.keys)
        if shown != reconnecting { reconnecting = shown }
        var failing: [String: Date] = [:]
        for machine in machines {
            switch sessions[machine.id]?.phase ?? .idle {
            case .waiting: failing[machine.id] = failingSince[machine.id] ?? now
            // A new attempt does not end the trouble; only a connection does.
            case .connecting: failing[machine.id] = failingSince[machine.id]
            default: break
            }
        }
        failingSince = failing
        let down = Set(failing.filter { now.timeIntervalSince($0.value) >= Self.bannerDelay }.keys)
        if down != unreachable { unreachable = down }
        let showsOffline = offlineSince.map { now.timeIntervalSince($0) >= Self.bannerDelay } ?? false
        if showsOffline != offline { offline = showsOffline }
        // A problem that has not lasted long enough yet is looked at again when it has.
        if shown.count < dropped.count || down.count < failing.count || (offlineSince != nil && !showsOffline) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.bannerDelay) { [weak self] in self?.linesChanged() }
        }
    }

    /// True when a machine was connected in this run, lost its line, and is trying to get it
    /// back. A machine that was never reached, or that needs the person to fix something,
    /// shows in the machine list instead.
    private static func isReconnecting(_ session: MachineSession) -> Bool {
        guard session.epoch > 0 else { return false }
        switch session.phase {
        case .connecting, .waiting(.unreachable, _), .waiting(.other, _): return true
        default: return false
        }
    }

    #if DEBUG
    /// Acts as if the network went away or came back, so a test can see the banner.
    func debugNetwork(usable: Bool) {
        networkChanged(signature: usable ? "debug-up" : "debug-down", usable: usable)
    }
    #endif

    /// Tries the machines in the banner again now, instead of waiting for the next attempt.
    func retryLines() {
        for id in reconnecting { sessions[id]?.reconnectNow() }
    }

    /// Tries one machine again now, instead of waiting for the next attempt.
    func retry(_ machineID: String) {
        sessions[machineID]?.reconnectNow()
    }

    /// Notes when the app leaves the screen. iOS stops a hidden app after a short time, and
    /// its connections with it.
    func wentToBackground() {
        leftAt = Date()
        terminals.values.forEach { $0.suspend() }
        Task { await flush() }
    }

    /// Brings the connections back when the app returns to the screen.
    func becameActive() {
        let away = leftAt.map { Date().timeIntervalSince($0) } ?? 0
        leftAt = nil
        // After a long time away the lines are dead but may not have noticed, so all are redialed.
        syncMachines()
        syncProjects()
        checkConnections(force: away > 20)
        terminals.values.forEach { $0.resume() }
        Task { await refreshGit() }
    }

    /// Retries the machines that wait, and checks or redials the ones that are connected.
    private func checkConnections(force: Bool) {
        for session in sessions.values {
            if session.phase == .connected {
                if force { session.forceReconnect() } else { session.probe() }
            } else {
                session.reconnectNow()
            }
        }
    }

    /// Creates the session and layout store for a machine and starts connecting.
    private func connect(_ machine: MachineConfig) {
        guard !machine.isLocal else { return }
        // The carrier is built from the machine and the keys as they are at each attempt: a
        // key made on another device can arrive from iCloud after the app started.
        let session = MachineSession(id: machine.id) { [weak self] in
            guard let self, let machine = self.machine(machine.id), let login = self.login(for: machine) else {
                throw ConnectFailureError(.other("This machine has no address and account yet."))
            }
            return SSHTransport(login: login, command: CoreCommand.connectLine(session: machine.session), hostKeys: self.hostKeys)
        }
        let store = LayoutStore(session: session)
        if let saved = savedLayout(machine.id) { store.restore(saved) }
        sessions[machine.id] = session
        stores[machine.id] = store

        var bag = Set<AnyCancellable>()
        // Views observe only this model, so changes inside sessions and stores are forwarded.
        session.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        session.$terminals.combineLatest(session.$epoch, store.$document)
            .debounce(for: .milliseconds(30), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncTerminals(machineID: machine.id) }
            .store(in: &bag)
        // A machine with no Herdr Core gets it installed without a question.
        session.$phase.removeDuplicates()
            .sink { [weak self] phase in
                guard let self, case .waiting(.coreMissing, _) = phase else { return }
                self.installCore(on: machine.id)
            }.store(in: &bag)
        // The branch line of a space is read when its folder first shows up in the layout.
        store.$document.map { $0.spaces.map(\.cwd) }.removeDuplicates()
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { @MainActor in await self?.refreshGit() } }
            .store(in: &bag)
        // A machine that refuses the app's key needs the person's password once. The steps
        // are noted for the person to read.
        session.$phase.removeDuplicates()
            .sink { [weak self] phase in
                guard let self else { return }
                switch phase {
                case .waiting(.needsLogin(let text), _): self.keyRefused(machine.id, reason: text)
                case .connected:
                    self.setupConnected(machine.id)
                    Task { await self.skills.check(machine.id) }
                default: break
                }
            }.store(in: &bag)
        // The banner reads the session's phase, which holds the new value only after this
        // change has been sent, so it is worked out on the next turn of the main queue.
        session.$phase.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.linesChanged() }
            .store(in: &bag)
        session.notices.sink { [weak self] notice in
            Task { @MainActor in self?.handle(notice, machineID: machine.id) }
        }.store(in: &bag)
        // Each copy read from Core is kept, so the spaces still show after a restart that
        // cannot reach the machine.
        store.$document.dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self, weak store] document in
                guard let self, let store, store.loaded else { return }
                self.saveLayout(document, machineID: machine.id)
            }.store(in: &bag)
        cancellables[machine.id] = bag
        session.start()
    }

    /// Where this device keeps the last copy of a machine's layout.
    private func layoutURL(_ machineID: String) -> URL {
        config.paths.cache.appendingPathComponent("layouts").appendingPathComponent("\(machineID).json")
    }

    /// The copy of a machine's layout kept on this device, or nil when there is none.
    private func savedLayout(_ machineID: String) -> LayoutDocument? {
        guard let data = try? Data(contentsOf: layoutURL(machineID)) else { return nil }
        return try? JSONDecoder().decode(LayoutDocument.self, from: data)
    }

    /// Keeps a copy of a machine's layout on this device.
    private func saveLayout(_ document: LayoutDocument, machineID: String) {
        let url = layoutURL(machineID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(document) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// How the app signs in to a machine: with its keys, or once with a password.
    private func login(for machine: MachineConfig, password: String? = nil) -> SSHLogin? {
        guard let endpoint = machine.endpoint else { return nil }
        let keys = password == nil ? AppKeys.all(paths: config.paths) : []
        return SSHLogin(host: endpoint.host, port: endpoint.port, user: endpoint.user, identities: keys, password: password)
    }

    /// Ends a machine's connection and forgets what was built for it.
    private func disconnect(_ machineID: String) {
        sessions[machineID]?.stop()
        sessions[machineID] = nil
        stores[machineID] = nil
        cancellables[machineID] = nil
        skills.forget(machineID)
        for (key, terminal) in terminals where terminal.machineID == machineID {
            terminal.shutdown()
            terminals[key] = nil
        }
        chatFeeds = chatFeeds.filter { !$0.key.hasPrefix(machineID + "/") }
        chatComposers = chatComposers.filter { !$0.key.hasPrefix(machineID + "/") }
        linesChanged()
    }

    /// Reacts to things a machine reports: a shell the person exited closes its pane, as any
    /// terminal app would.
    private func handle(_ notice: SessionNotice, machineID: String) {
        guard case .terminalFinished(let terminal, let reason) = notice, reason == "exited",
              let paneID = terminal.labels?[LayoutLabels.pane] else { return }
        closePane(machineID: machineID, paneID: paneID, killTerminal: false)
    }

    /// Installs Herdr Core on a machine that has none, with Herdr's own install line, then
    /// connects again. It is tried once per run, so a machine that cannot be installed on does
    /// not loop.
    private func installCore(on machineID: String) {
        guard let machine = machine(machineID), let login = login(for: machine), !triedInstall.contains(machineID) else { return }
        triedInstall.insert(machineID)
        installingCore.insert(machineID)
        Task {
            _ = await SSHCommand.run(CoreInstaller.installLine, login: login, hostKeys: hostKeys, timeout: 300)
            installingCore.remove(machineID)
            sessions[machineID]?.reconnectNow()
        }
    }

    // MARK: - Theme

    /// Tells the model what the system looks like now, so the "System" theme can follow it.
    func systemAppearance(isDark: Bool) {
        guard isDark != systemIsDark else { return }
        systemIsDark = isDark
        applyTheme()
    }

    /// Picks the theme for the current setting and system appearance, at sizes made for touch
    /// and for the text size the person chose in the system's settings.
    func applyTheme() {
        let mode = ThemeMode(rawValue: settings.themeMode) ?? .system
        var next = mode.resolve(systemIsDark: systemIsDark)
        next.metrics = .touch
        next.metrics.uiFontSize = Double(UIFontMetrics(forTextStyle: .body).scaledValue(for: 16))
        guard next != theme else { return }
        theme = next
        terminals.values.forEach { $0.applyAppearance() }
    }

    /// The color scheme to force on the app, or nil to follow the system.
    var forcedScheme: ColorScheme? {
        switch ThemeMode(rawValue: settings.themeMode) ?? .system {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Applies a change of the terminal's text size.
    func terminalFontChanged() {
        terminals.values.forEach { $0.applyAppearance() }
    }

    // MARK: - Lookups

    /// The session for a machine.
    func session(_ machineID: String) -> MachineSession? { sessions[machineID] }
    /// The layout store for a machine.
    func store(_ machineID: String) -> LayoutStore? { stores[machineID] }
    /// The saved description of a machine.
    func machine(_ machineID: String) -> MachineConfig? { machines.first { $0.id == machineID } }

    /// The list's tree: projects, their spaces from every machine, and nested worktrees.
    var projects: [ProjectEntry] {
        ProjectTree.build(
            machines: machines.map { ($0.id, $0.name, stores[$0.id]?.document.spaces ?? []) },
            order: state.projectOrder,
            extraProjects: state.emptyProjects
        )
    }

    /// Every project name, for pickers.
    var projectNames: [String] {
        projects.map(\.name).filter { $0 != ProjectTree.unnamedProject }
    }

    /// The space that shows now.
    var selection: SpaceRef? {
        get {
            guard let machineID = state.selectedMachineID, let spaceID = state.selectedSpaceID else { return nil }
            return SpaceRef(machineID: machineID, spaceID: spaceID)
        }
        set {
            guard newValue != selection else { return }
            state.selectedMachineID = newValue?.machineID
            state.selectedSpaceID = newValue?.spaceID
        }
    }

    /// A space's saved description.
    func space(_ ref: SpaceRef) -> Space? { stores[ref.machineID]?.document.space(ref.spaceID) }

    /// The front tab of a space: the one last chosen, or the first.
    func selectedTab(in ref: SpaceRef) -> LayoutTab? {
        guard let space = space(ref) else { return nil }
        let chosen = state.selectedTabs["\(ref.machineID)/\(ref.spaceID)"]
        return space.tabs.first { $0.id == chosen } ?? space.tabs.first
    }

    /// The pane of a tab the person works in: the one last chosen, or the first.
    func focusedPane(in tab: LayoutTab) -> String? {
        let panes = tab.root.paneIDs
        if let chosen = state.focusedPanes[tab.id], panes.contains(chosen) { return chosen }
        return panes.first
    }

    /// The pane that fills the tab, if one is zoomed. A zoom holds only while its pane is the
    /// one the person works in, and the tab has other panes to hide.
    func zoomedPane(in tab: LayoutTab) -> String? {
        guard let zoomed = zoomedPanes[tab.id], tab.root.paneIDs.count > 1, focusedPane(in: tab) == zoomed else { return nil }
        return zoomed
    }

    /// True when a wide screen shows the spaces list beside the space.
    var sidebarShown: Bool { columns != .detailOnly }

    /// Shows or hides the spaces list on a wide screen.
    func toggleSidebar() {
        columns = sidebarShown ? .detailOnly : .all
    }

    /// Makes a pane fill its tab, or puts all the panes back.
    func toggleZoom(_ paneID: String, in tab: LayoutTab) {
        if zoomedPane(in: tab) == paneID {
            zoomedPanes[tab.id] = nil
        } else {
            state.focusedPanes[tab.id] = paneID
            zoomedPanes[tab.id] = paneID
        }
    }

    /// The live terminal shown in a pane.
    func terminal(machineID: String, paneID: String) -> CoreTerminal? {
        stores[machineID]?.terminal(forPane: paneID)
    }

    /// What an agent gives `hc` to reach a pane's terminal, such as `stowe/t7`. The machine
    /// part is the name the Mac app links the machine under in every Core's list, so the
    /// address works from any linked machine. Nil when the pane has no terminal.
    func paneAddress(machineID: String, paneID: String) -> String? {
        guard let machine = machine(machineID), let terminal = terminal(machineID: machineID, paneID: paneID) else { return nil }
        return "\(MachineLinks.name(for: machine.name))/\(terminal.address)"
    }

    /// Puts a pane's address on the clipboard, to paste into another agent's chat.
    func copyPaneAddress(machineID: String, paneID: String) {
        guard let address = paneAddress(machineID: machineID, paneID: paneID) else { return }
        UIPasteboard.general.string = address
    }

    /// The most urgent agent state among a set of panes, for a tab or space mark.
    func aggregateState(machineID: String, paneIDs: [String]) -> AgentState? {
        paneIDs.compactMap { terminal(machineID: machineID, paneID: $0)?.agentState }
            .filter { $0 != .other }
            .min { $0.urgency < $1.urgency }
    }

    /// True when a space has an agent that finished a turn the person has not looked at.
    func hasUnseen(_ ref: SpaceRef) -> Bool {
        guard let space = space(ref) else { return false }
        return space.paneIDs.contains { pane in
            terminal(machineID: ref.machineID, paneID: pane).map { isUnseen(machineID: ref.machineID, terminal: $0) } ?? false
        }
    }

    // MARK: - Selection

    /// Brings a tab to the front.
    func selectTab(_ tabID: String, in ref: SpaceRef) {
        state.selectedTabs["\(ref.machineID)/\(ref.spaceID)"] = tabID
    }

    /// Notes the pane the person works in, and that they have seen its agent.
    func paneFocused(machineID: String, paneID: String) {
        guard let located = stores[machineID]?.document.location(ofPane: paneID) else { return }
        if state.focusedPanes[located.tab.id] != paneID { state.focusedPanes[located.tab.id] = paneID }
        markSeen(machineID: machineID, paneID: paneID)
    }

    /// Goes to the space, tab and pane of a terminal.
    func reveal(machineID: String, address: String) {
        guard let terminal = sessions[machineID]?.terminals[address],
              let paneID = terminal.labels?[LayoutLabels.pane],
              let located = stores[machineID]?.document.location(ofPane: paneID) else { return }
        state.selectedTabs["\(machineID)/\(located.space.id)"] = located.tab.id
        state.focusedPanes[located.tab.id] = paneID
        selection = SpaceRef(machineID: machineID, spaceID: located.space.id)
        sheet = nil
    }

    /// Shows a picture from a terminal over the whole screen. The keyboard goes away first,
    /// so it does not cover the picture.
    /// Returns the shown picture's id, for `replacePicture`.
    @discardableResult
    func showPicture(_ image: UIImage) -> UUID {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let shown = ShownPicture(image: image)
        picture = shown
        return shown.id
    }

    /// Puts a larger copy in place of a shown picture. Does nothing when the person closed it.
    func replacePicture(_ id: UUID, with image: UIImage) {
        if picture?.id == id { picture?.image = image }
    }

    // MARK: - Seen tracking

    /// The key a terminal's last seen turn is saved under.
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

    // MARK: - Terminals

    /// The controller that owns a pane's terminal view. One is kept per pane while the pane
    /// exists, so a change of tab keeps the scrollback.
    func paneTerminal(machineID: String, paneID: String) -> PaneTerminal {
        let key = "\(machineID)/\(paneID)"
        if let existing = terminals[key] { return existing }
        let made = PaneTerminal(model: self, machineID: machineID, paneID: paneID)
        terminals[key] = made
        return made
    }

    /// Attaches and detaches terminal views as terminals come and go, and drops what was kept
    /// for panes that no longer exist.
    private func syncTerminals(machineID: String) {
        let live = stores[machineID]?.document.allPaneIDs ?? []
        for (key, terminal) in terminals where terminal.machineID == machineID {
            if live.contains(terminal.paneID) {
                terminal.sync()
            } else {
                terminal.shutdown()
                terminals[key] = nil
                chatFeeds[key] = nil
                chatComposers[key] = nil
            }
        }
        syncWebControllers(machineID: machineID)
    }

    // MARK: - Browser panes

    /// The web page a pane shows, or nil when the pane is a terminal.
    func web(machineID: String, paneID: String) -> BrowserPage? {
        stores[machineID]?.document.web(pane: paneID)
    }

    /// The controller that owns a browser pane's web view, made on first use.
    func webController(machineID: String, paneID: String) -> WebPaneController {
        let key = "\(machineID)/\(paneID)"
        if let existing = webControllers[key] { return existing }
        let made = WebPaneController(machineID: machineID, paneID: paneID, store: stores[machineID])
        webControllers[key] = made
        // Views ask for a controller while they draw, and the first page must not start
        // loading in the middle of that.
        DispatchQueue.main.async { [weak self] in
            if let page = self?.web(machineID: machineID, paneID: paneID) { made.follow(page) }
        }
        return made
    }

    /// Opens each browser pane's address after the layout changed, perhaps on another
    /// device, and lets go of the web views whose pane is gone or is a terminal again.
    private func syncWebControllers(machineID: String) {
        guard let store = stores[machineID], store.loaded else { return }
        for (key, browser) in webControllers where browser.machineID == machineID {
            if let page = store.document.web(pane: browser.paneID) {
                browser.follow(page)
            } else {
                browser.shutdown()
                webControllers.removeValue(forKey: key)
            }
        }
    }

    /// Adds a tab with an empty browser to a space and brings it to the front, with the
    /// keyboard in its address field.
    func addBrowserTab(to ref: SpaceRef) {
        guard space(ref) != nil else { return }
        let tab = LayoutTab.browser()
        stores[ref.machineID]?.mutate { $0.updateSpace(ref.spaceID) { $0.tabs.append(tab) } }
        webController(machineID: ref.machineID, paneID: tab.root.paneIDs[0]).wantsAddressField = true
        selectTab(tab.id, in: ref)
    }

    /// Shows a browser pane with or without its toolbar. The choice is saved in the layout,
    /// so every device shows the page the same way.
    func setChromeless(_ on: Bool, machineID: String, paneID: String) {
        stores[machineID]?.mutate { $0.updateWeb(pane: paneID) { $0.chromeless = on ? true : nil } }
    }

    /// Loads a browser pane's page again.
    func reloadPage(machineID: String, paneID: String) {
        webController(machineID: machineID, paneID: paneID).reload()
    }

    /// Starts a shell for a pane, in a folder, labelled so it shows in that pane.
    func startTerminal(machineID: String, spaceID: String, tabID: String, paneID: String, cwd: String?) {
        guard let session = sessions[machineID] else { return }
        let size = paneTerminal(machineID: machineID, paneID: paneID).gridSize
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

    // MARK: - Chat

    /// True when a pane shows the chat view and not the terminal. It is saved with the
    /// layout, so every device shows the pane the same way.
    func isChat(machineID: String, paneID: String) -> Bool {
        stores[machineID]?.document.isChat(pane: paneID) ?? false
    }

    /// Shows a pane as chat or as terminal.
    func setChat(_ on: Bool, machineID: String, paneID: String) {
        guard isChat(machineID: machineID, paneID: paneID) != on else { return }
        stores[machineID]?.mutate { $0.setChat(pane: paneID, to: on) }
    }

    /// The process id of the Claude Code that runs in a terminal, or nil when something else runs there.
    func claudeProcess(in terminal: CoreTerminal) -> Int? {
        guard let foreground = terminal.foreground else { return nil }
        let program = (foreground.argv.first.map { ($0 as NSString).lastPathComponent }) ?? ""
        return program == "claude" || terminal.status?.app == "claude-code" ? foreground.pid : nil
    }

    /// The shell that waits for a command in a terminal, or nil when another program runs there.
    func shell(in terminal: CoreTerminal) -> String? {
        claudeProcess(in: terminal) == nil ? terminal.foreground?.shell : nil
    }

    /// The conversation reader for a pane. One is kept per pane so the chat is there at once
    /// when the person comes back to it.
    func chatFeed(machineID: String, paneID: String) -> ChatFeed? {
        let key = "\(machineID)/\(paneID)"
        if let existing = chatFeeds[key] { return existing }
        guard let session = sessions[machineID] else { return nil }
        let made = ChatFeed(session: session)
        chatFeeds[key] = made
        return made
    }

    /// The chat box state of a pane, made on first use.
    func chatComposer(machineID: String, paneID: String) -> ChatComposer {
        let key = "\(machineID)/\(paneID)"
        if let existing = chatComposers[key] { return existing }
        let made = ChatComposer()
        made.atShell = { [weak self] in
            guard let self, let terminal = self.terminal(machineID: machineID, paneID: paneID) else { return false }
            return self.shell(in: terminal) != nil
        }
        chatComposers[key] = made
        return made
    }

    /// Sends a chat message to the agent in a pane, the way a person pastes and presses Return.
    ///
    /// Each picture is copied to the agent's machine and its path is pasted alone, which is
    /// how the agent knows to attach it as a picture. A message also takes away the answer
    /// buttons the agent offered.
    func sendChat(_ text: String, attachments: [ChatAttachment] = [], machineID: String, paneID: String) async throws {
        guard let session = sessions[machineID], let terminal = terminal(machineID: machineID, paneID: paneID) else { throw SessionError.notConnected }
        guard session.phase == .connected else { throw ChatSendError.lineDown(machine: machine(machineID)?.name ?? "the machine") }
        // A paste would go into the agent's question and not into a new message.
        guard terminal.agentState != .blocked else { throw ChatSendError.agentIsAsking }
        try await session.answer(terminal.address, with: text) {
            try await typeMessage(text, attachments: attachments, to: terminal, session: session, machineID: machineID, paneID: paneID)
        }
    }

    /// Types a message into a pane's terminal and presses Return.
    private func typeMessage(_ text: String, attachments: [ChatAttachment], to terminal: CoreTerminal, session: MachineSession, machineID: String, paneID: String) async throws {
        let line = paneTerminal(machineID: machineID, paneID: paneID)
        // The message is typed through a terminal stream. Core's own send waits up to a minute
        // when someone typed in the terminal a moment ago, and a chat must not wait.
        guard await line.readyToType(), line.clearLine() else { throw ChatSendError.terminalNotReady }
        try await Task.sleep(nanoseconds: 80_000_000)
        for attachment in attachments {
            let path = try await session.putFile(terminal: terminal.address, name: attachment.name, data: attachment.data)
            guard line.paste(path) else { throw ChatSendError.terminalNotReady }
            // The agent reads the picture file before it shows it as attached.
            try await Task.sleep(nanoseconds: 700_000_000)
        }
        if !text.isEmpty {
            guard line.paste(text) else { throw ChatSendError.terminalNotReady }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        line.pressReturn()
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

    // MARK: - Spaces

    /// Creates a space with one tab and one terminal, and shows it.
    func createSpace(machineID: String, name: String, project: String, cwd: String) {
        guard let store = stores[machineID] else { return }
        let space = Space(name: name, project: project, cwd: cwd)
        store.mutate { $0.spaces.append(space) }
        state.emptyProjects.removeAll { $0 == project }
        let tab = space.tabs[0]
        startTerminal(machineID: machineID, spaceID: space.id, tabID: tab.id, paneID: tab.root.paneIDs[0], cwd: cwd)
        selection = SpaceRef(machineID: machineID, spaceID: space.id)
    }

    /// Shows or hides a project's spaces in the list. The choice is this device's own.
    func toggleCollapsed(_ project: String) {
        if state.collapsedProjects.contains(project) {
            state.collapsedProjects.removeAll { $0 == project }
        } else {
            state.collapsedProjects.append(project)
        }
    }

    /// Renames a space.
    func renameSpace(_ ref: SpaceRef, to name: String) {
        stores[ref.machineID]?.mutate { $0.updateSpace(ref.spaceID) { $0.name = name } }
    }

    /// Asks before removing a space, because its terminals are ended and that cannot be undone.
    func confirmDeleteSpace(_ ref: SpaceRef) {
        guard let space = space(ref) else { return }
        let count = space.paneIDs.count
        confirm = MobileConfirm(
            title: "Delete “\(space.name)”?",
            message: count == 1 ? "Its terminal will be closed. The folder is not touched." : "Its \(count) terminals will be closed. The folder is not touched.",
            confirm: "Delete Space"
        ) { [weak self] in self?.deleteSpace(ref) }
    }

    /// Removes a space and ends its terminals. Worktree spaces under it are removed with it.
    private func deleteSpace(_ ref: SpaceRef) {
        guard let space = space(ref), let store = stores[ref.machineID] else { return }
        let gone = [space] + store.document.spaces.filter { $0.parentID == space.id }
        killTerminals(machineID: ref.machineID, paneIDs: gone.flatMap(\.paneIDs))
        let ids = Set(gone.map(\.id))
        store.mutate { $0.spaces.removeAll { ids.contains($0.id) } }
        if let selection, selection.machineID == ref.machineID, ids.contains(selection.spaceID) { self.selection = nil }
    }

    // MARK: - Tabs and panes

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
        stores[ref.machineID]?.mutate { $0.updateTab(space: ref.spaceID, tab: tabID) { $0.name = name; $0.renamed = true } }
    }

    /// Asks before closing a tab, because its terminals are ended and that cannot be undone.
    func confirmCloseTab(_ tabID: String, in ref: SpaceRef) {
        guard let tab = space(ref)?.tabs.first(where: { $0.id == tabID }) else { return }
        // Only terminals are lost when a tab closes. A browser tab closes without a question.
        let count = tab.root.terminalPaneIDs.count
        guard count > 0 else { return closeTab(tabID, in: ref) }
        confirm = MobileConfirm(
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
    }

    /// Splits a pane and starts a terminal in the new half.
    func splitPane(machineID: String, paneID target: String, axis: SplitAxis) {
        guard let located = stores[machineID]?.document.location(ofPane: target) else { return }
        let space = located.space, tab = located.tab
        let pane = Pane()
        // A new terminal opens where the person is working now, not at the space's root folder.
        let cwd = terminal(machineID: machineID, paneID: target)?.currentDirectory ?? space.cwd
        stores[machineID]?.mutate { doc in
            doc.updateTab(space: space.id, tab: tab.id) { $0.root = $0.root.splitting(pane: target, axis: axis, newPane: pane) }
        }
        state.focusedPanes[tab.id] = pane.id
        // The new pane must be seen, so a zoom ends here.
        zoomedPanes[tab.id] = nil
        startTerminal(machineID: machineID, spaceID: space.id, tabID: tab.id, paneID: pane.id, cwd: cwd)
    }

    /// Asks before closing a pane whose terminal still runs.
    func confirmClosePane(machineID: String, paneID: String) {
        guard terminal(machineID: machineID, paneID: paneID) != nil else {
            closePane(machineID: machineID, paneID: paneID, killTerminal: false)
            return
        }
        confirm = MobileConfirm(title: "Close this pane?", message: "Its terminal will be closed.", confirm: "Close Pane") { [weak self] in
            self?.closePane(machineID: machineID, paneID: paneID, killTerminal: true)
        }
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
    }

    // MARK: - Files

    /// The folder the files sheet shows: where the focused terminal of the space's front tab is.
    /// A pane with no terminal shows its space's folder.
    func fileTarget(_ ref: SpaceRef) -> (machineID: String, folder: String)? {
        guard let space = space(ref) else { return nil }
        let pane = selectedTab(in: ref).flatMap { focusedPane(in: $0) }
        let folder = pane.flatMap { terminal(machineID: ref.machineID, paneID: $0)?.currentDirectory } ?? space.cwd
        return folder.isEmpty ? nil : (ref.machineID, folder)
    }

    // MARK: - Git

    /// The git state of a space's folder, or nil when the folder is not in a git checkout.
    func gitStatus(_ ref: SpaceRef) -> GitStatus? {
        guard let space = space(ref) else { return nil }
        return git["\(ref.machineID)|\(space.cwd)"]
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

    // MARK: - Machines

    /// Adds a machine and starts connecting to it. The steps of its setup are noted from the
    /// start, so the person can follow them.
    @discardableResult
    func addMachine(name: String, host: String, user: String, port: Int?, session: String?) -> MachineConfig {
        var machine = MachineConfig(name: name, sshHost: host, session: session.flatMap { $0.isEmpty ? nil : $0 })
        machine.user = user
        machine.port = port == 22 ? nil : port
        machines.append(machine)
        setups[machine.id] = MachineSetup()
        machinesChanged()
        connect(machine)
        return machine
    }

    /// Saves the machine list and shares the change with the person's other devices.
    private func machinesChanged() {
        config.save(machines)
        syncMachines()
    }

    /// Saves a change to a machine and connects again with it.
    func updateMachine(_ machine: MachineConfig) {
        guard let index = machines.firstIndex(where: { $0.id == machine.id }), machines[index] != machine else { return }
        let moved = Self.moved(machines[index], machine)
        machines[index] = machine
        machinesChanged()
        guard moved else { return }
        triedInstall.remove(machine.id)
        sessions[machine.id]?.forceReconnect()
    }

    /// True when a change to a machine needs a new connection.
    private static func moved(_ old: MachineConfig, _ new: MachineConfig) -> Bool {
        old.sshHost != new.sshHost || old.hostName != new.hostName || old.user != new.user || old.port != new.port || old.session != new.session
    }

    /// Removes a machine, here and on the person's other devices. Nothing changes on the
    /// machine itself.
    func removeMachine(_ id: String) {
        drop(id)
        machines.removeAll { $0.id == id }
        machinesChanged()
    }

    /// Ends a machine's connection and forgets what this device kept about it.
    private func drop(_ id: String) {
        disconnect(id)
        if selection?.machineID == id { selection = nil }
        git = git.filter { !$0.key.hasPrefix(id + "|") }
        setups[id] = nil
        triedInstall.remove(id)
        try? FileManager.default.removeItem(at: layoutURL(id))
    }

    /// Trusts the identity a machine shows now, after the person said the machine was set up again.
    func trustNewIdentity(of machineID: String) {
        guard let endpoint = machine(machineID)?.endpoint else { return }
        hostKeys.forget(host: endpoint.host, port: endpoint.port)
        setups[machineID]?.error = nil
        sessions[machineID]?.reconnectNow()
    }

    // MARK: - The app's key

    /// Reacts to a machine that refused the app's key: only the person's password can go on.
    private func keyRefused(_ machineID: String, reason: String) {
        guard let machine = machine(machineID) else { return }
        var setup = setups[machineID] ?? MachineSetup()
        // A sign-in with the password that still runs gives its own answer.
        guard setup.now == nil || setup.now?.hasPrefix("Connecting") == true else { return }
        setup.now = nil
        if reason.lowercased().contains("host key") {
            setup.error = MachineSetup.words(for: .needsLogin(reason), machine: machine)
        } else {
            setup.needsPassword = true
        }
        if setups[machineID] != setup { setups[machineID] = setup }
    }

    /// Signs in to a machine once with the person's password and adds the app's key there.
    /// The password is used for this one sign-in and is not kept.
    func signIn(to machineID: String, password: String) {
        guard let machine = machine(machineID), let login = login(for: machine, password: password) else { return }
        var setup = setups[machineID] ?? MachineSetup()
        guard let key = AppKeys.primary(paths: config.paths, creating: true) else {
            setup.error = "Shellac could not read its key from your iCloud Keychain. Check that iCloud Keychain is on for this device."
            setups[machineID] = setup
            return
        }
        setup.finish(next: "Signing in to \(machine.name) with your password…")
        setups[machineID] = setup
        Task {
            let result = await SSHCommand.run(key.installLine(comment: AppKeys.comment), login: login, hostKeys: hostKeys, timeout: 30)
            var setup = setups[machineID] ?? MachineSetup()
            if result.succeeded {
                setup.finish("Signed in to \(machine.name) with your password. The password is not saved.", "Added the Shellac key to \(machine.name).", next: "Connecting with the Shellac key…")
                setups[machineID] = setup
                sessions[machineID]?.reconnectNow()
            } else {
                setup.now = nil
                setup.needsPassword = true
                setup.error = MachineSetup.words(for: result.failure, machine: machine, signedInWithPassword: true)
                setups[machineID] = setup
            }
        }
    }

    /// Notes the last step of a setup when its machine connects.
    private func setupConnected(_ machineID: String) {
        guard var setup = setups[machineID], let machine = machine(machineID) else { return }
        setup.finish("Connected to \(machine.name) with the Shellac key.")
        if setups[machineID] != setup { setups[machineID] = setup }
    }

    // MARK: - Shared machine list

    /// Where the shared list as this device last left it is kept.
    private var ledgerURL: URL { config.paths.cache.appendingPathComponent("machine-sync.json") }

    /// Brings this device's machine list and the shared list in line: machines added, changed
    /// or removed on another device are taken over, and this device's changes are sent.
    func syncMachines() {
        guard let cloud else { return }
        let ledger = (try? Data(contentsOf: ledgerURL)).flatMap { try? JSONDecoder().decode(MachineCloud.self, from: $0) } ?? MachineCloud()
        let theirs = cloud.readMachines()
        let result = MachineSync.merge(local: machines, ledger: ledger, cloud: theirs, now: Date().timeIntervalSince1970)
        apply(result.machines)
        if let data = try? JSONEncoder().encode(result.cloud) { try? data.write(to: ledgerURL, options: .atomic) }
        if result.cloud != theirs { cloud.write(result.cloud) }
    }

    /// Brings the project order and the projects with no spaces yet in line with the
    /// person's other devices: their changes are taken over, and this device's are sent.
    func syncProjects() {
        guard let cloud else { return }
        let ledger = config.paths.cache.appendingPathComponent("project-sync.json")
        let result = cloud.syncProjects(order: state.projectOrder, empty: state.emptyProjects, ledger: ledger)
        guard result.order != state.projectOrder || result.empty != state.emptyProjects else { return }
        var next = state
        next.projectOrder = result.order
        next.emptyProjects = result.empty
        state = next
        // Saved now, because lists on disk that differ from the ledger read as a change made here.
        config.save(state)
    }

    /// Makes the machine list what a merge decided, and connects, reconnects and
    /// disconnects to match.
    private func apply(_ next: [MachineConfig]) {
        guard next != machines else { return }
        let before = Dictionary(machines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for machine in machines where !next.contains(where: { $0.id == machine.id }) { drop(machine.id) }
        machines = next
        config.save(machines)
        for machine in next {
            guard let old = before[machine.id] else {
                if sessions[machine.id] == nil { connect(machine) }
                continue
            }
            if Self.moved(old, machine) { sessions[machine.id]?.forceReconnect() }
        }
    }

    /// Says in plain words why a machine could not be reached.
    static func words(for failure: ConnectFailure, machine: MachineConfig) -> String {
        MachineSetup.words(for: failure, machine: machine)
    }

    /// One line on how a machine's connection stands, for lists.
    func statusText(_ machine: MachineConfig) -> String {
        if installingCore.contains(machine.id) { return "Installing Herdr Core…" }
        switch sessions[machine.id]?.phase ?? .idle {
        case .idle: return "Not connected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .waiting(let failure, _): return Self.words(for: failure, machine: machine)
        }
    }

    /// A few words on why a machine that cannot be reached is not connected, for the list.
    func unreachableWords(_ machineID: String) -> String {
        if installingCore.contains(machineID) { return "Installing Herdr Core…" }
        if case .waiting(.needsLogin, _) = sessions[machineID]?.phase ?? .idle { return "Needs you to sign in" }
        return "Can't connect right now"
    }

    /// True when a machine cannot be reached until the person signs in.
    func needsSignIn(_ machineID: String) -> Bool {
        if case .waiting(.needsLogin, _) = sessions[machineID]?.phase ?? .idle { return true }
        return false
    }

    /// The machines that cannot be reached right now.
    var troubledMachines: [MachineConfig] {
        machines.filter { unreachable.contains($0.id) }
    }

    // MARK: - Agents

    /// Every terminal that reports a status, with the ones that wait for the person first.
    var agents: [AgentEntry] {
        var items: [AgentEntry] = []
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
                items.append(AgentEntry(
                    machineID: machine.id, machineName: machine.name, terminal: terminal, state: state,
                    unseen: placed && isUnseen(machineID: machine.id, terminal: terminal), location: location
                ))
            }
        }
        return items.sorted {
            if $0.needsYou != $1.needsYou { return $0.needsYou }
            if $0.state.urgency != $1.state.urgency { return $0.state.urgency < $1.state.urgency }
            return ($0.terminal.statusMs ?? 0) > ($1.terminal.statusMs ?? 0)
        }
    }

    /// How many agents are waiting for the person.
    var needsYouCount: Int { agents.filter(\.needsYou).count }

    // MARK: - Helpers

    /// Shows an error to the person in plain words.
    func report(_ error: Error) {
        errorMessage = (error as? RPCError)?.message ?? (error as? LocalizedError)?.errorDescription ?? "\(error)"
    }

    /// Saves the device's own state a moment after the last change, so a burst of changes is one write.
    private func scheduleStateSave() {
        stateSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.config.save(self.state)
            self.syncProjects()
        }
        stateSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Writes everything that waits to be saved, here and on the machines.
    func flush() async {
        stateSave?.cancel()
        config.save(state)
        syncProjects()
        for store in stores.values { await store.flush() }
    }
}
