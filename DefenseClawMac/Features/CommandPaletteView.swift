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

import SwiftUI

struct CommandPaletteView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    /// The list row that opens the command line (the TUI's `:`).
    private static let commandLineID = "\u{1F}command-line"

    @State private var search = ""
    @State private var category = "all"
    // The TUI's empty-query list starts with `doctor`, not `init`: two
    // reflexive Returns must not start an initialization.
    @State private var selectedID: String? = CommandRegistry.all.first { $0.arguments == ["doctor"] }?.id
        ?? CommandRegistry.all.first?.id
    @State private var extraArguments = ""
    @State private var commandLine = ""
    @State private var secretInput = ""
    @State private var output = ""
    @State private var exitCode: Int32?
    @State private var running = false
    @State private var parseError: String?
    @State private var pendingRun: PendingRun?

    /// One fully resolved run awaiting confirmation: what the dialog shows
    /// is exactly what runs.
    private struct PendingRun: Identifiable {
        let id = UUID()
        let generation: Int
        var title: String
        var binary: String
        var arguments: [String]
        var environment: [String: String]
        var standardInput: String?
        var category: String
        var risk: CommandRisk
        var mutation: Bool
        var refreshOnSuccess: Bool

        /// argv as shown: secrets redacted, hidden inputs named.
        var preview: String {
            let hidden = environment.keys.sorted().map { "\($0)=<hidden>" }
            let visible = CommandLineModel.maskedArguments([binary] + arguments).map(ShellQuoting.quote)
            return (hidden + visible).joined(separator: " ")
        }
    }

    private var commands: [CommandDefinition] {
        CommandRegistry.paletteCommands(
            supportedSetupCommands: appState.runtimeSetupCommands,
            supportedRuntimeCommands: appState.runtimeDiscoveryCommands,
            runtimeVersion: appState.installedRuntimeVersion,
            rootCommands: appState.availableRootCommands
        )
    }

    private var categories: [String] {
        ["all"] + Array(Set(commands.map(\.category))).sorted()
    }

    private var filtered: [CommandDefinition] {
        commands.filter { command in
            let categoryMatches = category == "all" || command.category == category
            let searchMatches = search.isEmpty ||
                "\(command.title) \(command.summary) \(command.category) \(command.usage)"
                    .localizedCaseInsensitiveContains(search)
            return categoryMatches && searchMatches
        }
    }

    private var selected: CommandDefinition? {
        commands.first { $0.id == selectedID }
    }

    /// The first words a typed command may use: the installed CLI's own
    /// command list, or — before the runtime has been probed — the commands
    /// the registry already names.
    private var rootCommands: Set<String> {
        appState.availableRootCommands
            ?? Set(CommandRegistry.all.filter { $0.binary == "defenseclaw" }.compactMap(\.arguments.first))
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 8) {
                TextField("Search \(commands.count) commands", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                Picker("Category", selection: $category) {
                    ForEach(categories, id: \.self) { value in
                        Text(value == "all" ? "All categories" : value.capitalized).tag(value)
                    }
                }
                .labelsHidden()
                .padding(.horizontal, 10)

                List(selection: $selectedID) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Type a command…", systemImage: "terminal")
                            .font(.callout.weight(.medium)).lineLimit(1)
                        Text("Run any defenseclaw command with its arguments")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .tag(Self.commandLineID)
                    ForEach(filtered) { command in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(command.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text(command.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .tag(command.id)
                    }
                }
                .listStyle(.sidebar)
                Text("\(filtered.count) of \(commands.count) commands")
                    .font(.caption2).foregroundStyle(.secondary).padding(.bottom, 8)
            }
            .navigationSplitViewColumnWidth(min: 250, ideal: 300)
        } detail: {
            if selectedID == Self.commandLineID {
                commandLineDetail
            } else if let command = selected {
                commandDetail(command).id(command.id)
            } else {
                DCEmptyState(title: "Select a command", message: "Search or choose a command from the list.", systemImage: "command")
            }
        }
        .frame(width: 860, height: 580)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .onChange(of: selectedID) {
            extraArguments = ""
            secretInput = ""
            output = ""
            exitCode = nil
            parseError = nil
        }
        .onChange(of: category) {
            if selectedID != Self.commandLineID, !filtered.contains(where: { $0.id == selectedID }) { selectedID = filtered.first?.id }
        }
        .onChange(of: search) {
            if selectedID != Self.commandLineID, !filtered.contains(where: { $0.id == selectedID }) { selectedID = filtered.first?.id }
        }
        // The TUI's command preview (screens/command_preview.py): the title
        // and summary follow the command's risk, and for a destructive,
        // secret-bearing or restart command (upgrade, rollback, gateway
        // stop, registry require…) the default button is Cancel, so a
        // reflexive Return never runs it.
        .alert(
            pendingRun.map { CommandLineModel.confirmationTitle($0.risk) } ?? "",
            isPresented: Binding(get: { pendingRun != nil }, set: { if !$0 { pendingRun = nil } }),
            presenting: pendingRun
        ) { run in
            let cancelDefault = CommandLineModel.cancelByDefault(binary: run.binary, arguments: run.arguments, risk: run.risk)
            if cancelDefault {
                Button("Cancel", role: .cancel) { pendingRun = nil }
                    .keyboardShortcut(.defaultAction)
                Button("Run Command", role: run.risk == .destructive ? .destructive : nil) { start(run) }
                    .disabled(run.mutation && !appState.installationMutationsAllowed)
            } else {
                Button("Run Command") { start(run) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(run.mutation && !appState.installationMutationsAllowed)
                Button("Cancel", role: .cancel) { pendingRun = nil }
            }
        } message: { run in
            Text(run.preview + "\n\n" + CommandLineModel.summary(
                binary: run.binary, arguments: run.arguments, category: run.category, risk: run.risk,
                installedVersion: appState.installedRuntimeVersion
            ))
        }
    }

    // MARK: - Registry entry

    @ViewBuilder
    private func commandDetail(_ command: CommandDefinition) -> some View {
        let extras = parsedExtraArguments ?? []
        let risk = command.risk(extraArguments: extras)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(command.title).font(.title2.weight(.semibold))
                    Text(command.summary).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Text(command.category.uppercased())
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }

            // Every entry takes extra arguments, as `<alias> <extra args>`
            // does on the TUI's command line (match_command); only an entry
            // that needs one requires them.
            VStack(alignment: .leading, spacing: 5) {
                Text(command.requiresSecretStandardInput ? "Credential environment name"
                     : (command.requiresInput ? "Arguments" : "Additional arguments (optional)"))
                    .font(.caption.weight(.semibold))
                TextField(command.usage.isEmpty ? "Additional arguments" : command.usage,
                          text: $extraArguments)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                if !command.usage.isEmpty {
                    Text(command.usage).font(.caption2).foregroundStyle(.secondary)
                }
                if command.requiresSecretStandardInput {
                    Text("Secret value").font(.caption.weight(.semibold)).padding(.top, 4)
                    SecureField("Secret value", text: $secretInput)
                        .textFieldStyle(.roundedBorder)
                        .privacySensitive()
                    Text("The secret is sent over standard input and is never included in the command preview or activity history.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let parseError {
                    Label(parseError, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Cisco.red)
                }
            }

            commandPreview(
                text: command.previewCommand(extraArguments: extras),
                binary: command.binary, arguments: command.arguments + extras,
                category: command.category, risk: risk
            )

            if command.requiresTerminal {
                Label("This command requires an interactive terminal session. Copy it and run it in Terminal.",
                      systemImage: "terminal")
                    .font(.caption).foregroundStyle(.secondary)
            }

            runOutput
            Spacer()
            HStack {
                // HIG: the sheet's help button, lower corner opposite Run;
                // it opens this command's reference.
                DocsHelpButton(
                    DocsLinks.command(binary: command.binary, arguments: command.arguments) ?? DocsLinks.topic(.commandReference)
                )
                Button {
                    copyToPasteboard(command.previewCommand(extraArguments: extras))
                } label: {
                    Label("Copy Command", systemImage: "doc.on.doc")
                }
                Spacer()
                if !command.requiresTerminal {
                    Button {
                        // SwiftUI can retain the previous row's Return action
                        // while switching selections. Resolve the visible command now.
                        guard let current = selected, !current.requiresTerminal else { return }
                        requestRun(current)
                    } label: {
                        Label(risk == .destructive ? "Review and Run" : "Run", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("palette-run-\(command.title)")
                    .tint(risk == .destructive ? Cisco.red : Cisco.blue)
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        running
                            || (command.changesState && !appState.installationMutationsAllowed)
                            || (command.requiresInput && extraArguments.trimmingCharacters(in: .whitespaces).isEmpty)
                            || (command.requiresSecretStandardInput && secretInput.isEmpty)
                    )
                }
            }
            if command.changesState, let reason = appState.installationReadOnlyReason {
                Label(reason, systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
    }

    /// The command, then what the TUI's preview says about it: risk,
    /// whether the gateway restarts, and the one-line summary.
    @ViewBuilder
    private func commandPreview(
        text: String, binary: String, arguments: [String], category: String, risk: CommandRisk
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Command").font(.caption.weight(.semibold))
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 8))
            Text("Risk \(risk.rawValue) · Restart \(CommandLineModel.restartEffect(risk: risk, arguments: arguments)) · "
                 + CommandLineModel.summary(binary: binary, arguments: arguments, category: category, risk: risk,
                                            installedVersion: appState.installedRuntimeVersion))
                .font(.caption2)
                .foregroundStyle(risk == .destructive ? Cisco.red : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var runOutput: some View {
        if running || exitCode != nil || !output.isEmpty {
            HStack {
                if running { ProgressView().controlSize(.small) }
                if let exitCode {
                    Image(systemName: exitCode == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(exitCode == 0 ? Cisco.green : Cisco.red)
                    Text(exitCode == 0 ? "Completed" : "Failed (exit \(exitCode))")
                        .font(.subheadline.weight(.semibold))
                } else {
                    Text("Running…").font(.subheadline)
                }
            }
            ScrollView {
                Text(output.isEmpty ? "Waiting for output…" : output)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var parsedExtraArguments: [String]? {
        try? CommandArgumentParser.parse(extraArguments)
    }

    private func requestRun(_ command: CommandDefinition) {
        let plan: CommandExecutionPlan
        do {
            plan = try executionPlan(for: command)
            parseError = nil
        } catch {
            parseError = error.localizedDescription
            return
        }
        // tui/app.py _submit_command_text: bare `setup` is the interactive
        // connector picker — the TUI opens its Setup panel instead of
        // running a subprocess that only prints help without a terminal.
        if command.binary == "defenseclaw", plan.arguments == ["setup"] {
            openSetupPanel()
            return
        }
        // wizard_secrets_to_env: a secret flag the CLI also reads from the
        // environment never stays in argv.
        let moved = command.requiresSecretStandardInput
            ? (arguments: plan.arguments, environment: [:])
            : CommandLineModel.secretsToEnvironment(plan.arguments)
        let extras = Array(plan.arguments.dropFirst(command.arguments.count))
        let risk = command.risk(extraArguments: extras)
        // The typed extras count: "config" + "set …" is a write.
        let mutation = command.changesState || command.isDestructive
            || !CommandLineModel.readsOnly(binary: command.binary, arguments: plan.arguments, registry: commands)
        guard !mutation || appState.installationMutationsAllowed else {
            parseError = appState.installationReadOnlyReason ?? "This installation is read-only."
            return
        }
        let run = PendingRun(
            generation: appState.installationGeneration,
            title: command.title, binary: command.binary, arguments: moved.arguments,
            environment: moved.environment, standardInput: plan.standardInput,
            category: command.category, risk: risk,
            mutation: mutation, refreshOnSuccess: mutation
        )
        if plan.standardInput != nil { secretInput = "" }
        if mutation { pendingRun = run } else { start(run) }
    }

    private func executionPlan(for command: CommandDefinition) throws -> CommandExecutionPlan {
        let extras = try CommandArgumentParser.parse(extraArguments)
        return try command.executionPlan(
            extraArguments: extras,
            secretInput: command.requiresSecretStandardInput ? secretInput : nil
        )
    }

    // MARK: - Command line (the TUI's `:`)

    private var typedCommand: Result<TypedCommand, CommandLineModel.ParseError>? {
        guard !commandLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        do {
            return .success(try CommandLineModel.parse(commandLine, rootCommands: rootCommands, registry: commands))
        } catch let error as CommandLineModel.ParseError {
            return .failure(error)
        } catch {
            return .failure(.init(message: error.localizedDescription))
        }
    }

    /// Why a typed command cannot run here, or nil. A terminal-only registry
    /// entry, the dashboard itself, and `keys set` (its value must travel on
    /// stdin — the "keys set" entry has the field for that).
    private func terminalOnlyReason(_ typed: TypedCommand) -> String? {
        if typed.binary == "defenseclaw", typed.arguments.first == "tui" {
            return "The terminal dashboard needs a terminal. This app shows the same panels."
        }
        if typed.binary == "defenseclaw", Array(typed.arguments.prefix(2)) == ["keys", "set"] {
            return "Use the “keys set” entry: it sends the value over standard input, never as an argument."
        }
        if let entry = CommandLineModel.registryEntry(binary: typed.binary, arguments: typed.arguments, registry: commands),
           entry.requiresTerminal {
            return "This command requires an interactive terminal session. Copy it and run it in Terminal."
        }
        return nil
    }

    @ViewBuilder
    private var commandLineDetail: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Type a command").font(.title2.weight(.semibold))
                Text("Any command of the installed DefenseClaw CLI, with its arguments — for example "
                     + "“defenseclaw rollback --yes”, “defenseclaw config migrate” or "
                     + "“defenseclaw uninstall --dry-run”. It runs directly, never through a shell, and is "
                     + "recorded in Activity.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("defenseclaw …", text: $commandLine)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit { requestTypedRun() }

            switch typedCommand {
            case .failure(let error):
                Label(error.message, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Cisco.red)
            case .success(let typed):
                commandPreview(text: typed.previewCommand, binary: typed.binary, arguments: typed.arguments,
                               category: typed.category, risk: typed.risk)
                if let reason = terminalOnlyReason(typed) {
                    Label(reason, systemImage: "terminal").font(.caption).foregroundStyle(.secondary)
                }
            case nil:
                EmptyView()
            }

            runOutput
            Spacer()
            HStack {
                DocsHelpButton(typedCommandDocs)
                Button {
                    if case .success(let typed)? = typedCommand { copyToPasteboard(typed.previewCommand) }
                } label: {
                    Label("Copy Command", systemImage: "doc.on.doc")
                }
                .disabled({ if case .success? = typedCommand { return false } else { return true } }())
                Spacer()
                Button {
                    requestTypedRun()
                } label: {
                    Label("Run", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(running || !typedCommandRunnable)
            }
            if case .success(let typed)? = typedCommand, typedCommandMutates(typed),
               let reason = appState.installationReadOnlyReason {
                Label(reason, systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(18)
    }

    /// The reference for the typed command, once it parses; the command
    /// reference until then.
    private var typedCommandDocs: DocsLink {
        if case .success(let typed)? = typedCommand,
           let link = DocsLinks.command(binary: typed.binary, arguments: typed.arguments) {
            return link
        }
        return DocsLinks.topic(.commandReference)
    }

    private func typedCommandMutates(_ typed: TypedCommand) -> Bool {
        !CommandLineModel.readsOnly(binary: typed.binary, arguments: typed.arguments, registry: commands)
    }

    private var typedCommandRunnable: Bool {
        guard case .success(let typed)? = typedCommand, terminalOnlyReason(typed) == nil else { return false }
        return !typedCommandMutates(typed) || appState.installationMutationsAllowed
    }

    private func requestTypedRun() {
        guard selectedID == Self.commandLineID, !running, typedCommandRunnable, case .success(let typed)? = typedCommand else { return }
        if typed.binary == "defenseclaw", typed.arguments == ["setup"] {
            openSetupPanel()
            return
        }
        let moved = CommandLineModel.secretsToEnvironment(typed.arguments)
        let run = PendingRun(
            generation: appState.installationGeneration,
            title: typed.registryTitle ?? typed.arguments.prefix(2).joined(separator: " "),
            binary: typed.binary, arguments: moved.arguments, environment: moved.environment,
            standardInput: nil, category: typed.category, risk: typed.risk,
            mutation: typedCommandMutates(typed), refreshOnSuccess: typedCommandMutates(typed)
        )
        if run.mutation { pendingRun = run } else { start(run) }
    }

    // MARK: - Running

    private func openSetupPanel() {
        appState.selectedPanel = .setup
        dismiss()
    }

    private func start(_ run: PendingRun) {
        pendingRun = nil
        guard !running else { return }
        guard run.generation == appState.installationGeneration,
              !run.mutation || appState.installationMutationsAllowed else {
            parseError = "The installation changed. Review the command again."
            return
        }
        running = true
        output = ""
        exitCode = nil
        // The Activity entry is looked up by this run's own id: the selected
        // entry moves to whatever command starts next.
        let runID = UUID()
        Task {
            let result = await appState.runCommand(
                runID: runID,
                title: run.title,
                binary: run.binary,
                arguments: run.arguments,
                standardInput: run.standardInput,
                environment: run.environment,
                mutation: run.mutation,
                category: run.category,
                origin: "Command Palette",
                refreshOnSuccess: run.refreshOnSuccess
            )
            output = appState.activity.entries.first(where: { $0.id == runID })?.output ?? ""
            if output.isEmpty { output = result.output }
            exitCode = result.exitCode
            running = false
        }
    }
}
