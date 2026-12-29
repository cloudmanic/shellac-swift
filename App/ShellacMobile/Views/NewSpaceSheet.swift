//
// NewSpaceSheet.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftUI

/// Creates a space: a name, a project, a machine and a folder on that machine.
struct NewSpaceSheet: View {
    @EnvironmentObject private var model: MobileModel
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    /// The project the space goes in, when the sheet was opened from a project.
    let project: String?
    @State private var name = ""
    @State private var projectName = ""
    @State private var machineID = ""
    @State private var folder = "~"
    @State private var error: String?
    @State private var working = false
    @State private var browsing = false

    var body: some View {
        let connected = model.session(machineID)?.phase == .connected
        let ready = !name.trimmingCharacters(in: .whitespaces).isEmpty && !folder.isEmpty && connected && !working
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $name, prompt: Text("my-app"))
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    if project == nil {
                        LabeledContent("Project") {
                            HStack(spacing: 10) {
                                TextField("Project", text: $projectName, prompt: Text("Optional"))
                                    .multilineTextAlignment(.trailing)
                                    .textInputAutocapitalization(.never)
                                if !model.projectNames.isEmpty {
                                    Menu {
                                        ForEach(model.projectNames, id: \.self) { existing in Button(existing) { projectName = existing } }
                                    } label: {
                                        Image(systemName: "chevron.up.chevron.down")
                                    }
                                    .accessibilityLabel("Choose a Project")
                                }
                            }
                        }
                    }
                } footer: {
                    Text(project.map { "This space goes in the \($0) project. A space holds the tabs and terminals for one piece of work." }
                        ?? "A space holds the tabs and terminals for one piece of work.")
                }
                Section {
                    // A project can have spaces on several machines, so the machine is always asked.
                    Picker("Machine", selection: $machineID) {
                        ForEach(model.machines) { Text($0.name).tag($0.id) }
                    }
                    LabeledContent("Folder") {
                        HStack(spacing: 10) {
                            TextField("Folder", text: $folder, prompt: Text("~/code/my-app"))
                                .font(.system(.body, design: .monospaced))
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button { browsing = true } label: { Image(systemName: "folder") }
                                .buttonStyle(.borderless)
                                .disabled(!connected)
                                .accessibilityLabel("Browse Folders")
                        }
                    }
                } footer: {
                    if !connected, let machine = model.machine(machineID) {
                        Text("\(machine.name) is not connected.").foregroundStyle(SwiftUI.Color(theme.status.blocked))
                    }
                }
                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(SwiftUI.Color(theme.status.error)) }
                }
            }
            .navigationTitle("New Space")
            .connectionBar()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else { Button("Create") { create() }.disabled(!ready) }
                }
            }
            .navigationDestination(isPresented: $browsing) {
                FolderBrowser(session: model.session(machineID), start: folder) { chosen in
                    folder = chosen
                    // A space is most often named after its folder.
                    if name.isEmpty { name = (chosen as NSString).lastPathComponent }
                }
            }
            .onAppear {
                projectName = project ?? ""
                if machineID.isEmpty {
                    let connected = model.machines.first { model.session($0.id)?.phase == .connected }
                    machineID = model.selection?.machineID ?? connected?.id ?? model.machines.first?.id ?? ""
                }
            }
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

/// Picks a folder on a machine by looking through its folders. The folders are listed
/// through Core, so every machine works the same.
private struct FolderBrowser: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let session: MachineSession?
    /// Where to start: the folder that is in the field now.
    let start: String
    let choose: (String) -> Void
    @State private var path = ""
    @State private var folders: [String] = []
    @State private var loading = true
    @State private var failed = false
    @State private var showHidden = false

    var body: some View {
        List {
            if path != "/" && !path.isEmpty {
                Button { go(to: (path as NSString).deletingLastPathComponent) } label: {
                    Label("Folder Above", systemImage: "arrow.up").foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                }
            }
            let shown = folders.filter { showHidden || !$0.hasPrefix(".") }
            if shown.isEmpty && !loading {
                Text(failed ? "This folder could not be read." : "No folders in here.")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            ForEach(shown, id: \.self) { name in
                Button { go(to: (path as NSString).appendingPathComponent(name)) } label: {
                    Label(name, systemImage: "folder").foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                }
            }
            Section { Toggle("Hidden Folders", isOn: $showHidden) }
        }
        .overlay { if loading { ProgressView() } }
        .navigationTitle(path.isEmpty ? "Folders" : (path as NSString).lastPathComponent)
        .connectionBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Choose") {
                    choose(path)
                    dismiss()
                }
                .disabled(path.isEmpty)
            }
            ToolbarItem(placement: .bottomBar) {
                Text(path)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .task { await open() }
    }

    /// Finds the real path of the starting folder on the machine. A folder that does not
    /// exist starts at the home folder.
    private func open() async {
        guard let session, path.isEmpty else { return }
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
