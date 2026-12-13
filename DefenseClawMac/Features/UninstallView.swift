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

// Settings ▸ Connection: the TUI's uninstall chooser (Overview `X`,
// tui/screens/uninstall.py) and `defenseclaw rollback`.

import SwiftUI

struct UninstallSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    // uninstall.py default_action_id: the preview, which changes nothing.
    @State private var choice: UninstallChoice = .dryRun
    @State private var options = UninstallOptions()
    @State private var confirming = false
    @State private var running = false
    @State private var result: CLIResult?

    private var dataDirectory: String {
        (appState.installationContext.dataDirectory.path as NSString).abbreviatingWithTildeInPath
    }

    private var arguments: [String] { UninstallPlan.arguments(choice: choice, options: options) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Uninstall DefenseClaw")
                .font(.title2.weight(.semibold))
            Text("Preview the plan, or uninstall. The default is preview only.")
                .foregroundStyle(.secondary)

            Picker("Action", selection: $choice) {
                ForEach(UninstallChoice.allCases) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.label)
                        Text(item.detail(dataDirectory: dataDirectory))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .tag(item)
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            DisclosureGroup("Options") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Keep OpenClaw's config and plugin", isOn: $options.keepOpenClaw)
                    Toggle("Stop and delete running sandboxes", isOn: $options.stopSandboxes)
                        .disabled(options.skipSandboxTeardown)
                    Text("Without this, a running sandbox stops the uninstall before any change.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Leave sandboxes, images and the gateway change in place", isOn: $options.skipSandboxTeardown)
                    Text("For a Mac whose Docker or OpenShell is gone. “defenseclaw-gateway sandbox teardown” removes them later.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Command")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text((["defenseclaw"] + arguments).map(ShellQuoting.quote).joined(separator: " "))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
            }

            if let reason = blockedReason {
                Label(reason, systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let result {
                Label(
                    result.succeeded
                        ? (choice == .dryRun ? "Preview finished. The plan is in Activity." : "Uninstall finished. Details are in Activity.")
                        : "Exited with status \(result.exitCode). Details are in Activity.",
                    systemImage: result.succeeded ? "checkmark.circle" : "exclamationmark.triangle"
                )
                .foregroundStyle(result.succeeded ? Cisco.green : Cisco.orange)
            }

            HStack {
                // HIG: lower corner, opposite the dismissal buttons.
                DocsHelpButton(DocsLinks.topic(.uninstall))
                if running { ProgressView().controlSize(.small) }
                Spacer()
                Button(result == nil ? "Cancel" : "Close", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if result != nil {
                    Button("Show Activity") {
                        appState.selectedPanel = .activity
                        AppDelegate.openMainWindow()
                        dismiss()
                    }
                }
                Button(choice == .dryRun ? "Preview Plan" : "Uninstall…") {
                    if choice.changesSystem { confirming = true } else { run() }
                }
                .disabled(running || blockedReason != nil)
                // Only the preview is a default action: a destructive
                // choice never fires from the Return key.
                .keyboardShortcut(choice == .dryRun ? .defaultAction : nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onChange(of: choice) { _, _ in result = nil }
        .alert(choice.label + "?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button(choice.removesData ? "Uninstall and Delete" : "Uninstall", role: .destructive) { run() }
        } message: {
            Text(UninstallPlan.consequence(choice: choice, options: options, dataDirectory: dataDirectory))
        }
    }

    /// The preview only reads, so a read-only installation may still run it.
    private var blockedReason: String? {
        guard choice.changesSystem, !appState.installationMutationsAllowed else { return nil }
        return appState.installationReadOnlyReason ?? "This installation is read only."
    }

    private func run() {
        let choice = choice
        let arguments = arguments
        running = true
        result = nil
        Task {
            let outcome = await appState.runCommand(
                title: choice == .dryRun ? "Preview uninstall" : choice.label,
                arguments: arguments,
                mutation: choice.changesSystem,
                category: "setup",
                origin: "Settings",
                successEffects: choice.changesSystem ? ["DefenseClaw hooks and plugin integration removed"] : [],
                suggestedNextAction: choice.changesSystem ? "Close any agent session still open: it runs without DefenseClaw's hooks now." : "",
                refreshOnSuccess: choice.changesSystem
            )
            running = false
            result = outcome
        }
    }
}

/// `defenseclaw rollback` (runtime 1.0.12+): restore the install the last
/// upgrade replaced. Shown only while the runtime keeps one to restore.
struct RuntimeRollbackButton: View {
    @Environment(AppState.self) private var appState
    @State private var previousVersion: String?
    @State private var confirming = false

    var body: some View {
        Group {
            if let previousVersion {
                HStack {
                    rollBackButton(previousVersion)
                    DocsLearnMoreLink(.rollback)
                        .font(.caption)
                }
            }
        }
        .task(id: appState.installedRuntimeVersion) { await load() }
    }

    private func rollBackButton(_ previousVersion: String) -> some View {
        Button("Roll Back to \(previousVersion)…") { confirming = true }
            .disabled(appState.updateOperationInProgress || !appState.installationMutationsAllowed)
            .help("Runs “defenseclaw rollback --yes”: restores the DefenseClaw install that the last upgrade replaced.")
            .alert("Roll back the DefenseClaw runtime?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                    .keyboardShortcut(.defaultAction)
                Button("Roll Back to \(previousVersion)", role: .destructive) { rollBack() }
            } message: {
                Text("Restores DefenseClaw \(previousVersion), the install the last upgrade replaced, and restarts the gateway. Agent hooks are offline until the gateway is back. Config and data return to the copy saved by that upgrade.")
            }
    }

    private func load() async {
        let file = appState.installationContext.homeRoot.appendingPathComponent("previous/VERSION")
        let text = await Task.detached(priority: .utility) {
            try? String(contentsOf: file, encoding: .utf8)
        }.value
        let version = UninstallPlan.rollbackVersion(fromVersionFile: text)
        // Nothing to offer when the saved install is the one already running.
        previousVersion = version == appState.installedRuntimeVersion ? nil : version
    }

    private func rollBack() {
        Task {
            _ = await appState.runCommand(
                title: "Roll back runtime",
                arguments: ["rollback", "--yes"],
                category: "other",
                origin: "Settings",
                successEffects: ["Previous DefenseClaw release restored", "Gateway restarted"],
                refreshOnSuccess: true
            )
            await appState.refreshInstalledRuntimeVersion()
            await load()
        }
    }
}
