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

// App preferences (spec §10) — distinct from DefenseClaw's own Setup panel.

import SwiftUI
import ServiceManagement

struct AppSettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState
        TabView(selection: $state.selectedSettingsTab) {
            GeneralSettings()
                .frame(width: 560, height: 620)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(AppSettingsTab.general)
            MonitoringSettings()
                .frame(width: 560, height: 350)
                .tabItem { Label("Monitoring", systemImage: "waveform.path.ecg") }
                .tag(AppSettingsTab.monitoring)
            NotificationSettings()
                .frame(width: 560, height: 300)
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
                .tag(AppSettingsTab.notifications)
            ConnectionSettings()
                .frame(width: 560, height: 620)
                .tabItem { Label("Connection", systemImage: "network") }
                .tag(AppSettingsTab.connection)
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var appState
    @AppStorage("showDockIcon") private var showDockIcon = true
    @AppStorage("hideOnMinimize") private var hideOnMinimize = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("General") {
                    Toggle("Show Dock icon", isOn: $showDockIcon)
                        .onChange(of: showDockIcon) { _, newValue in
                            UserDefaults.standard.set(newValue, forKey: "showDockIconResolved")
                            NSApp.setActivationPolicy(newValue ? .regular : .accessory)
                            if newValue { NSApp.activate(ignoringOtherApps: true) }
                            if !newValue { hideOnMinimize = false }
                        }
                    Toggle("Hide instead of minimize", isOn: $hideOnMinimize)
                        .disabled(!showDockIcon)
                    Text(showDockIcon
                         ? "When enabled, the yellow window button temporarily removes the Dock icon. Reopen from the menu bar shield."
                         : "The app is already menu-bar-only while the Dock icon is hidden.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Launch at login", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, newValue in
                            do {
                                if newValue { try SMAppService.mainApp.register() }
                                else { try SMAppService.mainApp.unregister() }
                            } catch {
                                launchAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                    Label("Closing the window keeps DefenseClaw running in the menu bar. Use Quit in the menu bar popover (or ⌘Q) to fully exit.",
                          systemImage: "menubar.arrow.up.rectangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Updates — Mac app (this application)") {
                    LabeledContent("Installed") {
                        HStack(spacing: 10) {
                            Text(UpdateChecker.currentVersion)
                            Button(macAppButtonTitle) {
                                if canInstallApp {
                                    appState.performUpgrade()
                                } else {
                                    Task { await appState.checkForMacAppUpdate(force: true) }
                                }
                            }
                            .disabled(macAppActionDisabled)
                        }
                    }
                    if appState.upgradeState == .checking {
                        LabeledContent("Status", value: "Checking GitHub…")
                    } else if appState.appUpdateCheckFailed {
                        LabeledContent("Status", value: "Couldn’t verify the latest release")
                        Link("View releases on GitHub", destination: URL(string: "https://github.com/\(UpdateChecker.repo)/releases")!)
                    } else if let update = appState.availableUpdate {
                        LabeledContent("Available") {
                            HStack(spacing: 10) {
                                Text(update.tag)
                                if let url = URL(string: update.htmlURL) {
                                    Link("Release notes", destination: url)
                                }
                            }
                        }
                        macAppStatus
                    } else if let latest = appState.publishedAppVersion {
                        LabeledContent("Latest release", value: latest)
                        LabeledContent("Status", value: UpdateChecker.isNewer(UpdateChecker.currentVersion, than: latest)
                                       ? "Newer than the latest release" : "Up to date")
                    } else {
                        LabeledContent("Status", value: "Not checked yet")
                    }
                }

                Section("Updates — DefenseClaw runtime (CLI + gateway)") {
                    LabeledContent("Installed", value: runtimeInstalledValue)
                    if let notice = appState.runtimeInstallationPolicyNotice {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if appState.runtimeUpdateCheckFailed {
                        LabeledContent("Status", value: "Couldn’t verify the latest runtime release")
                        Link("View runtime releases on GitHub", destination: URL(string: "https://github.com/\(UpdateChecker.runtimeRepo)/releases")!)
                    } else if let update = appState.availableRuntimeUpdate {
                        LabeledContent("Available") {
                            HStack {
                                Text(update.tag)
                                if appState.sourceDevelopmentRuntimeDetected {
                                    RuntimeSourceSwitchButton().controlSize(.small)
                                }
                            }
                        }
                        runtimeStatus
                        if appState.openCodeUpgradeRetry != nil {
                            RuntimeUpgradeOpenCodeButton().controlSize(.small)
                        }
                        if appState.sourceDevelopmentRuntimeDetected, let url = URL(string: update.htmlURL) {
                            Link("Review newer runtime release", destination: url)
                            Text("Keep using your checkout, or explicitly switch to the published release. Your source files stay in place.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let command = runtimeUpgradeCommand {
                            Button("Copy Upgrade Command") {
                                copyToPasteboard(command)
                            }
                            .controlSize(.small)
                            Text(command)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .textSelection(.enabled)
                                .accessibilityLabel("Authenticated runtime upgrade command")
                        }
                        if !appState.sourceDevelopmentRuntimeDetected {
                            Text("Upgrade Runtime runs the selected runtime’s built-in updater for the displayed release. It verifies downloads, handles migrations and rollback, and restarts runtime services. Progress appears in Activity; the Mac app is preserved. Upgrading from 0.x to 1.x migrates configuration to schema 9 and starts a new audit history, retaining the old database in the rollback snapshot.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    } else {
                        LabeledContent("Status", value: runtimeStatusSummary)
                        runtimeStatus
                    }
                    if shouldShowRuntimeUpgradeLog {
                        Button("Copy Full Upgrade Log") { copyToPasteboard(appState.runtimeUpgradeOutput) }
                            .controlSize(.small)
                    }
                    if let payload = RuntimePayload.bundled {
                        LabeledContent("Bundled payload", value: "v\(payload.version)")
                        installStateRow
                        if appState.existingRuntimeInstallation == nil {
                            Button("Install Runtime v\(payload.version) (fresh install only)") {
                                Task { await appState.installBundledRuntime() }
                            }
                            .disabled(appState.runtimeInstallState.isRunning || runtimeActionDisabled)
                            Text("Fresh installs only. A true fresh install lays the bundled runtime into \(appState.installationContext.homeRoot.path) and ~/.local/bin. Configuration, tokens, and the audit database are never touched. Dependency download from PyPI requires network.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Bundled installation is unavailable because an existing runtime was detected. Use the runtime updater only when it identifies a newer release.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Update Actions") {
                    HStack(spacing: 8) {
                        if !appState.sourceDevelopmentRuntimeDetected {
                            Button(runtimeButtonTitle) {
                                if canUpgradeRuntime {
                                    appState.performRuntimeUpgrade()
                                } else {
                                    Task { await appState.checkForRuntimeUpdate(force: true) }
                                }
                            }
                            .disabled(runtimeActionDisabled)
                        }

                        Button(bothButtonTitle) {
                            if canInstallApp && canUpgradeRuntime {
                                appState.performBothUpgrades()
                            } else {
                                Task { await appState.checkForUpdates(force: true) }
                            }
                        }
                        .disabled(canInstallApp && canUpgradeRuntime ? runtimeActionDisabled : appState.updateOperationInProgress)
                    }
                    // `defenseclaw rollback`: present only while the runtime
                    // keeps the install the last upgrade replaced.
                    RuntimeRollbackButton()
                }
                Text("The menu bar shield is always available while DefenseClaw is running.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            // HIG: a settings pane's help button, in a lower corner.
            DocsHelpFooter(DocsLinks.settingsPane("general"))
        }
        .task {
            await appState.refreshInstalledRuntimeVersion()
        }
    }

    @ViewBuilder
    private var installStateRow: some View {
        switch appState.runtimeInstallState {
        case .idle:
            EmptyView()
        case .running(let step):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(step).font(.caption).foregroundStyle(.secondary)
            }
        case .failed(let why):
            Label(why, systemImage: "xmark.circle.fill")
                .font(.caption).foregroundStyle(Cisco.red)
                .textSelection(.enabled)
        case .succeeded:
            Label("Runtime installed.", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(Cisco.green)
        }
    }

    @ViewBuilder
    private var macAppStatus: some View {
        switch appState.upgradeState {
        case .downloading:
            Text("Downloading…").font(.caption).foregroundStyle(.secondary)
        case .installing:
            Text("Installing…").font(.caption).foregroundStyle(.secondary)
        case .failed(let why):
            Text(why).font(.caption).foregroundStyle(Cisco.red).lineLimit(2)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var runtimeStatus: some View {
        switch appState.runtimeUpgradeState {
        case .checking:
            Text("Checking…").font(.caption).foregroundStyle(.secondary)
        case .installing, .downloading:
            Text(appState.runtimeUpgradeProgressText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .actionRequired(let guidance, _):
            Text(guidance).font(.caption).foregroundStyle(Cisco.blue).lineLimit(3)
        case .failed(let why):
            Text(why).font(.caption).foregroundStyle(Cisco.red).fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    private var shouldShowRuntimeUpgradeLog: Bool {
        guard !appState.runtimeUpgradeOutput.isEmpty else { return false }
        return switch appState.runtimeUpgradeState {
        case .failed, .installing, .downloading: true
        default: false
        }
    }

    private var runtimeUpgradeCommand: String? {
        if case .actionRequired(_, let command) = appState.runtimeUpgradeState {
            return command
        }
        return nil
    }

    private var canInstallApp: Bool {
        appState.availableUpdate != nil && !appState.appUpdateCheckFailed
    }

    private var canUpgradeRuntime: Bool {
        appState.availableRuntimeUpdate != nil && !appState.runtimeUpdateCheckFailed && !appState.sourceDevelopmentRuntimeDetected
    }

    private var macAppButtonTitle: String {
        switch appState.upgradeState {
        case .checking: "Checking App…"
        case .downloading: "Downloading App…"
        case .installing: "Installing App…"
        default: canInstallApp ? "Install & Restart" : "Check Mac App"
        }
    }

    private var runtimeButtonTitle: String {
        if appState.sourceDevelopmentRuntimeDetected { return "Runtime Left Unchanged" }
        switch appState.runtimeUpgradeState {
        case .checking: return "Checking Runtime…"
        case .downloading, .installing: return "Upgrading Runtime…"
        default: return canUpgradeRuntime ? "Upgrade Runtime" : "Check Runtime"
        }
    }

    private var bothButtonTitle: String {
        if canInstallApp && canUpgradeRuntime {
            return "Install Both"
        }
        return "Check Both"
    }

    private var runtimeStatusSummary: String {
        if appState.sourceDevelopmentRuntimeDetected {
            return "Source/development runtime — left unchanged"
        }
        if appState.runtimeVersionCheckInProgress {
            return "Detecting installed runtime…"
        }
        if let error = appState.runtimeVersionError {
            return error
        }
        guard appState.installedRuntimeVersion != nil else {
            return "Runtime CLI not detected"
        }
        if !appState.runtimeReleaseChecked {
            return "Installed"
        }
        if let installed = appState.installedRuntimeVersion,
           let published = appState.publishedRuntimeVersion,
           UpdateChecker.isNewer(installed, than: published) {
            return "Newer than published release — left unchanged"
        }
        return "Up to date"
    }

    private var runtimeInstalledValue: String {
        if let version = appState.installedRuntimeVersion {
            return version
        }
        return appState.runtimeVersionCheckInProgress ? "Detecting…" : "Not detected"
    }

    private var macAppActionDisabled: Bool {
        appState.runtimeUpgradeRunID != nil || appState.updateOperationInProgress
    }

    private var runtimeActionDisabled: Bool {
        if !appState.installationMutationsAllowed || appState.updateOperationInProgress { return true }
        if appState.sourceDevelopmentRuntimeDetected { return true }
        if appState.runtimeVersionCheckInProgress { return true }
        // Do not overlap bundled-payload installation with runtime upgrades.
        if appState.runtimeInstallState.isRunning { return true }
        return switch appState.runtimeUpgradeState {
        case .checking, .downloading, .installing: true
        default: false
        }
    }
}

private struct MonitoringSettings: View {
    @AppStorage(SettingsKeys.pulseInterval) private var pulseInterval: Double = 5
    @AppStorage(SettingsKeys.backgroundInterval) private var backgroundInterval: Double = 60
    @AppStorage(SettingsKeys.backgroundMonitoring) private var backgroundMonitoring = true

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Refresh cadence") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Health pulse")
                            Spacer()
                            Text("\(Int(pulseInterval))s")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $pulseInterval, in: 2...60, step: 1) {
                            Text("Health pulse")
                        } minimumValueLabel: { Text("2s").font(.caption2) }
                          maximumValueLabel: { Text("60s").font(.caption2) }
                        .labelsHidden()
                        Text("Drives the menu bar icon, health card, and alert detection.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Background refresh")
                            Spacer()
                            Text(backgroundInterval >= 60
                                 ? "\(Int(backgroundInterval / 60))m" : "\(Int(backgroundInterval))s")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $backgroundInterval, in: 15...300, step: 15) {
                            Text("Background refresh")
                        } minimumValueLabel: { Text("15s").font(.caption2) }
                          maximumValueLabel: { Text("5m").font(.caption2) }
                        .labelsHidden()
                        Text("Cadence for heavier panels (audit counts, AI usage) while the app runs.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Toggle("Keep monitoring while window is hidden", isOn: $backgroundMonitoring)
                }
            }
            .formStyle(.grouped)
            // HIG: a settings pane's help button, in a lower corner.
            DocsHelpFooter(DocsLinks.settingsPane("monitoring"))
        }
    }
}

private struct NotificationSettings: View {
    @AppStorage(SettingsKeys.notifyCritical) private var notifyCritical = true
    @AppStorage(SettingsKeys.notifyHigh) private var notifyHigh = true
    @AppStorage(SettingsKeys.notifyGatewayOffline) private var notifyGatewayOffline = true
    @AppStorage(SettingsKeys.notifySandboxEvents) private var notifySandboxEvents = true
    @AppStorage(SettingsKeys.seenAlertHighWater) private var seenAlertHighWater: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Desktop notifications") {
                    Toggle("Notify on CRITICAL findings", isOn: $notifyCritical)
                    Toggle("Notify on HIGH findings", isOn: $notifyHigh)
                    Toggle("Notify when gateway goes offline / recovers", isOn: $notifyGatewayOffline)
                    Toggle("Notify on sandbox blocks and approval requests", isOn: $notifySandboxEvents)
                    Text("Notifications include target and severity only — never prompt or payload contents.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Button("Reset seen-alert history") { seenAlertHighWater = 0 }
                }
            }
            .formStyle(.grouped)
            // HIG: a settings pane's help button, in a lower corner.
            DocsHelpFooter(DocsLinks.settingsPane("notifications"))
        }
    }
}

private struct ConnectionSettings: View {
    @Environment(AppState.self) private var appState
    @AppStorage(GatewayAutoStartPreference.key) private var autoStartGateway = true
    @AppStorage("gatewayAdministratorMode") private var gatewayAdministratorMode = false
    @State private var administratorServiceStatus = GatewayAdministratorClient.serviceStatusDescription
    @AppStorage(CLIRunner.pathOverrideKey) private var binaryPath = ""
    @State private var configPathOverride = UserDefaults.standard.string(
        forKey: InstallationContext.configPathOverrideKey
    ) ?? ""
    @State private var uninstallPresented = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Gateway") {
                    LabeledContent("Endpoint", value: "http://\(appState.config.gatewayHost):\(appState.config.gatewayPort)")
                    LabeledContent("Token", value: appState.config.gatewayToken == nil ? "not set" : "configured (hidden)")
                    Toggle("Start gateway automatically", isOn: $autoStartGateway)
                        .disabled(!appState.installationMutationsAllowed)
                    Text("Starts the gateway after setup and whenever DefenseClawMac opens, including after an app update. A running gateway is left in place.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Run gateway as administrator", isOn: $gatewayAdministratorMode)
                        .disabled(!appState.installationMutationsAllowed)
                    Text("Starts your installed gateway with macOS administrator authorization. Your runtime installation is preserved; background-service approval may also be required.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if gatewayAdministratorMode {
                        LabeledContent("Gateway executable", value: "~/.local/bin/defenseclaw-gateway")
                        LabeledContent("Background service", value: administratorServiceStatus)
                        Text("If approval is needed, allow DefenseClaw in Background Service Settings, then try Start or Restart again.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Background Service Settings…") {
                                GatewayAdministratorClient.openServiceSettings()
                            }
                            Button("Full Disk Access…") {
                                GatewayAdministratorClient.openFullDiskAccessSettings()
                            }
                        }
                        .controlSize(.small)
                        Text("For Runtime agent actions, add /usr/bin/eslogger to Full Disk Access. iTerm's permission does not transfer to the background gateway.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Section("Installation") {
                    LabeledContent("Selected by", value: appState.installationContext.source.label)
                    LabeledContent("Access", value: appState.installationContext.accessMode.label)
                    if let reason = appState.installationReadOnlyReason {
                        Label(reason, systemImage: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        if case .managedReadOnly = appState.installationContext.accessMode {
                            DocsLearnMoreLink(.managedInstallation)
                                .font(.caption)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Config path override")
                        TextField("absolute path to config.yaml", text: $configPathOverride)
                            .textFieldStyle(.roundedBorder)
                        Text("DEFENSECLAW_CONFIG takes precedence. Leave blank to use DEFENSECLAW_HOME, the managed package, or ~/.defenseclaw.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Apply Installation") {
                            appState.applyInstallationConfigOverride(configPathOverride)
                        }
                        .disabled(!appState.installationContextSwitchAllowed)
                        Button("Use Automatic Selection") {
                            configPathOverride = ""
                            appState.applyInstallationConfigOverride("")
                        }
                        .disabled(
                            !appState.installationContextSwitchAllowed
                                || (configPathOverride.isEmpty
                                    && appState.installationContext.source != .appOverride)
                        )
                    }
                }
                // Paths get their own line, monospaced + selectable, so long
                // values aren't clipped by the label/value column truncation.
                Section("Files") {
                    pathRow("Config", appState.installationContext.configURL.path)
                    pathRow("Data", appState.installationContext.dataDirectory.path)
                    pathRow("Environment", appState.installationContext.environmentURL.path)
                    pathRow("Audit DB", appState.installationContext.auditDBURL.path)
                    pathRow("Virtual environment", appState.installationContext.venvURL.path)
                    pathRow("Gateway log", appState.installationContext.gatewayLogURL.path)
                }
                Section("defenseclaw CLI") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Binary path (optional override)")
                        TextField("auto-detected on PATH if blank", text: $binaryPath)
                            .textFieldStyle(.roundedBorder)
                    }
                    Button("Reload config.yaml now") { appState.reloadConfig() }
                }
                // The TUI's Overview `X` chooser.
                Section("Remove DefenseClaw") {
                    Button("Uninstall DefenseClaw…") { uninstallPresented = true }
                    Text("Preview the plan first. Uninstalling removes the hooks and plugin integration from your agents; deleting data or binaries is a separate, confirmed choice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            // HIG: a settings pane's help button, in a lower corner.
            DocsHelpFooter(DocsLinks.settingsPane("connection"))
        }
        .sheet(isPresented: $uninstallPresented) {
            UninstallSheet()
                .environment(appState)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            administratorServiceStatus = GatewayAdministratorClient.serviceStatusDescription
        }
        .onChange(of: gatewayAdministratorMode) { _, _ in
            administratorServiceStatus = GatewayAdministratorClient.serviceStatusDescription
        }
    }

    private func pathRow(_ label: String, _ path: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shared by Settings and the main update banner. Consent is tied to the exact
/// release and installation displayed when the user opens this confirmation.
struct RuntimeSourceSwitchButton: View {
    @Environment(AppState.self) private var appState
    @State private var confirmation: AppState.SourceRuntimeSwitchRequest?

    var body: some View {
        Button("Switch to Published Runtime…") {
            confirmation = appState.sourceRuntimeSwitchRequest
        }
        .disabled(appState.sourceRuntimeSwitchRequest == nil)
        .help("Use a newer published 1.x runtime while preserving the source checkout. Custom environment selections must point to the release destination.")
        .alert("Switch to Published Runtime?", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { request in
            Button("Switch to \(request.release.version)") { appState.performSourceRuntimeSwitch(request) }
            Button("Cancel", role: .cancel) { }
        } message: { request in
            Text("The runtime updater will install version \(request.release.version), replace the active CLI and gateway launchers, migrate data if needed, and restart runtime services. DefenseClawMac will then use the published runtime. Your checkout at \(request.plan.checkoutRoot) stays untouched. The updater owns backup and rollback. This also replaces any older release installation at \(request.context.homeRoot.path)/.venv.")
        }
    }
}

/// The same recovery action is available in Settings and the update banner.
struct RuntimeUpgradeOpenCodeButton: View {
    @Environment(AppState.self) private var appState
    @State private var confirmation: AppState.OpenCodeUpgradeRetry?

    var body: some View {
        Button("Stop OpenCode and Upgrade…") { confirmation = appState.openCodeUpgradeRetry }
            .accessibilityLabel("Stop OpenCode and Upgrade")
            .accessibilityIdentifier("runtime-upgrade-stop-opencode")
            .disabled(appState.openCodeUpgradeRetry == nil || appState.updateOperationInProgress || !appState.installationMutationsAllowed)
            .alert("Stop OpenCode and Upgrade?", isPresented: Binding(
                get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
            ), presenting: confirmation) { request in
                Button("Stop and Upgrade") { appState.stopOpenCodeAndUpgrade(request) }
                Button("Cancel", role: .cancel) { }
            } message: { request in
                Text("Save your work first. DefenseClaw Mac will close verified OpenCode terminal sessions and stop the background server. This interrupts active OpenCode work. Close any OpenCode windows that could restart it. DefenseClaw Mac will then install runtime \(request.release.version). You can reopen OpenCode when the upgrade finishes.")
            }
    }
}
