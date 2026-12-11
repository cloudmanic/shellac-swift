//
// SettingsView.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import HerdrKit
import SwiftUI

/// The Settings window.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView(selection: $model.settingsTab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            TerminalSettings().tabItem { Label("Terminal", systemImage: "terminal") }.tag("terminal")
            MachineSettings().tabItem { Label("Machines", systemImage: "server.rack") }.tag("machines")
            LicenseSettings().tabItem { Label("License", systemImage: "checkmark.seal") }.tag("license")
        }
        .frame(width: 520)
        .preferredColorScheme(model.theme.isDark ? .dark : .light)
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
                Text("Settings are plain files in ~/.herdr-plus/config and are safe to keep in Git.")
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
                Text("Removing a machine only forgets it here. Its terminals keep running.")
            }
            Section {
                Button("Add Machine…") { adding = true }
            } footer: {
                if let latest = model.cores.latest { Text("The newest Herdr Core is \(latest).") }
            }
        }
        .formStyle(.grouped)
        .task {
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

    var body: some View {
        let session = model.session(machine.id)
        let phase = session?.phase ?? .idle
        let info = ConnectionText(phase: phase, machine: machine)
        let working = model.cores.working[machine.id]
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(machine.name)
                    Text(machine.sshHost.map { "ssh \($0)" } ?? "Herdr Core on this Mac")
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
                Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let failure = model.cores.failures[machine.id], working == nil {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if phase == .connected, let facts = model.cores.facts[machine.id], facts.isMac, !facts.hasDiskAccess {
                macNotice(facts)
            }
        }
        .padding(.vertical, 2)
    }

    /// Rename, reconnect and remove.
    private var menu: some View {
        Menu {
            Button("Rename…") {
                model.sheet = .textPrompt(TextPrompt(title: "Rename Machine", placeholder: "Name", initial: machine.name) { model.renameMachine(machine.id, to: $0) })
                NSApp.mainWindow?.makeKeyAndOrderFront(nil)
            }
            Button("Reconnect") { model.session(machine.id)?.forceReconnect() }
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
