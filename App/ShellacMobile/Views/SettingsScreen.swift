//
// SettingsScreen.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI
import UIKit

/// The app's settings: the machines, the app's key, and how the app looks.
struct SettingsScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    /// True when the volume buttons go through past messages while the person types.
    @AppStorage(VolumeKeys.settingKey) private var volumeKeys = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Machines") {
                    ForEach(model.machines) { machine in
                        NavigationLink { MachineScreen(machineID: machine.id) } label: { MachineRow(machine: machine) }
                    }
                    NavigationLink { AddMachineScreen() } label: {
                        Label("Add a Machine", systemImage: "plus").foregroundStyle(SwiftUI.Color(theme.interface.accent))
                    }
                }
                AppKeySection()
                Section("Appearance") {
                    Picker("Theme", selection: $model.settings.themeMode) {
                        ForEach(ThemeMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    Stepper(value: $model.settings.terminalFontSize, in: PaneTerminal.fontSizes, step: 1) {
                        HStack {
                            Text("Terminal Text Size")
                            Spacer()
                            Text("\(Int(model.settings.terminalFontSize))").foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                        }
                    }
                    .onChange(of: model.settings.terminalFontSize) { _, _ in model.terminalFontChanged() }
                }
                Section {
                    Toggle("Message Box Under Terminals", isOn: $model.settings.terminalMessageBox)
                        // Turning the box on should show it, even if a swipe hid it before.
                        .onChange(of: model.settings.terminalMessageBox) { _, on in if on { KeyToolbarSetup.shared.boxShown = true } }
                    NavigationLink("Key Toolbar") { KeyToolbarScreen() }
                    Toggle("Volume Buttons Show Past Messages", isOn: $volumeKeys)
                        .onChange(of: volumeKeys) { _, _ in VolumeKeys.shared.settingChanged() }
                } header: {
                    Text("Typing")
                } footer: {
                    Text("The message box under a terminal is the chat's own box. Turn it off to type in the terminal itself. The key toolbar has the keys a phone keyboard lacks, and the commands you use most. With the volume buttons on, Volume Up shows the message you sent before while you type, and Volume Down goes forward again.")
                }
                Section {
                    Toggle("Show the Agents List", isOn: $model.settings.showAgentsInbox)
                } header: {
                    Text("Agents")
                } footer: {
                    Text("The Agents button lists every agent and shows how many need you. Turn this off to hide it.")
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    Link(destination: AppLinks.website) {
                        LabeledContent("Website", value: "shellacapp.com")
                    }
                }
            }
            .navigationTitle("Settings")
            .connectionBar()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// One machine in the settings list: its name, and how its connection stands.
private struct MachineRow: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    let machine: MachineConfig

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(color).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 3) {
                Text(machine.name)
                Text(model.statusText(machine))
                    .font(.footnote)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(2)
            }
        }
    }

    /// Green when connected, amber when it cannot connect, grey while it tries.
    private var color: SwiftUI.Color {
        switch model.session(machine.id)?.phase ?? .idle {
        case .connected: return SwiftUI.Color(theme.status.done)
        case .waiting: return SwiftUI.Color(theme.status.blocked)
        default: return SwiftUI.Color(theme.status.idle)
        }
    }
}

/// Shows the app's public key, to copy to a machine by hand.
struct AppKeySection: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @State private var copied = false

    var body: some View {
        Section {
            if let line = model.publicKeyLine {
                Text(line)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = line
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Key", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                ShareLink(item: line) { Label("Share Key", systemImage: "square.and.arrow.up") }
            } else {
                Text("The key is made when you set up your first machine.")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
        } header: {
            Text("Shellac Key")
        } footer: {
            Text("Shellac signs in to your machines with this key. It is kept in your iCloud Keychain, so your Mac, iPhone and iPad all use the same one. A machine lets the app in when this line is in its ~/.ssh/authorized_keys file.")
        }
    }
}

/// How the Shellac skill stands on a machine that has Claude Code.
private struct MachineSkillSection: View {
    @ObservedObject var skills: SkillManager
    let machineID: String

    var body: some View {
        if let state = skills.states[machineID], state != .noAgent {
            Section {
                SkillStatusRow(skills: skills, machineID: machineID)
            } header: {
                Text("Agent Skill")
            } footer: {
                Text("With the skill, Claude Code can show you answer buttons, such as Merge, or Yes and No. Shellac adds ~/.claude/skills/shellac and ~/.claude/rules/shellac.md to the machine.")
            }
        }
    }
}

/// The form for a new machine.
struct AddMachineScreen: View {
    @EnvironmentObject private var model: MobileModel
    /// True when the form is a sheet of its own, which needs a way to close it.
    var standsAlone = false
    @State private var name = ""
    @State private var host = ""
    @State private var user = ""
    @State private var port = "22"
    @State private var session = ""
    @State private var added: String?

    var body: some View {
        let ready = !host.trimmingCharacters(in: .whitespaces).isEmpty && !user.trimmingCharacters(in: .whitespaces).isEmpty && Int(port) != nil
        Form {
            Section {
                LabeledContent("Name") {
                    TextField("Name", text: $name, prompt: Text("Studio Mac"))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                }
                LabeledContent("Address") {
                    TextField("Address", text: $host, prompt: Text("studio.local"))
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledContent("User") {
                    TextField("User", text: $user, prompt: Text("Your account there"))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                LabeledContent("Port") {
                    TextField("Port", text: $port).multilineTextAlignment(.trailing).keyboardType(.numberPad)
                }
            } footer: {
                Text(MachineSetup.explanation(for: "the machine") + "\n\nThe machine must have Remote Login (SSH) turned on, and this device must be able to reach it: on the same Wi-Fi, or through a VPN such as Tailscale.")
            }
            Section {
                LabeledContent("Core Session") {
                    TextField("Core Session", text: $session, prompt: Text("Default"))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Leave this empty unless the machine runs more than one Herdr Core.")
            }
        }
        .navigationTitle("Add a Machine")
        .connectionBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if standsAlone {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.sheet = nil } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { add() }.disabled(!ready)
            }
        }
        .navigationDestination(item: $added) { MachineScreen(machineID: $0, fresh: true) }
    }

    /// Saves the machine and shows its screen, where the person sees if it connects.
    private func add() {
        let address = host.trimmingCharacters(in: .whitespaces)
        let shown = name.trimmingCharacters(in: .whitespaces)
        let machine = model.addMachine(
            name: shown.isEmpty ? address : shown, host: address,
            user: user.trimmingCharacters(in: .whitespaces), port: Int(port),
            session: session.trimmingCharacters(in: .whitespaces)
        )
        added = machine.id
    }
}

/// One machine: how its connection stands, what to do when it does not connect, and its details.
struct MachineScreen: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let machineID: String
    /// True when the screen is the last one of its sheet, so "Done" closes the sheet.
    var fresh = false
    @State private var draft: MachineConfig?
    @State private var port = ""
    @State private var password = ""
    @State private var removing = false

    var body: some View {
        Form {
            if let machine = model.machine(machineID) {
                status(machine)
                help(machine)
                MachineSkillSection(skills: model.skills, machineID: machineID)
                details
                Section {
                    Button("Remove Machine", role: .destructive) { removing = true }
                } footer: {
                    Text("Nothing changes on the machine. Its agents keep running.")
                }
            }
        }
        .navigationTitle(model.machine(machineID)?.name ?? "Machine")
        .connectionBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if changed {
                    Button("Save") { save() }
                } else if fresh {
                    Button("Done") { model.sheet = nil }
                }
            }
        }
        .onAppear {
            draft = model.machine(machineID)
            port = String(draft?.port ?? 22)
        }
        .confirmationDialog("Remove this machine from all your devices?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove Machine", role: .destructive) {
                model.removeMachine(machineID)
                dismiss()
            }
        }
    }

    /// How the connection stands, with the steps of the setup when one ran.
    private func status(_ machine: MachineConfig) -> some View {
        let phase = model.session(machineID)?.phase ?? .idle
        let setup = model.setups[machineID] ?? MachineSetup()
        // A machine that cannot be reached says so, in place of the step that waits for it.
        let busy: String? = {
            if model.installingCore.contains(machineID) { return "Installing Herdr Core…" }
            switch phase {
            case .connected: return nil
            case .waiting(.needsLogin, _): return setup.now
            case .waiting: return nil
            default: return setup.now ?? "Connecting to \(machine.name)…"
            }
        }()
        return Section {
            ForEach(setup.done, id: \.self) { step in
                Label { Text(step) } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(SwiftUI.Color(theme.status.done))
                }
            }
            if let busy, phase != .connected {
                HStack(spacing: 12) { ProgressView(); Text(busy) }
            } else if setup.done.isEmpty || phase != .connected {
                HStack(spacing: 12) {
                    Image(systemName: phase == .connected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(SwiftUI.Color(phase == .connected ? theme.status.done : theme.status.blocked))
                    Text(model.statusText(machine))
                }
            }
            if case .waiting = phase, setup.now == nil {
                Button("Try Again") { model.session(machineID)?.reconnectNow() }
            }
        } footer: {
            if fresh || !setup.done.isEmpty || setup.needsPassword { Text(MachineSetup.explanation(for: machine.name)) }
        }
    }

    /// What the person can do about a machine that does not let the app in.
    @ViewBuilder private func help(_ machine: MachineConfig) -> some View {
        let setup = model.setups[machineID] ?? MachineSetup()
        if case .waiting(.needsLogin(let text), _) = model.session(machineID)?.phase ?? .idle {
            if text.lowercased().contains("host key") {
                Section {
                    Button("Trust the New Identity") { model.trustNewIdentity(of: machineID) }
                } footer: {
                    Text("A machine shows a new identity after its system was set up again. Trust it only if you know that is what happened.")
                }
            } else {
                Section {
                    SecureField("Password of \(machine.endpoint?.user ?? "the user")", text: $password)
                    Button("Sign In and Add the Key") {
                        model.signIn(to: machineID, password: password)
                        password = ""
                    }
                    .disabled(password.isEmpty || setup.now != nil)
                    if let reason = setup.error {
                        Label(reason, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(SwiftUI.Color(theme.status.error))
                    }
                } header: {
                    Text("Sign In Once")
                } footer: {
                    Text("Type the password of \(machine.endpoint?.user ?? "your account") on \(machine.name). Shellac uses it one time to add its key, and does not save it.")
                }
                AppKeySection()
            }
        }
    }

    /// The machine's saved details, which can be changed.
    private var details: some View {
        Section("Details") {
            LabeledContent("Name") { field(\.name) }
            LabeledContent("Address") {
                TextField("", text: address).keyboardType(.URL).multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            LabeledContent("User") { optionalField(\.user) }
            LabeledContent("Port") {
                TextField("22", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing)
            }
            LabeledContent("Core Session") { optionalField(\.session, prompt: "Default") }
        }
    }

    /// The address the app connects to. A machine added on a Mac can also have the name that
    /// Mac's SSH settings use for it, which stays as it is.
    private var address: Binding<String> {
        Binding(
            get: { draft?.hostName ?? draft?.sshHost ?? "" },
            set: { value in
                if draft?.hostName != nil { draft?.hostName = value } else { draft?.sshHost = value.isEmpty ? nil : value }
            }
        )
    }

    /// A text field for a required detail.
    private func field(_ key: WritableKeyPath<MachineConfig, String>) -> some View {
        TextField("", text: Binding(get: { draft?[keyPath: key] ?? "" }, set: { draft?[keyPath: key] = $0 }))
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
    }

    /// A text field for a detail that can be left empty.
    private func optionalField(_ key: WritableKeyPath<MachineConfig, String?>, prompt: String = "") -> some View {
        TextField(prompt, text: Binding(get: { draft?[keyPath: key] ?? "" }, set: { draft?[keyPath: key] = $0.isEmpty ? nil : $0 }))
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    /// The details as they would be saved.
    private var edited: MachineConfig? {
        guard var next = draft else { return nil }
        next.name = next.name.trimmingCharacters(in: .whitespaces)
        next.sshHost = next.sshHost?.trimmingCharacters(in: .whitespaces)
        next.hostName = next.hostName?.trimmingCharacters(in: .whitespaces)
        next.user = next.user?.trimmingCharacters(in: .whitespaces)
        let number = Int(port) ?? 22
        next.port = number == 22 ? nil : number
        return next
    }

    /// True when the person changed a detail and it can be saved.
    private var changed: Bool {
        guard let edited, let saved = model.machine(machineID) else { return false }
        return edited != saved && !edited.name.isEmpty && !(edited.sshHost ?? "").isEmpty && edited.hostName != ""
    }

    /// Saves the changed details.
    private func save() {
        guard let edited else { return }
        model.updateMachine(edited)
        draft = edited
    }
}
