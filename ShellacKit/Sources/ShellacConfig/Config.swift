//
// Config.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// Where Shellac keeps its files on this device. Everything is in a subfolder so the
/// folders that are safe to put in Git stay apart from the ones that are not.
public struct ShellacPaths: Sendable {
    public let root: URL

    /// Uses `~/.shellac`. A different root can be passed in, or set with the
    /// `SHELLAC_HOME` environment variable, so tests and development never touch real settings.
    public init(root: URL? = nil) {
        if let root {
            self.root = root
        } else if let override = ProcessInfo.processInfo.environment["SHELLAC_HOME"], !override.isEmpty {
            self.root = URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        } else {
            #if os(macOS)
            self.root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".shellac")
            #else
            // An iOS app has no home folder of its own to show; its files live in its container.
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.root = base.appendingPathComponent("shellac")
            #endif
        }
    }

    /// Settings a person may want in Git: no secrets, nothing device-specific.
    public var config: URL { root.appendingPathComponent("config") }
    /// Custom themes, also safe for Git.
    public var themes: URL { root.appendingPathComponent("themes") }
    /// Device-only state that can be deleted at any time.
    public var cache: URL { root.appendingPathComponent("cache") }
    /// Log files.
    public var logs: URL { root.appendingPathComponent("logs") }

    /// Creates the folders that do not exist yet.
    public func ensure() {
        for url in [config, themes, cache, logs] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

/// One machine the app connects to. The id is what layouts and saved state refer to, so
/// renaming a machine or changing its host does not lose anything.
public struct MachineConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Nil for this Mac; otherwise the SSH host or alias.
    public var sshHost: String?
    /// The Core session to use there; nil for its default.
    public var session: String?
    /// What the other machines give `ssh` to reach this one, when it is not `sshHost`.
    /// An alias in this Mac's SSH settings often means nothing on another machine.
    public var linkAddress: String?
    /// The account to sign in as.
    public var user: String?
    /// The SSH port, when it is not 22.
    public var port: Int?
    /// The machine's real address, when `sshHost` is a name that only one Mac's SSH settings know.
    public var hostName: String?
    /// True when a Mac must reach the machine with its own `ssh` program, because the way
    /// there goes through another machine.
    public var usesSystemSSH: Bool?

    /// Describes a machine.
    public init(id: String = UUID().uuidString.lowercased(), name: String, sshHost: String?, session: String? = nil) {
        self.id = id
        self.name = name
        self.sshHost = sshHost
        self.session = session
    }

    /// True for the Core on this Mac.
    public var isLocal: Bool { sshHost == nil }

    /// Where the app's own SSH code signs in: the address, the account and the port. Nil for
    /// this Mac, and for a machine whose account is not known yet.
    public var endpoint: (host: String, user: String, port: Int)? {
        guard let sshHost else { return nil }
        // A host can be written the way `ssh` takes it, as `user@host`.
        let parts = sshHost.split(separator: "@", maxSplits: 1).map(String.init)
        let host = hostName ?? parts.last ?? sshHost
        guard let user = user ?? (parts.count == 2 ? parts[0] : nil), !user.isEmpty, !host.isEmpty else { return nil }
        return (host, user, port ?? 22)
    }

    /// What makes two entries the same machine, however each device named it.
    public var identityKey: String {
        guard let endpoint else { return "host:" + (sshHost ?? "").lowercased() + "/" + (session ?? "") }
        return "\(endpoint.user)@\(endpoint.host.lowercased()):\(endpoint.port)/\(session ?? "")"
    }

    /// The same, by the name the person typed for the machine. Two devices can reach one
    /// machine at two addresses, such as a name and a number, under the same typed name.
    public var typedKey: String? {
        guard let sshHost, let endpoint else { return nil }
        let host = sshHost.split(separator: "@").last.map(String.init) ?? sshHost
        return "\(endpoint.user)@\(host.lowercased()):\(endpoint.port)/\(session ?? "")"
    }
}

/// The person's preferences. Unknown or missing keys fall back to defaults so a settings
/// file from an older or newer version still loads.
public struct AppSettings: Codable, Equatable, Sendable {
    public var themeMode: String = "system"
    public var terminalFontName: String = "SF Mono"
    public var terminalFontSize: Double = 13
    public var notifyWhenBlocked: Bool = true
    public var notifyWhenDone: Bool = true
    public var notificationSound: Bool = true
    public var confirmCloseRunningTerminal: Bool = true
    public var scrollbackLines: Int = 5000
    public var offerCrashReports: Bool = true
    /// True to let the chat use the full width of its pane. False to keep it in a narrow
    /// column in the middle.
    public var chatFullWidth: Bool = false
    /// True to show the Agents button and its count. False hides it and stops counting the
    /// agents that wait for the person.
    public var showAgentsInbox: Bool = true
    /// True to show the chat's message box under a terminal on iPhone and iPad. False leaves
    /// the terminal alone, to type in it.
    public var terminalMessageBox: Bool = true

    /// Default settings.
    public init() {}

    /// Decodes whatever keys are present and keeps defaults for the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        themeMode = try c.decodeIfPresent(String.self, forKey: .themeMode) ?? d.themeMode
        terminalFontName = try c.decodeIfPresent(String.self, forKey: .terminalFontName) ?? d.terminalFontName
        terminalFontSize = try c.decodeIfPresent(Double.self, forKey: .terminalFontSize) ?? d.terminalFontSize
        notifyWhenBlocked = try c.decodeIfPresent(Bool.self, forKey: .notifyWhenBlocked) ?? d.notifyWhenBlocked
        notifyWhenDone = try c.decodeIfPresent(Bool.self, forKey: .notifyWhenDone) ?? d.notifyWhenDone
        notificationSound = try c.decodeIfPresent(Bool.self, forKey: .notificationSound) ?? d.notificationSound
        confirmCloseRunningTerminal = try c.decodeIfPresent(Bool.self, forKey: .confirmCloseRunningTerminal) ?? d.confirmCloseRunningTerminal
        scrollbackLines = try c.decodeIfPresent(Int.self, forKey: .scrollbackLines) ?? d.scrollbackLines
        offerCrashReports = try c.decodeIfPresent(Bool.self, forKey: .offerCrashReports) ?? d.offerCrashReports
        chatFullWidth = try c.decodeIfPresent(Bool.self, forKey: .chatFullWidth) ?? d.chatFullWidth
        showAgentsInbox = try c.decodeIfPresent(Bool.self, forKey: .showAgentsInbox) ?? d.showAgentsInbox
        terminalMessageBox = try c.decodeIfPresent(Bool.self, forKey: .terminalMessageBox) ?? d.terminalMessageBox
    }
}

/// What this device remembers about the window: which space and tab are in front, the
/// project order, what is collapsed. It is not in Core. The project order and the projects
/// with no spaces are also shared with the person's other devices through iCloud.
public struct LocalState: Codable, Equatable, Sendable {
    public var selectedMachineID: String?
    public var selectedSpaceID: String?
    /// The front tab of each space, keyed by `machineID/spaceID`.
    public var selectedTabs: [String: String] = [:]
    /// The focused pane of each tab, keyed by tab id.
    public var focusedPanes: [String: String] = [:]
    public var projectOrder: [String] = []
    /// Projects that have no spaces yet and so exist only here.
    public var emptyProjects: [String] = []
    public var collapsedProjects: [String] = []
    public var sidebarWidth: Double = 250
    /// The last agent turn the person has seen per terminal, keyed by `machineID/address`.
    public var seenTurns: [String: Int] = [:]
    /// When crash reports were last looked for, in seconds since 1970. Older reports are not offered again.
    public var lastCrashCheck: Double?
    /// True while the file panel shows on the right of the window.
    public var filePanelVisible: Bool = false
    public var filePanelWidth: Double = 300
    /// What the panel shows: `files`, `changes` or `history`.
    public var filePanelMode: String = "files"
    /// The version of the Shellac skill the person said no to, by machine id. The app asks
    /// again only for a newer version.
    public var declinedSkills: [String: String] = [:]

    /// Empty state.
    public init() {}

    /// Decodes whatever keys are present and keeps defaults for the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selectedMachineID = try c.decodeIfPresent(String.self, forKey: .selectedMachineID)
        selectedSpaceID = try c.decodeIfPresent(String.self, forKey: .selectedSpaceID)
        selectedTabs = try c.decodeIfPresent([String: String].self, forKey: .selectedTabs) ?? [:]
        focusedPanes = try c.decodeIfPresent([String: String].self, forKey: .focusedPanes) ?? [:]
        projectOrder = try c.decodeIfPresent([String].self, forKey: .projectOrder) ?? []
        emptyProjects = try c.decodeIfPresent([String].self, forKey: .emptyProjects) ?? []
        collapsedProjects = try c.decodeIfPresent([String].self, forKey: .collapsedProjects) ?? []
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? 250
        seenTurns = try c.decodeIfPresent([String: Int].self, forKey: .seenTurns) ?? [:]
        lastCrashCheck = try c.decodeIfPresent(Double.self, forKey: .lastCrashCheck)
        filePanelVisible = try c.decodeIfPresent(Bool.self, forKey: .filePanelVisible) ?? false
        filePanelWidth = try c.decodeIfPresent(Double.self, forKey: .filePanelWidth) ?? 300
        filePanelMode = try c.decodeIfPresent(String.self, forKey: .filePanelMode) ?? "files"
        declinedSkills = try c.decodeIfPresent([String: String].self, forKey: .declinedSkills) ?? [:]
    }
}

/// Reads and writes the app's JSON files.
public struct ConfigStore: Sendable {
    public let paths: ShellacPaths

    /// Uses the given folders, creating them if needed.
    public init(paths: ShellacPaths = ShellacPaths()) {
        self.paths = paths
        paths.ensure()
    }

    private var settingsURL: URL { paths.config.appendingPathComponent("settings.json") }
    private var machinesURL: URL { paths.config.appendingPathComponent("machines.json") }
    private var stateURL: URL { paths.cache.appendingPathComponent("state.json") }

    /// Reads a JSON file, or nil when it is missing or unreadable.
    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Writes a JSON file in a stable, readable form so it diffs cleanly in Git.
    private func write<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// The saved settings, or defaults.
    public func loadSettings() -> AppSettings { read(AppSettings.self, from: settingsURL) ?? AppSettings() }
    /// Saves settings.
    public func save(_ settings: AppSettings) { write(settings, to: settingsURL) }

    /// The saved machines. On first run this is just this Mac. A device that cannot run Core
    /// itself starts with none.
    public func loadMachines() -> [MachineConfig] {
        if let machines = read([MachineConfig].self, from: machinesURL) { return machines }
        #if os(macOS)
        return [MachineConfig(id: "local", name: "This Mac", sshHost: nil)]
        #else
        return []
        #endif
    }

    /// Saves the machine list.
    public func save(_ machines: [MachineConfig]) { write(machines, to: machinesURL) }

    /// The saved window state, or empty state.
    public func loadState() -> LocalState { read(LocalState.self, from: stateURL) ?? LocalState() }
    /// Saves window state.
    public func save(_ state: LocalState) { write(state, to: stateURL) }
}
