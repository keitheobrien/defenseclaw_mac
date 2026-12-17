// Copyright 2026 Cisco Systems, Inc. and its affiliates
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// SPDX-License-Identifier: Apache-2.0

// The Sandboxes panel's sheets: a new run (the TUI's n, SandboxLaunchScreen),
// the caller's own policy on a managed computer (the TUI's e) and the undo
// preview (the TUI's U). The run is composed here and copied for Terminal,
// never started by the app: a harness session needs a terminal of its own.

import AppKit
import SwiftUI

/// "New run…": the TUI's launch dialog. It builds the exact
/// `defenseclaw sandbox run …` command line (SandboxLaunchValues.build) and
/// offers it to paste in a terminal, in the project folder.
struct SandboxLaunchSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    /// The harnesses the form offers (sandbox_launch.harness_choices).
    let choices: [SandboxHarness]
    /// The backends set up, the configured one first; a picker only with
    /// more than one (SandboxLaunchValues.backendChoices).
    let backends: [String]
    /// Why every run works on a copy (the gateway's compute driver mounts
    /// no host folders): the copy box is then ticked and locked.
    let copyOnlyNote: String
    let reviewRemoval: (SandboxRow) -> Void

    @State private var values: SandboxLaunchValues
    @State private var pickedBackend: String
    @State private var generation: Int?
    @State private var notice = ""

    init(choices: [SandboxHarness], backends: [String], defaultFolder: String, copyOnlyNote: String,
         reviewRemoval: @escaping (SandboxRow) -> Void) {
        self.reviewRemoval = reviewRemoval
        self.choices = choices
        self.backends = backends
        self.copyOnlyNote = copyOnlyNote
        var initial = SandboxLaunchValues()
        initial.harness = choices.first?.name ?? ""
        initial.folder = defaultFolder
        initial.profile = SandboxLaunchValues.packDefault
        initial.copy = !copyOnlyNote.isEmpty
        _values = State(initialValue: initial)
        _pickedBackend = State(initialValue: backends.first ?? "")
    }

    private var selectionCurrent: Bool { generation == appState.installationGeneration }

    /// The values as the argv is built from them: a locked copy box counts
    /// as ticked, and the configured backend adds no --backend.
    private var effective: SandboxLaunchValues {
        var out = values
        out.copy = values.copy || !copyOnlyNote.isEmpty
        out.backend = SandboxLaunchValues.pickedBackend(pickedBackend, choices: backends)
        return out
    }

    private var built: Result<SandboxLaunch, SandboxLaunchError> {
        do {
            return .success(try effective.build())
        } catch let error as SandboxLaunchError {
            return .failure(error)
        } catch {
            return .failure(SandboxLaunchError(message: error.localizedDescription))
        }
    }

    /// The sandbox that already mounts the folder live, when this run would
    /// mount it too: a folder takes one live mount, so the daemon would
    /// refuse the run (sandbox_panel._resolve_live_mount).
    private var mountHolder: SandboxRow? {
        guard !effective.copy, case .success(let launch) = built else { return nil }
        return appState.sandbox.liveMountHolder(folder: launch.folder)
    }

    private var problem: String {
        if choices.isEmpty { return "No harness may run: \(sandboxAdminMessage)." }
        if values.folder.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Choose the project folder the agent may see (not your home folder)."
        }
        if case .failure(let error) = built { return error.sentence }
        if let holder = mountHolder {
            return "\(holder.name) already mounts this folder. Only one sandbox can edit it live."
        }
        return ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New sandboxed run").font(.title2.weight(.semibold))
            Text("A harness session needs a terminal of its own, so the app composes the command and you paste it "
                + "in Terminal. The agent sees only the project folder.")
                .font(.callout).foregroundStyle(.secondary)
            if !selectionCurrent, generation != nil {
                Text("The selected installation changed. Close and reopen this form.").foregroundStyle(Cisco.orange)
            }
            if !problem.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Cisco.orange).textSelection(.enabled)
            }
            if !choices.isEmpty { form }
            if let holder = mountHolder {
                HStack {
                    Button("Work on a copy") { values.copy = true }
                    Button("Copy connect command") { copyCommand(connecting: holder.name) }
                        .disabled(!SandboxCommands.validName(holder.name))
                    Button("Delete existing sandbox…", role: .destructive) {
                        reviewRemoval(holder)
                        dismiss()
                    }
                    .disabled(!SandboxCommands.validName(holder.name))
                }
                .disabled(!selectionCurrent || !appState.sandboxActionsAvailable)
            }
            if case .success(let launch) = built, mountHolder == nil, !choices.isEmpty {
                Text(launch.terminalCommand(quote: ShellQuoting.quote))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 6))
            }
            if !notice.isEmpty { Text(notice).font(.caption).foregroundStyle(.secondary) }
            if let reason = appState.installationReadOnlyReason {
                Label(reason, systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                DocsHelpButton(DocsLinks.topic(.sandboxFirstSession))
                Button("Close", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Copy for Terminal") { copyCommand() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!problem.isEmpty || !selectionCurrent || !appState.installationMutationsAllowed)
                    .help("Copies the command; paste it in Terminal. The harness gets that terminal.")
            }
        }
        .padding(20)
        .frame(width: 620)
        .onAppear { generation = appState.installationGeneration }
    }

    private var form: some View {
        Form {
            Picker("Harness", selection: $values.harness) {
                ForEach(choices) { Text($0.label).tag($0.name) }
            }
            if !backends.isEmpty {
                Picker("Sandbox backend", selection: $pickedBackend) {
                    ForEach(backends, id: \.self) { Text(SandboxBackend.label($0)).tag($0) }
                }
            }
            HStack {
                TextField("Project folder", text: $values.folder, prompt: Text("a project folder, e.g. ~/code/myapp"))
                Button("Choose…") { chooseFolder() }
            }
            TextField("Name (optional)", text: $values.name, prompt: Text("<folder>-<random>"))
            Picker("Network profile", selection: $values.profile) {
                ForEach([SandboxLaunchValues.packDefault] + SandboxLaunchValues.profiles, id: \.self) { Text($0).tag($0) }
            }
            Toggle("Work on a copy (untrusted repository or task)", isOn: $values.copy)
                .disabled(!copyOnlyNote.isEmpty)
            if !copyOnlyNote.isEmpty {
                Text(copyOnlyNote).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(effective.copy
                     ? "Changes stay in the copy until you bring them back."
                     : "A live mount lets the agent edit the original files immediately.")
                DocsLearnMoreLink(.sandboxFirstSession, title: "How file changes work")
            }.font(.caption)
            Toggle("Keep the harness's own permission prompts (--safe)", isOn: $values.safe)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        values.folder = url.path
    }

    /// Copy the command for the selected installation, as
    /// RuntimeFeatureActionSheet does for its terminal actions: the located
    /// CLI with its DEFENSECLAW_HOME and DEFENSECLAW_CONFIG, after `cd` to
    /// the project folder. Every word is shell-quoted; nothing is executed.
    private func copyCommand(connecting name: String? = nil) {
        guard selectionCurrent, appState.installationMutationsAllowed,
              name == nil ? problem.isEmpty : appState.sandboxActionsAvailable,
              case .success(let launch) = built else { return }
        let context = appState.installationContext
        let capturedGeneration = appState.installationGeneration
        let cli = appState.cli
        Task { @MainActor in
            guard let binary = await cli.locateBinary(named: "defenseclaw"),
                  capturedGeneration == appState.installationGeneration else {
                notice = "The selected runtime is unavailable, or the installation changed."
                return
            }
            let program = ["env", "DEFENSECLAW_HOME=\(context.homeRoot.path)", "DEFENSECLAW_CONFIG=\(context.configURL.path)", binary]
            if let name {
                guard mountHolder?.name == name, SandboxCommands.validName(name), appState.sandboxActionsAvailable else { return }
                copyToPasteboard((program + ["sandbox", "connect", name]).map(ShellQuoting.quote).joined(separator: " "))
                notice = "Paste in Terminal to resume \(name)."
                return
            }
            guard problem.isEmpty, appState.installationMutationsAllowed else { return }
            copyToPasteboard(launch.terminalCommand(program: program, quote: ShellQuoting.quote))
            notice = "Copied for the selected installation. Paste it in Terminal; the harness gets that terminal, "
                + "and the sandbox appears here once it starts."
        }
    }
}

/// "Your policy…" on a managed computer: the caller's own sandbox policy as
/// the daemon explains it (the TUI's e, "Your sandbox policy on this
/// computer"). Read only.
struct SandboxPolicySheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var answered = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your sandbox policy on this computer").font(.title2.weight(.semibold))
            let chip = appState.sandbox.policyChip()
            if !chip.isEmpty {
                Label(chip, systemImage: "circle.fill").font(.callout).foregroundStyle(Cisco.orange)
            }
            if let explain = appState.sandboxManagedExplain {
                ScrollView { KeyValueGrid(pairs: explain.pairs()) }
                    .frame(minHeight: 220, maxHeight: 420)
                if !answered {
                    Text("The DefenseClaw daemon did not answer with the policy just now; this is the last one it gave.")
                        .font(.caption).foregroundStyle(Cisco.orange)
                }
            } else if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Reading your policy…").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text("Your organization has not published a sandbox policy for this account.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("As the DefenseClaw daemon explains it for your account; your organization sets it. "
                + "In Terminal: defenseclaw sandbox policy explain")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                DocsHelpButton(DocsLinks.topic(.sandboxAdminControls))
                Button("Refresh") { Task { await reload() } }.disabled(loading)
                if loading { ProgressView().controlSize(.small) }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
        .task { await reload() }
    }

    private func reload() async {
        loading = true
        answered = await appState.loadSandboxManagedExplain()
        loading = false
    }
}

/// The sandbox an undo was asked for (the sheet's item).
struct SandboxUndoRequest: Identifiable {
    let row: SandboxRow
    var id: String { row.name }
}

/// "Undo…": what undo would change, read with `sandbox undo NAME --preview`
/// before anything is asked (the TUI shows the daemon's preview in its
/// confirmation), then the destructive choice. Nothing is offered when the
/// preview says there is nothing to put back, or when it could not be read.
struct SandboxUndoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let row: SandboxRow
    /// Runs the read-only preview through the app's recorded command path.
    let preview: () async -> CLIResult
    /// Runs the undo itself.
    let undo: () -> Void

    @State private var loading = true
    @State private var text = ""
    @State private var failed = false

    init(row: SandboxRow, preview: @escaping () async -> CLIResult, undo: @escaping () -> Void) {
        self.row = row
        self.preview = preview
        self.undo = undo
    }

    private var nothingToUndo: Bool { !failed && SandboxCommands.undoPreviewIsEmpty(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Undo \(row.name)?").font(.title2.weight(.semibold))
            Text(explanation).font(.callout).foregroundStyle(.secondary)
            if loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Reading what undo would change…").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                if failed {
                    Label("The preview could not be read, so undo is not offered here. Nothing was changed.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Cisco.orange)
                }
                ScrollView {
                    Text(text.isEmpty ? "The preview printed nothing." : text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 80, maxHeight: 280)
                .padding(8)
                .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 6))
            }
            HStack {
                DocsHelpButton(DocsLinks.topic(.sandboxUndo))
                Button(nothingToUndo || failed ? "Close" : "Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !loading, !failed, !nothingToUndo {
                    Button(row.copyMode ? "Revert the apply" : "Undo everything", role: .destructive) {
                        dismiss()
                        undo()
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 620)
        .task {
            let result = await preview()
            text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            failed = !result.succeeded
            loading = false
        }
    }

    private var explanation: String {
        let project = row.project.isEmpty ? "the project folder" : row.project
        if row.copyMode {
            return "Reverts the last `pull --apply` of \(row.name) in \(project). Edits you made since stay; "
                + "if one changed the same files, nothing is reverted and Activity says why."
        }
        return "Puts \(project) back to its pre-session snapshot. The sandbox is stopped first (a detached run still "
            + "going ends; its log is kept). Activity lists what undo cannot restore."
    }
}
