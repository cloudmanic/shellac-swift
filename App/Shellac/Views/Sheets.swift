//
// Sheets.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// The common frame of a sheet: a title, the form, and Cancel / confirm buttons.
struct SheetFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var subtitle: String?
    let confirm: String
    var canConfirm = true
    var working = false
    var error: String?
    let onConfirm: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.semibold))
                if let subtitle {
                    Text(subtitle).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            content
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirm, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm || working)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}

/// Shows one picture large. The sheet is as big as the picture needs, up to most of the screen.
struct PictureSheet: View {
    @Environment(\.dismiss) private var dismiss
    let picture: PicturePreview

    var body: some View {
        let size = Self.fit(picture.image.size)
        VStack(spacing: 0) {
            Image(nsImage: picture.image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size.width, height: size.height)
                .padding(14)
            Divider()
            HStack {
                Text(picture.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                if picture.loading { ProgressView().controlSize(.small) }
                Spacer()
                Button("Open in Preview") { Self.openInViewer(picture.image) }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
            // Escape closes the sheet too.
            .background(Button("") { dismiss() }.keyboardShortcut(.cancelAction).opacity(0))
        }
    }

    /// The size to show a picture at: its own size when it fits, else scaled down to the
    /// room on the screen. A tiny picture is not blown up past twice its size.
    static func fit(_ natural: CGSize) -> CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let room = CGSize(width: max(screen.width * 0.8, 400), height: max(screen.height * 0.75, 300))
        guard natural.width > 0, natural.height > 0 else { return CGSize(width: 400, height: 300) }
        // A large picture is scaled down to the room; a small one may grow, to twice its size at most.
        let scale = min(room.width / natural.width, room.height / natural.height, max(1, min(2, 320 / natural.width)))
        return CGSize(width: natural.width * scale, height: natural.height * scale)
    }

    /// Opens the picture in the Mac's picture viewer, from a copy in the temporary folder.
    static func openInViewer(_ image: NSImage) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-picture-\(abs(png.hashValue)).png")
        guard (try? png.write(to: url)) != nil else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Asks for one line of text.
struct TextPromptSheet: View {
    @Environment(\.dismiss) private var dismiss
    let prompt: TextPrompt
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SheetFrame(title: prompt.title, subtitle: prompt.message.isEmpty ? nil : prompt.message, confirm: prompt.confirm, canConfirm: !trimmed.isEmpty, onConfirm: submit) {
            TextField(prompt.placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
        }
        .onAppear {
            text = prompt.initial
            focused = true
        }
    }

    /// What was typed, without spaces at the ends.
    private var trimmed: String { text.trimmingCharacters(in: .whitespaces) }

    /// Hands the text to the prompt and closes the sheet. It reads the text when it runs,
    /// because the Return key can call a copy of this action made before the last keystroke.
    private func submit() {
        let value = trimmed
        guard !value.isEmpty else { return }
        prompt.action(value)
        dismiss()
    }
}

/// Creates a space: a name, a project, a machine and a folder on that machine. A field
/// is left out when the place the sheet was opened from already answers it.
struct NewSpaceSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let project: String?
    @State private var name = ""
    @State private var projectName = ""
    @State private var machineID = ""
    @State private var folder = "~"
    @State private var working = false
    @State private var error: String?
    /// True when the sheet was opened from a machine, so the machine is not asked for.
    @State private var machineGiven = false
    @State private var browsing = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        let ready = !name.trimmingCharacters(in: .whitespaces).isEmpty && !folder.isEmpty && model.session(machineID)?.phase == .connected
        SheetFrame(
            title: "New Space",
            subtitle: project.map { "This space goes in the \($0) project. A space holds the tabs and terminals for one piece of work, usually one repository." }
                ?? "A space holds the tabs and terminals for one piece of work, usually one repository.",
            confirm: "Create", canConfirm: ready, working: working, error: error, onConfirm: create
        ) {
            Form {
                TextField("Name", text: $name, prompt: Text("Web App")).focused($nameFocused)
                if project == nil {
                    HStack {
                        TextField("Project", text: $projectName, prompt: Text("Optional"))
                        if !model.projectNames.isEmpty {
                            Menu {
                                ForEach(model.projectNames, id: \.self) { p in Button(p) { projectName = p } }
                            } label: { Image(systemName: "chevron.down") }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                    }
                }
                if !machineGiven, model.machines.count > 1 {
                    Picker("Machine", selection: $machineID) {
                        ForEach(model.machines) { machine in
                            Text(model.session(machine.id)?.phase == .connected ? machine.name : "\(machine.name) (not connected)").tag(machine.id)
                        }
                    }
                }
                LabeledContent("Folder") {
                    HStack(spacing: 6) {
                        TextField("", text: $folder, prompt: Text("~/code/my-app")).labelsHidden().font(.system(.body, design: .monospaced))
                        Button("Browse…") { browsing = true }
                            .disabled(model.session(machineID)?.phase != .connected)
                            .popover(isPresented: $browsing, arrowEdge: .trailing) {
                                FolderBrowser(session: model.session(machineID), machineName: model.machine(machineID)?.name ?? "", start: folder) { chosen in
                                    folder = chosen
                                    // A space is most often named after its folder.
                                    if name.trimmingCharacters(in: .whitespaces).isEmpty { name = (chosen as NSString).lastPathComponent }
                                    browsing = false
                                }
                            }
                    }
                }
            }
            .formStyle(.columns)
        }
        .onAppear {
            projectName = project ?? ""
            machineGiven = model.newSpaceMachine != nil
            machineID = model.newSpaceMachine ?? model.selection?.machineID ?? model.machines.first?.id ?? ""
            model.newSpaceMachine = nil
            nameFocused = true
        }
    }

    /// Checks the folder exists on the machine, then creates the space there.
    private func create() {
        guard let session = model.session(machineID) else { return }
        working = true
        error = nil
        let wanted = folder.trimmingCharacters(in: .whitespaces)
        Task {
            defer { working = false }
            do {
                // The machine resolves `~` and symlinks, so the saved folder is the real path there.
                let script = #"p="$1"; case "$p" in "~") p="$HOME";; "~/"*) p="$HOME/${p#\~/}";; esac; cd -- "$p" && pwd"#
                let result = try await session.exec(argv: ["sh", "-c", script, "sh", wanted])
                let resolved = result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard result.succeeded, resolved.hasPrefix("/") else {
                    error = "The folder “\(wanted)” does not exist on \(model.machine(machineID)?.name ?? "that machine")."
                    return
                }
                model.createSpace(
                    machineID: machineID,
                    name: name.trimmingCharacters(in: .whitespaces),
                    project: projectName.trimmingCharacters(in: .whitespaces),
                    cwd: resolved
                )
                dismiss()
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }
}

/// Adds a machine reached over SSH, then shows the steps of its setup.
struct AddMachineSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    /// The machine that was added, once the form is done.
    @State private var added: String?
    @FocusState private var hostFocused: Bool

    var body: some View {
        if let added {
            MachineSetupSheet(machineID: added)
        } else {
            form
        }
    }

    /// The form that asks where the machine is.
    private var form: some View {
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        let valid = !trimmedHost.isEmpty && !trimmedHost.hasPrefix("-") && !trimmedHost.contains(" ")
        let shown = name.trimmingCharacters(in: .whitespaces)
        return SheetFrame(
            title: "Add Machine",
            subtitle: MachineSetup.explanation(for: "the machine") + " If the machine has no Herdr Core, Shellac installs it there.",
            confirm: "Add", canConfirm: valid
        ) {
            added = model.addMachine(name: shown.isEmpty ? trimmedHost : shown, sshHost: trimmedHost).id
        } content: {
            Form {
                LabeledContent("SSH Host") {
                    TextField("", text: $host, prompt: Text("user@host or an SSH alias")).labelsHidden()
                        .font(.system(.body, design: .monospaced))
                        .focused($hostFocused)
                }
                TextField("Name", text: $name, prompt: Text(trimmedHost.isEmpty ? "Optional" : trimmedHost))
            }
            .formStyle(.columns)
        }
        .onAppear { hostFocused = true }
    }
}

/// Shows how the setup of a machine stands: what the app did, what it does now, and a
/// password box when the app cannot get in by itself.
struct MachineSetupSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let machineID: String
    @State private var password = ""
    @FocusState private var passwordFocused: Bool

    var body: some View {
        let machine = model.machine(machineID)
        let name = machine?.name ?? "the machine"
        let phase = model.session(machineID)?.phase ?? .idle
        let setup = model.setups[machineID] ?? MachineSetup()
        let now = model.cores.working[machineID] ?? Self.waiting(phase, setup: setup, name: name)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(phase == .connected ? "\(name) Is Ready" : "Setting Up \(name)").font(.title3.weight(.semibold))
                Text(MachineSetup.explanation(for: name))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(setup.done, id: \.self) { step in
                    Label { Text(step).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                }
                if let now {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(now).foregroundStyle(.secondary)
                    }
                }
            }
            if setup.needsPassword, phase != .connected { passwordBox(machine, name: name) }
            if let error = setup.error ?? model.cores.failures[machineID] {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if case .waiting(.needsLogin(let text), _) = phase, text.lowercased().contains("host key") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A machine shows a new identity after its system was set up again. Trust it only if you know that is what happened.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Trust the New Identity") { model.trustNewIdentity(of: machineID) }
                }
            }
            HStack {
                Spacer()
                if phase == .connected {
                    Button("Done") { close() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Close") { close() }.keyboardShortcut(.cancelAction)
                    if setup.needsPassword {
                        Button("Sign In") { signIn() }.keyboardShortcut(.defaultAction).disabled(password.isEmpty)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 460)
        .onChange(of: setup.needsPassword, initial: true) { _, needed in if needed { passwordFocused = true } }
    }

    /// The question for the person's password, with what the app does with it.
    private func passwordBox(_ machine: MachineConfig?, name: String) -> some View {
        let user = machine?.endpoint?.user ?? "your account"
        return VStack(alignment: .leading, spacing: 8) {
            Text("This Mac's own SSH key did not get in to \(name). Type the password of \(user) on \(name). Shellac uses it one time to add its key, and does not save it.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            SecureField("Password of \(user)", text: $password)
                .textFieldStyle(.roundedBorder)
                .focused($passwordFocused)
                .onSubmit { signIn() }
        }
    }

    /// What the app does right now, or nil when it waits for the person. A machine that
    /// cannot be reached says so, in place of the step that waits for it.
    private static func waiting(_ phase: ConnectionPhase, setup: MachineSetup, name: String) -> String? {
        switch phase {
        case .connected: return nil
        case .connecting, .idle: return setup.now ?? "Connecting to \(name)…"
        case .waiting(let failure, _):
            switch failure {
            case .needsLogin: return setup.now
            case .coreMissing: return "Installing Herdr Core on \(name)…"
            case .unreachable(let text), .other(let text): return "Trying to reach \(name)… (\(text))"
            }
        }
    }

    /// Signs in with the typed password, which is then cleared.
    private func signIn() {
        guard !password.isEmpty else { return }
        model.signIn(to: machineID, password: password)
        password = ""
    }

    /// Closes the sheet. The setup goes on by itself when it is not done.
    private func close() {
        model.closeSetup(machineID)
        dismiss()
    }
}

/// Picks a folder on a machine by looking through its folders, the way a file dialog
/// does on this Mac. The folders are listed through Core, so a remote machine works the same.
struct FolderBrowser: View {
    let session: MachineSession?
    let machineName: String
    /// Where to start: the folder that is in the field now.
    let start: String
    let choose: (String) -> Void

    @State private var path = ""
    @State private var folders: [String] = []
    @State private var loading = true
    @State private var failed = false
    @State private var showHidden = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { go(to: (path as NSString).deletingLastPathComponent) } label: { Image(systemName: "chevron.up") }
                    .disabled(path == "/" || path.isEmpty)
                    .help("Go to the folder above")
                VStack(alignment: .leading, spacing: 1) {
                    Text(path == "/" ? "/" : (path as NSString).lastPathComponent).font(.headline).lineLimit(1)
                    Text("\(machineName) · \(path)").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 0)
                if loading { ProgressView().controlSize(.small) }
            }
            .padding(12)
            Divider()
            let shown = folders.filter { showHidden || !$0.hasPrefix(".") }
            if shown.isEmpty {
                Text(loading ? "" : failed ? "This folder could not be read." : "No folders in here.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shown, id: \.self) { name in
                    Label(name, systemImage: "folder")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { go(to: path == "/" ? "/" + name : path + "/" + name) }
                }
                .listStyle(.inset)
            }
            Divider()
            HStack {
                Toggle("Hidden folders", isOn: $showHidden).toggleStyle(.checkbox).font(.callout)
                Spacer()
                Button("Choose This Folder") { choose(path) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(path.isEmpty || failed)
            }
            .padding(12)
        }
        .frame(width: 380, height: 420)
        .task { await open() }
    }

    /// Finds the real path of the starting folder on the machine. A folder that does not
    /// exist starts at the home folder.
    private func open() async {
        guard let session else { return }
        let script = #"p="$1"; case "$p" in "~") p="$HOME";; "~/"*) p="$HOME/${p#\~/}";; esac; cd -- "$p" 2>/dev/null || cd; pwd"#
        let result = try? await session.exec(argv: ["sh", "-c", script, "sh", start.trimmingCharacters(in: .whitespaces)])
        let resolved = result?.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        go(to: resolved.hasPrefix("/") ? resolved : "/")
    }

    /// Shows another folder.
    private func go(to next: String) {
        guard let session else { return }
        let target = next.isEmpty ? "/" : next
        path = target
        loading = true
        Task {
            let found = try? await FileBrowser.list(folders: [target], session: session)
            // An answer for a folder the person has already left is dropped.
            guard path == target else { return }
            let entries = found?[target] ?? nil
            failed = entries == nil
            folders = (entries ?? []).filter(\.isDirectory).map(\.name)
            loading = false
        }
    }
}

/// Creates a git worktree as a child of a space.
struct NewWorktreeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let parent: SpaceRef
    @State private var branch = ""
    @State private var base = ""
    @State private var branches: [String] = []
    @State private var notARepo = false
    @State private var working = false
    @State private var error: String?
    @FocusState private var branchFocused: Bool

    var body: some View {
        let trimmed = branch.trimmingCharacters(in: .whitespaces)
        let exists = branches.contains(trimmed)
        SheetFrame(
            title: "New Worktree",
            subtitle: notARepo
                ? "This space's folder is not inside a git repository."
                : "A worktree is a second checkout of the same repository on its own branch. It is created in ~/.shellac/worktrees on the machine.",
            confirm: "Create", canConfirm: WorktreeService.isValidBranch(trimmed) && !notARepo, working: working, error: error, onConfirm: create
        ) {
            Form {
                LabeledContent("Branch") {
                    TextField("", text: $branch, prompt: Text("feature/my-change")).labelsHidden().focused($branchFocused)
                        .font(.system(.body, design: .monospaced))
                }
                if exists {
                    LabeledContent("") { Text("This branch exists and will be checked out.").font(.callout).foregroundStyle(.secondary) }
                } else {
                    Picker("Start From", selection: $base) {
                        Text("Current commit").tag("")
                        ForEach(branches, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            .formStyle(.columns)
            .disabled(notARepo)
        }
        .onAppear { branchFocused = true }
        .task { await loadBranches() }
    }

    /// Reads the repository's branches for the picker, and notices when there is no repository.
    private func loadBranches() async {
        guard let session = model.session(parent.machineID), let space = model.space(parent) else { return }
        let service = WorktreeService(session: session)
        guard let root = await service.repoRoot(for: space.cwd) else {
            notARepo = true
            return
        }
        branches = (try? await service.branches(repoRoot: root)) ?? []
    }

    /// Creates the worktree and its space.
    private func create() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                try await model.createWorktree(parent: parent, branch: branch.trimmingCharacters(in: .whitespaces), base: base.isEmpty ? nil : base)
                dismiss()
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }
}
