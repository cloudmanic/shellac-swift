//
// SettingsView.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import ShellacKit
import SwiftUI

/// The settings page. It fills the right side of the main window in place of a space: a row
/// of tabs at the top, and the chosen tab's settings under it. Done or Escape puts the space back.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    /// The tabs, in order: the value saved in `settingsTab`, the name and the symbol.
    private static let tabs = [
        ("general", "General", "gearshape"),
        ("terminal", "Terminal", "terminal"),
        ("machines", "Machines", "server.rack"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Settings", selection: $model.settingsTab) {
                    ForEach(Self.tabs, id: \.0) { tab in Label(tab.1, systemImage: tab.2).tag(tab.0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Button("Done") { model.closeSettings() }
                        .keyboardShortcut(.cancelAction)
                        .help("Back to the space  ⎋")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
            Group {
                switch model.settingsTab {
                case "terminal": TerminalSettings()
                case "machines": MachineSettings()
                default: GeneralSettings()
                }
            }
            // A form as wide as a big window is hard to read, so it keeps a page's width.
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(SwiftUI.Color(theme.interface.content))
    }
}

/// Appearance and notification choices.
struct GeneralSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $model.settings.themeMode) {
                    ForEach(ThemeMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
            Section("Notifications") {
                Toggle("When an agent needs you", isOn: $model.settings.notifyWhenBlocked)
                Toggle("When an agent finishes", isOn: $model.settings.notifyWhenDone)
                Toggle("Play a sound", isOn: $model.settings.notificationSound)
            }
            Section {
                Toggle("Show the Agents list", isOn: $model.settings.showAgentsInbox)
            } header: {
                Text("Agents")
            } footer: {
                Text("The Agents button in the toolbar lists every agent, and the Dock icon shows how many need you. Turn this off to hide both. Notifications still come.")
            }
            Section {
                Toggle("Offer to send a report after a crash", isOn: $model.settings.offerCrashReports)
            } header: {
                Text("Crash Reports")
            } footer: {
                Text("Nothing is sent by itself. You see the report and send it from your own mail program.")
            }
            Section("Terminals") {
                Toggle("Ask before closing a terminal with a running agent", isOn: $model.settings.confirmCloseRunningTerminal)
            }
            Section {
                LabeledContent("Settings folder") {
                    Button("Show in Finder") { NSWorkspace.shared.open(model.config.paths.root) }
                }
            } footer: {
                Text("Settings are plain files in ~/.shellac/config and are safe to keep in Git.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Font and scrollback choices.
struct TerminalSettings: View {
    @EnvironmentObject private var model: AppModel

    /// Fixed-width font families installed on this Mac.
    private var monospaceFonts: [String] {
        let names = NSFontManager.shared.availableFontFamilies.filter { family in
            guard let font = NSFont(name: family, size: 12) else { return false }
            return font.isFixedPitch
        }
        return (["SF Mono"] + names).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        Form {
            Section("Font") {
                Picker("Family", selection: $model.settings.terminalFontName) {
                    ForEach(monospaceFonts, id: \.self) { Text($0).tag($0) }
                }
                Stepper(value: $model.settings.terminalFontSize, in: 9...28, step: 1) {
                    LabeledContent("Size", value: "\(Int(model.settings.terminalFontSize)) pt")
                }
            }
            Section {
                Stepper(value: $model.settings.scrollbackLines, in: 500...50000, step: 500) {
                    LabeledContent("Scrollback", value: "\(model.settings.scrollbackLines) lines")
                }
            } footer: {
                Text("Scrollback applies to terminals opened from now on.")
            }
            Section("Chat View") {
                Toggle("Let the chat use the full width  (⇧⌘F)", isOn: $model.settings.chatFullWidth)
            }
        }
        .formStyle(.grouped)
    }
}

/// Shows if each machine can reach each other machine. One quiet line when all can; one
/// row for each pair that cannot, with what to do about it.
struct MachineLinksSection: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        let links = model.links.links
        let broken = links.filter { $0.state != .linked }
        Section {
            HStack(spacing: 8) {
                if links.isEmpty {
                    Text("Checking…").foregroundStyle(.secondary)
                } else if broken.isEmpty {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SwiftUI.Color(theme.status.done))
                    Text("Every machine can reach every other machine.")
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SwiftUI.Color(theme.status.blocked))
                    Text("\(links.count - broken.count) of \(links.count) links work.")
                }
                Spacer()
                if model.links.checking { ProgressView().controlSize(.small) }
                Button("Check Again") { Task { await model.links.sync(machines: model.machines, sessions: model.sessions) } }
                    .disabled(model.links.checking)
            }
            ForEach(broken) { link in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(link.from.name) cannot reach \(link.to.name)").fontWeight(.medium)
                    Text(.init(explain(link))).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if case .failed(let reason) = link.state, !reason.isEmpty {
                        Text(reason).font(.system(.caption, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(2).textSelection(.enabled)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Machine to Machine")
        } footer: {
            Text("Agents use these links to send work to a terminal on another machine. Shellac tests them and keeps each machine's Herdr Core list up to date. SSH between your machines is yours to set up: each machine needs a key that the others accept. [Tailscale](https://tailscale.com) gives every machine one name that works from all of them.")
        }
    }

    /// What is wrong with a link and what the person does about it.
    private func explain(_ link: LinkManager.Link) -> String {
        switch link.state {
        case .linked: return ""
        case .unknown: return "\(link.from.name) is not connected, so it could not be asked."
        case .wrongMachine(let host): return "On \(link.from.name), `\(link.address)` leads to another computer (\(host)). Give \(link.to.name) an address that works from \(link.from.name)."
        case .failed(let reason): return MachineLinks.advice(error: reason, from: link.from.name, to: link.to.name, address: link.address)
        }
    }
}

/// The list of machines: each one's connection and Herdr Core, with add, rename and remove.
struct MachineSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                ForEach(model.machines) { machine in
                    MachineSettingsRow(machine: machine)
                }
            } footer: {
                Text("Your machines are the same on every device where you use Shellac with your iCloud account. Removing a machine forgets it on all of them. Its terminals keep running.")
            }
            if model.machines.count > 1 { MachineLinksSection() }
            Section {
                Button("Add Machine…") { adding = true }
            } footer: {
                if let latest = model.cores.latest { Text("The newest Herdr Core is \(latest).") }
            }
        }
        .formStyle(.grouped)
        .task {
            model.links.schedule(model)
            await model.cores.checkLatest()
            // The notes about Mac folders are checked again while this tab shows, so a note
            // goes away soon after the person gives the access.
            while !Task.isCancelled {
                for machine in model.machines { if let session = model.session(machine.id) { await model.cores.learn(machine.id, session: session) } }
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .sheet(isPresented: $adding) {
            AddMachineSheet().environmentObject(model)
        }
    }
}

/// One machine in the Machines settings: what it is, how its connection is, which Herdr
/// Core it runs, and the buttons to install or update that Core.
struct MachineSettingsRow: View {
    @EnvironmentObject private var model: AppModel
    let machine: MachineConfig
    @State private var settingUp = false

    var body: some View {
        let session = model.session(machine.id)
        let phase = session?.phase ?? .idle
        let info = ConnectionText(phase: phase, machine: machine)
        let working = model.cores.working[machine.id]
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(machine.name)
                    Text(address)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(info.title).font(.callout).foregroundStyle(phase == .connected ? .green : .secondary).lineLimit(1)
                menu
            }
            if let working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(working).font(.callout).foregroundStyle(.secondary)
                }
            } else if case .waiting(.coreMissing, _) = phase {
                HStack {
                    Text("Herdr Core is not installed on this machine.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Install Herdr Core") { run(updating: false) }
                }
            } else if phase == .connected, let version = session?.hello?.version {
                HStack {
                    if model.cores.isOutdated(session), let latest = model.cores.latest {
                        Label("Herdr Core \(version). Version \(latest) is ready.", systemImage: "arrow.up.circle.fill").font(.callout)
                        Spacer()
                        Button("Update") { run(updating: true) }
                    } else {
                        Text(model.cores.latest == nil ? "Herdr Core \(version)" : "Herdr Core \(version) is up to date.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            } else if let detail = info.detail {
                HStack(alignment: .firstTextBaseline) {
                    Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if case .waiting(.needsLogin, _) = phase, machine.usesSystemSSH != true {
                        Spacer()
                        Button("Open Setup…") { settingUp = true }
                    }
                }
            }
            if let failure = model.cores.failures[machine.id], working == nil {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if phase == .connected { SkillStatusRow(skills: model.skills, machineID: machine.id).font(.callout) }
            if phase == .connected, let facts = model.cores.facts[machine.id], facts.isMac, !facts.hasDiskAccess {
                macNotice(facts)
            }
            if machine.isLocal { otherDevices }
        }
        .padding(.vertical, 2)
        .sheet(isPresented: $settingUp) {
            MachineSetupSheet(machineID: machine.id).environmentObject(model)
        }
    }

    /// How the app reaches the machine, in one line.
    private var address: String {
        guard machine.sshHost != nil else { return "Herdr Core on this Mac" }
        if machine.usesSystemSSH == true { return "ssh \(machine.sshHost ?? "")" }
        guard let endpoint = machine.endpoint else { return machine.sshHost ?? "" }
        return "\(endpoint.user)@\(endpoint.host)" + (endpoint.port == 22 ? "" : ":\(endpoint.port)")
    }

    /// Lets the person's iPhone, iPad and other Macs reach this Mac, and says how that stands.
    @ViewBuilder private var otherDevices: some View {
        if let entry = model.sharedSelf {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Your other devices connect to this Mac at \(entry.endpoint?.host ?? entry.sshHost ?? "").")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Stop") { model.stopSharingThisMac() }
                }
                if let note = model.sharedSelfNote {
                    HStack(alignment: .firstTextBaseline) {
                        Label(note, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        if model.sharedSelfNeedsKey {
                            Spacer()
                            Button("Add the Key to This Mac") { model.shareThisMac() }
                        }
                    }
                }
            }
            .task { await model.checkSharedSelf() }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Shellac on your iPhone, iPad and other Macs can connect to this Mac too.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Use This Mac from My Other Devices") { model.shareThisMac() }
                }
                Text("This adds the Shellac key to this Mac's ~/.ssh/authorized_keys file and puts this Mac in the machine list of your other devices. Remote Login must be on in System Settings > General > Sharing.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let note = model.sharedSelfNote {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Rename, reconnect and remove.
    private var menu: some View {
        Menu {
            Button("Rename…") {
                model.sheet = .textPrompt(TextPrompt(title: "Rename Machine", placeholder: "Name", initial: machine.name) { model.renameMachine(machine.id, to: $0) })
                NSApp.mainWindow?.makeKeyAndOrderFront(nil)
            }
            Button("Reconnect") { model.session(machine.id)?.forceReconnect() }
            Button("Address for Other Machines…") {
                model.sheet = .textPrompt(TextPrompt(
                    title: "Address for Other Machines",
                    message: "What the other machines give ssh to reach \(machine.name). A Tailscale name works from every machine.",
                    placeholder: "name or user@host", initial: LinkManager.peer(for: machine).address) { model.setLinkAddress(machine.id, to: $0) })
                NSApp.mainWindow?.makeKeyAndOrderFront(nil)
            }
            if model.session(machine.id)?.phase == .connected {
                Button("Install Herdr Core Again") { run(updating: true) }
            }
            if !machine.isLocal {
                Divider()
                Button("Remove", role: .destructive) { model.removeMachine(machine.id) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    /// What a Mac needs once: macOS asks on that Mac's own screen before a program reads
    /// Desktop, Documents or Downloads, and an agent waits until someone answers.
    private func macNotice(_ facts: CoreManager.Facts) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(machine.isLocal ? "Allow this Mac's folders once" : "\(machine.name) is a Mac: allow its folders once").font(.callout.weight(.medium))
            Text("macOS asks on the Mac's own screen before an agent reads Desktop, Documents or Downloads, and the agent waits until someone answers. Give Herdr Core Full Disk Access on that Mac and it does not ask again.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("1. Open the setting and press +.\n2. Press ⇧⌘G. A box to type a path opens.\n3. Paste this path, press Return, then press Open:")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !facts.corePath.isEmpty {
                HStack(spacing: 6) {
                    Text(facts.corePath)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(facts.corePath, forType: .string)
                    }
                    .controlSize(.small)
                }
                .padding(6)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
            Text("4. Come back here. This note goes away by itself in a few seconds. If it stays, restart Herdr Core. Your terminals keep running.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(machine.isLocal ? "Open the Setting" : "Open the Setting on \(machine.name)") {
                    model.cores.openDiskAccessSetting(session: model.session(machine.id))
                }
                Spacer()
                Button("Restart Herdr Core") { Task { await model.cores.restart(machine, session: model.session(machine.id)) } }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    /// Installs or updates Herdr Core on this machine.
    private func run(updating: Bool) {
        Task { await model.cores.install(machine, session: model.session(machine.id), updating: updating) }
    }
}
