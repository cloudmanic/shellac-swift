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
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            TerminalSettings().tabItem { Label("Terminal", systemImage: "terminal") }
            MachineSettings().tabItem { Label("Machines", systemImage: "server.rack") }
            LicenseSettings().tabItem { Label("License", systemImage: "checkmark.seal") }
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
                Toggle("Keep the chat in a centered column", isOn: $model.settings.chatCenteredColumn)
            }
        }
        .formStyle(.grouped)
    }
}

/// The list of machines, with add, rename and remove.
struct MachineSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                ForEach(model.machines) { machine in
                    let phase = model.session(machine.id)?.phase ?? .idle
                    let info = ConnectionText(phase: phase, machine: machine)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(machine.name)
                            Text(machine.sshHost.map { "ssh \($0)" } ?? "Herdr Core on this Mac")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(info.title).font(.callout).foregroundStyle(phase == .connected ? .green : .secondary).lineLimit(1)
                        Menu {
                            Button("Rename…") {
                                model.sheet = .textPrompt(TextPrompt(title: "Rename Machine", placeholder: "Name", initial: machine.name) { model.renameMachine(machine.id, to: $0) })
                                NSApp.mainWindow?.makeKeyAndOrderFront(nil)
                            }
                            Button("Reconnect") { model.session(machine.id)?.forceReconnect() }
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
                }
            } footer: {
                Text("Removing a machine only forgets it here. Its terminals keep running.")
            }
            Section {
                Button("Add Machine…") { adding = true }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $adding) {
            AddMachineSheet().environmentObject(model)
        }
    }
}
