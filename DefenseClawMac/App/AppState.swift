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

// Root observable state + tiered RefreshEngine (spec §3.2/§3.3).
// Pulse tier feeds the menu bar icon, Overview health, and new-alert detection.

import Foundation
import Observation
import SwiftUI
import UserNotifications

enum MenuBarState {
    case healthy, alerting(count: Int), degraded, offline, scanning, paused
}

enum PanelID: String, CaseIterable, Identifiable {
    case overview, alerts, logs, audit, activity
    case skills, mcps, plugins, tools
    case inventory, aiDiscovery, aiRuntime, registries
    case setup, sandboxes, policies, routing, substrate

    var id: String { rawValue }

    /// Sidebar order, shared by the main window and the Go menu so ⌘1–⌘9/⌘0
    /// always follow what is on screen. An empty title is an unlabeled group.
    /// Layout only — panel features and semantics still mirror the TUI.
    static let sidebarGroups: [(title: String, panels: [PanelID])] = [
        ("", [.overview]),
        ("Monitor", [.alerts, .logs, .audit]),
        ("Protect", [.policies, .sandboxes, .skills, .mcps, .plugins, .tools]),
        ("Discover", [.inventory, .aiDiscovery, .aiRuntime, .registries]),
        ("System", [.setup, .routing, .substrate, .activity]),
    ]

    var title: String {
        switch self {
        case .overview: "Overview"
        case .alerts: "Alerts"
        case .logs: "Logs"
        case .audit: "Audit"
        case .activity: "Activity"
        case .skills: "Skills"
        case .mcps: "MCP Servers"
        case .plugins: "Plugins"
        case .tools: "Tools"
        case .inventory: "Inventory"
        case .aiDiscovery: "AI Discovery"
        case .aiRuntime: "Runtime Sensors"
        case .registries: "Registries"
        case .setup: "Setup"
        case .sandboxes: "Sandboxes"
        case .policies: "Policies"
        case .routing: "Model Routing"
        case .substrate: "Agent Substrate"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .alerts: "exclamationmark.shield"
        case .logs: "text.alignleft"
        case .audit: "checklist"
        case .activity: "clock.arrow.circlepath"
        case .skills: "wand.and.stars"
        case .mcps: "server.rack"
        case .plugins: "puzzlepiece.extension"
        case .tools: "wrench.and.screwdriver"
        case .inventory: "shippingbox"
        case .aiDiscovery: "sparkle.magnifyingglass"
        case .aiRuntime: "waveform.path.ecg"
        case .registries: "books.vertical"
        case .setup: "gearshape.2"
        case .sandboxes: "cube.transparent"
        case .policies: "shield.lefthalf.filled"
        case .routing: "arrow.triangle.branch"
        case .substrate: "server.rack"
        }
    }
}

enum AppSettingsTab: Hashable {
    case general
    case monitoring
    case notifications
    case connection
}

enum AlertPanelRequest: Equatable {
    case all
    case blocks
}

enum SettingsKeys {
    static let pulseInterval = "pulseInterval"
    static let backgroundInterval = "backgroundInterval"
    static let backgroundMonitoring = "backgroundMonitoring"
    static let notifyCritical = "notifyCritical"
    static let notifyHigh = "notifyHigh"
    static let notifyGatewayOffline = "notifyGatewayOffline"
    static let notifySandboxEvents = "notifySandboxEvents"
    static let seenAlertHighWater = "seenAlertHighWater"
}

struct LogPanelRequest: Equatable {
    var stream: LogStream = .gateway
    var preset: LogPreset
    var actionFilter: String = "all"
    var eventTypeFilter: String = "all"
}

@Observable
@MainActor
final class AppState {
    // Data layer singletons
    let configStore: ConfigStore
    let gateway: GatewayClient
    private(set) var audit: AuditStore
    private(set) var stream: EventStreamReader
    let cli: CLIRunner
    let activity: CommandActivityStore
    let updater: UpdateChecker
    private(set) var installationContext: InstallationContext
    /// Presence/provenance of any runtime found before the bundled installer
    /// is offered. Source-owned development runtimes are never app-upgraded.
    var existingRuntimeInstallation: RuntimeInstallFilesystem.ExistingRuntime?
    /// Changes before any path-owning actor is rebound. View-local async
    /// loaders capture this value and discard results from the old install.
    @ObservationIgnored private(set) var installationGeneration = 0
    private var installationBindInProgress = false
    @ObservationIgnored private var pendingInstallationBind: InstallationContext?
    @ObservationIgnored private var installationBindWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var runtimeManagedConfigPaths: Set<String> = []

    var installationMutationsAllowed: Bool { installationContext.permitsMutation }
    var installationReadOnlyReason: String? { installationContext.accessMode.reason }
    var installationContextSwitchAllowed: Bool {
        !installationBindInProgress
            && !gatewayStartupInProgress
            && !firstRunSetupInProgress
            && !updateOperationInProgress
            && !runtimeVersionCheckInProgress
            && !scanInFlight
            && !diagnoseRunning
            && scannerFixInFlight.isEmpty
            && connectorSetupInFlight.isEmpty
            && !enforcementInventoryInProgress
            && !activity.entries.contains(where: { $0.status == .running })
    }

    // Self-update state (this Mac app)
    var availableUpdate: ReleaseInfo?
    var upgradeState: UpgradeState = .idle
    var updateBannerDismissed = false
    /// Pulse checks are throttled because GitHub's unauthenticated API is
    /// limited. Each launch refreshes once because release details are not persisted.
    @ObservationIgnored @AppStorage("lastUpdateCheckTime") private var lastUpdateCheckTime: Double = 0
    @ObservationIgnored @AppStorage("lastMacAppUpdateCheckTime") private var lastMacAppUpdateCheckTime: Double = 0

    // DefenseClaw runtime (CLI + gateway) update state
    var installedRuntimeVersion: String?
    var runtimeSetupCommands: Set<String>?
    var runtimeDiscoveryCommands: Set<String>?
    /// The installed CLI's own root commands (`defenseclaw --help`): the
    /// first word a command typed into the palette may use (the TUI's
    /// `_root_click_commands`). nil until the runtime is probed.
    var runtimeRootCommands: Set<String>?

    var secureClientInstallation: Bool {
        let raw = config.raw
        return OperatorAssetLists.enterpriseProfile(raw: raw, environment: ProcessInfo.processInfo.environment) == "secure_client"
            || (installationContext.configURL.path == InstallationContext.managedConfigPath
                && raw["enterprise.profile"]?.string == nil)
    }

    var availableRootCommands: Set<String>? {
        secureClientInstallation ? runtimeRootCommands?.subtracting(["emergency-stop"]) : runtimeRootCommands
    }
    /// In-window results of menu actions (the TUI's toasts), newest last.
    var toasts: [AppToast] = []
    var runtimeVersionCheckInProgress = false
    var runtimeVersionError: String?
    var runtimeReleaseChecked = false
    var publishedRuntimeVersion: String?
    var availableRuntimeUpdate: ReleaseInfo?
    var runtimeUpgradeState: UpgradeState = .idle
    struct OpenCodeUpgradeRetry: Equatable {
        let release: ReleaseInfo
        let context: InstallationContext
        let sourceSwitch: SourceRuntimeSwitchRequest?
        let cliPath: String
    }
    private(set) var openCodeUpgradeRetry: OpenCodeUpgradeRetry?
    private(set) var runtimeUpgradeRunID: UUID?

    var runtimeUpgradeOutput: String {
        if let id = runtimeUpgradeRunID, let entry = activity.entries.first(where: { $0.id == id }) {
            return entry.output
        }
        return runtimeUpgradeLog
    }

    var runtimeUpgradeProgressText: String {
        runtimeUpgradeOutput.split(separator: "\n").last.map(String.init) ?? "Preparing runtime upgrade…"
    }
    /// Bundled-payload fresh-install progress (RuntimeInstaller.swift).
    var runtimeInstallState: RuntimeInstallState = .idle
    /// Current installer step's activity runID — the Cancel target.
    var runtimeInstallRunID: UUID?
    /// First-run sheet dismissal for this launch (Open Activity / Esc); the
    /// sheet re-presents next launch while no configuration exists.
    var firstRunDismissed = false
    var pendingGatewayAction: GatewayAdminAction?
    /// Scoped to this installation and app session. Only a successful
    /// gateway restart after the save clears this reminder.
    var configRestartPending: UUID?
    var firstRunSetupInProgress = false
    var firstRunSetupNeedsCompletion = false
    var runtimeBannerDismissed = false
    var runtimeUpgradeLogTail = ""
    @ObservationIgnored @AppStorage("lastRuntimeUpdateCheckTime") private var lastRuntimeUpdateCheckTime: Double = 0
    /// Human-readable action guidance, or diagnostic output from a failed runtime action.
    /// The runnable command lives separately in UpgradeState.actionRequired.
    var runtimeUpgradeLog = ""
    /// True when the last release lookup failed (offline / GitHub rate limit) —
    /// "Up to date" must not be claimed on a failed check.
    var lastCheckFailed = false
    var publishedAppVersion: String?
    var appUpdateCheckFailed = false
    var runtimeUpdateCheckFailed = false

    var sourceDevelopmentRuntimeDetected: Bool {
        existingRuntimeInstallation?.kind == .sourceDevelopment
    }

    var runtimeInstallationPolicyNotice: String? {
        guard let existingRuntimeInstallation else { return nil }
        switch existingRuntimeInstallation.kind {
        case .sourceDevelopment:
            return "This runtime uses a development checkout. Normal updates preserve it; you can explicitly switch to a newer published release."
        case .installed:
            return "An existing DefenseClaw runtime was detected at \(existingRuntimeInstallation.marker). The bundled payload will not replace it; use the runtime updater for a newer release."
        }
    }

    /// update_notice._disabled: the runtime prints no "newer release" notice
    /// when config.yaml says `update.check: false`, or on a managed
    /// deployment, where `upgrade` and `rollback` refuse. The main-window
    /// banner follows the same two opt-outs. Settings keeps showing the
    /// published version, because that row answers an explicit check.
    var runtimeUpdateNoticeSuppressed: Bool {
        if case .managedReadOnly = installationContext.accessMode { return true }
        // A file whose sandbox block does not fit its config_version is one
        // the runtime refuses to read, so its opt-out does not apply either.
        guard SandboxConfigKeys.versionShapeError(config.raw) == nil else { return false }
        return config.raw["update.check"]?.bool == false
    }

    var alertLoadError: String?
    /// Bumped each time config.yaml is re-read from disk (a rotation, a
    /// setup command, the TUI editing it): open editors rebase on it.
    var configDiskGeneration = 0
    /// Detection-only findings of the last 24 hours (a rule matched but could
    /// not decide the call): not alerts, so the Alerts panel says how many
    /// there are and where to read them (GAP-0314).
    var detectionOnlyFindings24h = 0
    @ObservationIgnored private var alertRefreshInProgress = false
    /// What the alert list was last loaded against
    /// (AuditStore.alertChangeProbe). The list is the runtime's own
    /// projection (`defenseclaw alerts --json`); a pulse starts that CLI
    /// only when a row that could be an alert was written, a disposition was
    /// recorded, a reload was asked for, or a minute has passed.
    @ObservationIgnored private var alertLoadedRow: Int?
    @ObservationIgnored private var alertLoadedDispositions = -1
    @ObservationIgnored private var alertLoadedAt = Date.distantPast
    @ObservationIgnored private var alertReloadRequested = true
    static let alertReloadInterval: TimeInterval = 60
    /// Persisted hook totals by connector (db.py::connector_hook_event_stats),
    /// pulse-fed; the last good value is kept while the store is unreadable.
    var hookCallStats = HookCallStats()

    var updateOperationInProgress: Bool {
        func busy(_ state: UpgradeState) -> Bool {
            switch state {
            case .checking, .downloading, .installing: true
            default: false
            }
        }
        return busy(upgradeState) || busy(runtimeUpgradeState) || runtimeInstallState.isRunning
    }

    // Pulse state
    var health: HealthSnapshot = HealthSnapshot()
    var scanners: [ScannerStatus] = []
    /// Last scanner Fix failure, shown inline in the Scanners card.
    var scannerFixError: String?
    /// Scanners with a Fix currently running (double-click guard).
    private var scannerFixInFlight: Set<String> = []
    /// Located `defenseclaw` binary, cached here so the 5s pulse never
    /// spawns the subprocess-backed `which` fallback; refreshed on
    /// start/reload.
    private var probeCLIPath: String?
    /// Scanner names the augmented-PATH `which` lookup resolves (custom bin
    /// dirs the standard probe misses) — checked once, alongside probeCLIPath.
    private var shellResolvedScanners: Set<String> = []
    private var probeResolved = false

    /// One-time (per launch / per config reload) subprocess-backed lookups
    /// backing the scanner probe. Runs at the top of the first pulse, so
    /// panel-triggered pulses can't race ahead of start() and briefly show
    /// fixable scanners as "missing".
    private func resolveProbePaths(force: Bool = false, generation expectedGeneration: Int? = nil) async {
        let generation = expectedGeneration ?? installationGeneration
        guard installationSnapshotIsCurrent(generation) else { return }
        if probeResolved && !force { return }
        let locatedCLI = await cli.locateBinary()
        guard installationSnapshotIsCurrent(generation) else { return }
        var found: Set<String> = []
        for name in ScannerProbe.externalScanners where !ScannerProbe.binaryInstalled(name) {
            if await cli.locateTool(name) != nil { found.insert(name) }
            guard installationSnapshotIsCurrent(generation) else { return }
        }
        probeCLIPath = locatedCLI
        shellResolvedScanners = found
        probeResolved = true
    }
    var gatewayReachable = false
    var lastGatewayError: GatewayError?
    var config = DefenseClawConfig()
    var installDetected = true
    var aiSnapshot = AIUsageSnapshot()
    var aiFetchEverSucceeded = false
    var connectorSetupInFlight: Set<String> = []
    var connectorSetupError: String?

    // Alerts state
    var unackedAlerts: [AlertRow] = []
    /// Open CRITICAL / HIGH alerts older than the newest 500 of every
    /// severity: what the TUI's default Alerts view reads on its own
    /// (db.py::list_actionable_alert_summaries). Shown by the Actionable,
    /// Critical and High scopes; never counted in the badge.
    var actionableLaneAlerts: [AlertRow] = []
    var dismissedIDs: Set<String> = []
    var overviewEnforcementMetrics = OverviewEnforcementMetrics()
    /// Last `alerts acknowledge` failure, surfaced in the popover/panel.
    var ackError: String?
    var ackInProgress = false
    var scanInFlight = false

    // UI state
    var selectedPanel: PanelID = .overview
    var monitoringPaused = false
    /// Connector filter shared by Alerts/Audit/Logs/Activity ("" = All),
    /// the multi-connector equivalent of the TUI's connector-filter chip.
    var connectorFilter: String = ""
    /// A Skills/MCPs row asked to be shown in Registries (the TUI's `R`);
    /// RegistriesView consumes and clears it.
    var registryEntryFocus: RegistryEntryFocus?
    /// Latest audit-derived per-connector stats (pulse-fed) — the fallback
    /// source for scoped metrics when /health has no row for a connector.
    var connectorStatsCache: [String: AuditStore.ConnectorStats] = [:]
    /// ALL-TIME per-connector totals (db.py connector_hook_event_stats) —
    /// the Connectors table's no-live-window fallback so CALLS doesn't
    /// freeze at the recent-window size. Empty on pre-v7 schemas.
    var connectorStatsAllTimeCache: [String: AuditStore.ConnectorStats] = [:]
    /// Last-good doctor cache from <data_dir>/doctor_cache.json (pulse-fed).
    var doctorCache: DoctorCache?
    /// Silent LLM bypass egress events in the last 5 minutes (pulse-fed).
    var silentBypassCount = 0
    /// Session-scoped "Total scans" for the Activity card (pulse-fed).
    var sessionTotalScans = 0
    /// True while a background diagnose probe is running (⇧⌘D).
    var diagnoseRunning = false
    var sandbox = SandboxSnapshot()
    var sandboxActionMessage: String?
    var sandboxActionFailed = false
    var sandboxActionsInFlight: Set<String> = []
    @ObservationIgnored private var sandboxRefreshInProgress = false
    @ObservationIgnored private var sandboxActivitySynced = false
    @ObservationIgnored @AppStorage(SettingsKeys.notifySandboxEvents) var notifySandboxEvents = true

    var alertPanelRequest: AlertPanelRequest?
    var auditPresetRequest: String?
    var logPanelRequest: LogPanelRequest?
    var commandPalettePresented = false
    var selectedSettingsTab: AppSettingsTab = .general

    // Settings (mirrored via @AppStorage in views; defaults here)
    @ObservationIgnored @AppStorage(SettingsKeys.pulseInterval) var pulseInterval: Double = 5
    @ObservationIgnored @AppStorage(SettingsKeys.backgroundInterval) var backgroundInterval: Double = 60
    @ObservationIgnored @AppStorage(SettingsKeys.notifyCritical) var notifyCritical = true
    @ObservationIgnored @AppStorage(SettingsKeys.notifyHigh) var notifyHigh = true
    @ObservationIgnored @AppStorage(SettingsKeys.notifyGatewayOffline) var notifyGatewayOffline = true
    @ObservationIgnored @AppStorage(SettingsKeys.seenAlertHighWater) var seenAlertHighWater: Double = 0

    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private let gatewayAutoStart = GatewayAutoStartCoordinator()
    @ObservationIgnored private var commandGeneration = 0
    private(set) var gatewayStartupInProgress = false
    @ObservationIgnored private var gatewayStartupRunID: UUID?
    private(set) var gatewayStartupError: String?

    private var pulseTask: Task<Void, Never>?
    private var wasReachable: Bool?
    @ObservationIgnored private var lastConfigSignature = ""

    init(
        installationContext: InstallationContext = .resolve(),
        updater: UpdateChecker = UpdateChecker(),
        gatewayListenerTrust: @escaping @Sendable (URL) -> Bool = { GatewayListenerTrust.isTrusted($0) },
        runtimeUpgradeAgents: @escaping @Sendable () async throws -> [RuntimeUpgradeAgent] = {
            try await Task.detached(priority: .utility) { try RuntimeUpgradeAgents.running() }.value
        }
    ) {
        self.updater = updater
        self.installationContext = installationContext
        configStore = ConfigStore(context: installationContext)
        gateway = GatewayClient(
            mutationsAllowed: installationContext.permitsMutation,
            mutationDenialReason: installationContext.accessMode.reason ?? "This installation is read only.",
            listenerTrust: gatewayListenerTrust
        )
        audit = AuditStore(url: installationContext.auditDBURL)
        stream = EventStreamReader(
            url: installationContext.gatewayJSONLURL,
            gatewayLogURL: installationContext.gatewayLogURL,
            watchdogLogURL: installationContext.watchdogLogURL
        )
        let runner = CLIRunner(context: installationContext, upgradeAgents: runtimeUpgradeAgents)
        cli = runner
        activity = CommandActivityStore(runner: runner)
        AppDelegate.sandboxNotificationHandler = { [weak self] action, info in
            self?.handleSandboxNotification(action: action, userInfo: info)
        }
    }

    var menuBarState: MenuBarState {
        if monitoringPaused { return .paused }
        if scanInFlight { return .scanning }
        if !gatewayReachable { return .offline }
        // Same definition as the Findings tile and Alerts badge (C/H/M/L).
        let count = unackedAlerts.filter { $0.severity > .info }.count
        if count > 0 { return .alerting(count: count) }
        let degraded = health.subsystems.contains { EntityState.classify($0.state) == .warn || EntityState.classify($0.state) == .blocked }
        if degraded || EntityState.classify(health.state) == .warn { return .degraded }
        return .healthy
    }

    // MARK: - Lifecycle

    /// Persist an app-only config source for Finder-launched sessions, where
    /// shell environment overrides are normally unavailable. Environment
    /// variables still outrank this preference in InstallationContext.
    func applyInstallationConfigOverride(_ rawPath: String) {
        guard installationContextSwitchAllowed else {
            notify(
                title: "DefenseClaw",
                body: "Wait for the active DefenseClaw operation to finish before switching installations.",
                id: "context-switch-busy-\(Date().timeIntervalSince1970)"
            )
            return
        }
        let value = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            UserDefaults.standard.removeObject(forKey: InstallationContext.configPathOverrideKey)
        } else {
            UserDefaults.standard.set(value, forKey: InstallationContext.configPathOverrideKey)
        }
        Task {
            await bindSelectedInstallation()
            await pulse()
        }
    }

    /// Atomically rebind every path-owning actor. A context revision prevents
    /// an in-flight pulse against the previous audit/log actors from
    /// publishing stale results after the switch.
    private func selectedInstallationContext() -> InstallationContext {
        let selected = InstallationContext.resolve()
        guard runtimeManagedConfigPaths.contains(selected.configURL.path) else { return selected }
        return selected.reducingToInvalidReadOnly(
            "The running gateway reports a managed enterprise control plane, which conflicts with this writable installation selection."
        )
    }

    private func bindSelectedInstallation(resolved requested: InstallationContext? = nil, upgradeRunID: UUID? = nil) async {
        guard runtimeUpgradeRunID == nil || runtimeUpgradeRunID == upgradeRunID else { return }
        let initialTarget = requested ?? selectedInstallationContext()
        if installationBindInProgress {
            // Last request wins, but every caller waits until the serialized
            // sequence is fully settled before continuing with a pulse/load.
            pendingInstallationBind = initialTarget
            await withCheckedContinuation { continuation in
                installationBindWaiters.append(continuation)
            }
            return
        }

        installationBindInProgress = true
        var target = initialTarget
        var didRebind = false
        while true {
            didRebind = await performInstallationBind(to: target) || didRebind
            guard let pending = pendingInstallationBind else { break }
            pendingInstallationBind = nil
            target = pending
        }
        installationBindInProgress = false

        if didRebind {
            NotificationCenter.default.post(name: .dcRefreshPanel, object: nil)
        }
        let waiters = installationBindWaiters
        installationBindWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    /// Performs one serialized bind. The publicly visible context and its
    /// audit/log actors change only after the runner, config store, gateway,
    /// and parsed config all point at the same installation.
    private func performInstallationBind(to resolved: InstallationContext) async -> Bool {
        guard resolved != installationContext else {
            let generation = installationGeneration
            let cfg = await configStore.reload()
            guard generation == installationGeneration else { return false }
            let present = await configStore.installPresent
            guard generation == installationGeneration else { return false }
            await gateway.update(config: cfg)
            guard generation == installationGeneration else { return false }
            config = cfg
            installDetected = present
            return false
        }

        // The start increment invalidates work launched before the bind. The
        // completion increment invalidates any loader launched while the old
        // public actors were intentionally retained during preparation.
        installationGeneration += 1
        let generation = installationGeneration
        let pathsChanged = !resolved.hasSamePaths(as: installationContext)
        let previousAudit = audit
        let nextAudit = pathsChanged ? AuditStore(url: resolved.auditDBURL) : previousAudit
        let nextStream = pathsChanged
            ? EventStreamReader(
                url: resolved.gatewayJSONLURL,
                gatewayLogURL: resolved.gatewayLogURL,
                watchdogLogURL: resolved.watchdogLogURL
            )
            : stream

        await cli.rebind(to: resolved)
        await gateway.update(installationContext: resolved)
        await configStore.rebind(to: resolved)
        let cfg = await configStore.reload()
        let present = await configStore.installPresent
        await gateway.update(config: cfg)
        if pathsChanged {
            await previousAudit.close()
        }
        guard generation == installationGeneration else { return false }

        if pathsChanged {
            resetInstallationScopedState()
            audit = nextAudit
            stream = nextStream
        }
        installationContext = resolved
        config = cfg
        installDetected = present
        installationGeneration += 1
        return true
    }

    private func installationSnapshotIsCurrent(_ generation: Int) -> Bool {
        !installationBindInProgress && generation == installationGeneration
    }

    /// No state derived from one config/data root may survive a path switch.
    /// App preferences, navigation, self-update state, and Activity history
    /// intentionally remain process-wide.
    private func resetInstallationScopedState() {
        installedRuntimeVersion = nil
        alertLoadError = nil
        runtimeSetupCommands = nil
        runtimeDiscoveryCommands = nil
        runtimeRootCommands = nil
        runtimeVersionError = nil
        runtimeReleaseChecked = false
        publishedRuntimeVersion = nil
        availableRuntimeUpdate = nil
        runtimeUpgradeState = .idle
        openCodeUpgradeRetry = nil
        runtimeInstallState = .idle
        runtimeInstallRunID = nil
        firstRunDismissed = false
        firstRunSetupInProgress = false
        firstRunSetupNeedsCompletion = false
        gatewayStartupError = nil
        runtimeBannerDismissed = false
        runtimeUpgradeLogTail = ""
        runtimeUpgradeLog = ""
        runtimeUpdateCheckFailed = false
        existingRuntimeInstallation = nil
        lastRuntimeUpdateCheckTime = 0

        health = HealthSnapshot()
        scanners = []
        scannerFixError = nil
        scannerFixInFlight = []
        probeCLIPath = nil
        shellResolvedScanners = []
        probeResolved = false
        gatewayReachable = false
        lastGatewayError = nil
        pendingGatewayAction = nil
        configRestartPending = nil
        config = DefenseClawConfig()
        installDetected = false
        aiSnapshot = AIUsageSnapshot()
        aiFetchEverSucceeded = false
        connectorSetupInFlight = []
        connectorSetupError = nil

        unackedAlerts = []
        dismissedIDs = []
        overviewEnforcementMetrics = OverviewEnforcementMetrics()
        ackError = nil
        scanInFlight = false
        seenAlertHighWater = 0
        alertLoadedRow = nil
        actionableLaneAlerts = []
        alertLoadedDispositions = -1
        alertLoadedAt = .distantPast
        alertReloadRequested = true
        hookCallStats = HookCallStats()
        detectionOnlyFindings24h = 0

        connectorFilter = ""
        connectorStatsCache = [:]
        connectorStatsAllTimeCache = [:]
        doctorCache = nil
        silentBypassCount = 0
        sessionTotalScans = 0
        sandbox = SandboxSnapshot()
        sandboxActionMessage = nil
        sandboxActionFailed = false
        sandboxActionsInFlight = []
        sandboxActivitySynced = false
        sandboxManagedExplain = nil
        sandboxExplainFailedAt = nil
        alertPanelRequest = nil
        auditPresetRequest = nil
        logPanelRequest = nil
        wasReachable = nil
        lastConfigSignature = ""
        enforcementInventory = [:]
        enforcementInventoryRequested = false
    }

    func start() {
        // The main window can be recreated without relaunching the app. Do not
        // restart a gateway the user stopped, or repeat authorization prompts.
        guard !hasStarted else { return }
        hasStarted = true
        Task {
            await bindSelectedInstallation()
            await ensureGatewayStarted(origin: "App Launch")
            startPulse()
            // Local runtime detection is independent of the throttled GitHub
            // release lookup so every launch can report the installed CLI.
            await refreshInstalledRuntimeVersion()
            // Check once per launch, then let the pulse handle retries.
            await checkForUpdates()
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    private func gatewayStartupSnapshot() -> GatewayAutoStartSnapshot {
        // Release lookups are read-only and run in the background during setup.
        // Only downloading/installing can conflict with gateway startup.
        let updateIsChangingFiles = [upgradeState, runtimeUpgradeState].contains { state in
            switch state {
            case .downloading, .installing: true
            default: false
            }
        }
        return GatewayAutoStartSnapshot(
            generation: installationGeneration,
            commandGeneration: commandGeneration,
            enabled: GatewayAutoStartPreference.isEnabled(),
            permitsMutation: installationMutationsAllowed,
            configurationReady: installDetected && config.loadError.isEmpty
                && config.rosterError.isEmpty
                && selectedInstallationContext() == installationContext,
            operationInProgress: installationBindInProgress || firstRunSetupInProgress
                || runtimeInstallState.isRunning || updateIsChangingFiles
                || activity.entries.contains(where: { $0.status.isActive })
        )
    }

    /// One automatic attempt per app launch. First-run completion uses a new
    /// coordinator because an explicit setup retry is a new user action.
    /// The exact lifecycle command preserves administrator routing and Activity.
    @discardableResult
    func ensureGatewayStarted(
        origin: String,
        runID: UUID = UUID(),
        afterSetup: Bool = false
    ) async -> GatewayAutoStartCoordinator.Outcome {
        guard !gatewayStartupInProgress else { return .skipped }
        let snapshot = gatewayStartupSnapshot()
        guard snapshot.isEligible else { return .skipped }
        gatewayStartupInProgress = true
        defer { gatewayStartupInProgress = false }
        let coordinator = afterSetup ? GatewayAutoStartCoordinator() : gatewayAutoStart
        let outcome = await coordinator.ensureStarted(
            snapshot: snapshot,
            currentSnapshot: { self.gatewayStartupSnapshot() },
            probe: {
                do {
                    _ = try await self.gateway.health()
                    return .running
                } catch GatewayError.offline {
                    // Absence is the only safe automatic-start signal. A
                    // timeout, rejected token, or bad response can belong to
                    // an already-running process that must not be replaced.
                    guard await self.cli.locateBinary(named: "defenseclaw-gateway") != nil else {
                        if self.gatewayStartupSnapshot() == snapshot {
                            self.gatewayStartupError = "The installed gateway could not be found. Check the runtime installation in Settings → Connection."
                        }
                        return .unavailable
                    }
                    return .offline
                } catch {
                    return .unavailable
                }
            },
            start: {
                self.gatewayStartupRunID = runID
                defer { self.gatewayStartupRunID = nil }
                self.gatewayStartupError = nil
                let expectedCommandGeneration = self.commandGeneration + 1
                let result = await self.runCommand(
                    runID: runID,
                    title: "Start gateway automatically",
                    binary: "defenseclaw-gateway",
                    arguments: ["start"],
                    category: "daemon",
                    origin: origin,
                    successEffects: ["Gateway started"],
                    suggestedNextAction: "Review gateway health on Overview."
                )
                guard self.installationSnapshotIsCurrent(snapshot.generation),
                      self.selectedInstallationContext() == self.installationContext,
                      self.commandGeneration == expectedCommandGeneration else { return .skipped }
                guard result.succeeded else {
                    self.gatewayStartupError = result.cancelled
                        ? "Automatic gateway start was cancelled. Use Start Gateway in Overview when you are ready."
                        : "The gateway could not start automatically. Review the result in Activity, then use Start Gateway in Overview to retry."
                    return result.cancelled ? .cancelled : .failed
                }
                do {
                    let health = try await self.gateway.health()
                    guard self.installationSnapshotIsCurrent(snapshot.generation),
                          self.commandGeneration == expectedCommandGeneration else { return .skipped }
                    self.health = health
                    self.gatewayReachable = true
                    self.lastGatewayError = nil
                    return .started
                } catch {
                    guard self.installationSnapshotIsCurrent(snapshot.generation),
                          self.commandGeneration == expectedCommandGeneration else { return .skipped }
                    self.gatewayStartupError = "The start command completed, but gateway readiness could not be confirmed. Review Activity and refresh Overview."
                    return .failed
                }
            }
        )
        return outcome
    }

    func startPulse() {
        pulseTask?.cancel()
        pulseTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self, !self.monitoringPaused {
                    await self.pulse()
                }
                let interval = self?.pulseInterval ?? 5
                try? await Task.sleep(for: .seconds(max(2, interval)))
            }
        }
    }

    func pulse() async {
        guard !installationBindInProgress, runtimeUpgradeRunID == nil else { return }
        let selected = selectedInstallationContext()
        if selected != installationContext {
            guard selected.hasSamePaths(as: installationContext)
                    || installationContextSwitchAllowed
            else { return }
            await bindSelectedInstallation(resolved: selected)
            return
        }
        let generation = installationGeneration
        let activeAudit = audit
        let activeStream = stream
        // Re-resolve config + gateway token when config.yaml/.env changed on
        // disk (token rotation, setup commands, the TUI editing config) —
        // /health is unauthenticated, so a stale token otherwise only
        // surfaces as 401s on the authed endpoints until app relaunch.
        let signature = installationContext.diskSignature
        if signature != lastConfigSignature {
            let rebound = selectedInstallationContext()
            if rebound != installationContext {
                guard rebound.hasSamePaths(as: installationContext)
                        || installationContextSwitchAllowed
                else { return }
                await bindSelectedInstallation(resolved: rebound)
                return
            }
            // tui/app.py _poll_config_once: a config.yaml the runtime cannot
            // load keeps the last valid snapshot and raises a banner naming
            // the line, rather than rendering a lenient parser's guesses.
            // The first read (launch, rebind) must not hold the health read
            // behind a CLI start, so it validates in the background.
            let firstRead = lastConfigSignature.isEmpty
            var problem: String?
            if !firstRead {
                let validation = await cli.run(arguments: ["config", "validate"], mutation: false)
                guard installationSnapshotIsCurrent(generation) else { return }
                problem = ConfigValidation.invalidConfigSummary(
                    fileName: installationContext.configURL.lastPathComponent,
                    exitCode: validation.exitCode, output: validation.output, cancelled: validation.cancelled
                )
            }
            if let problem {
                // Keep the last valid snapshot; the health and alert reads
                // below still run this pulse.
                if config.loadError != problem { config.loadError = problem }
                lastConfigSignature = signature
            } else {
                let cfg = await configStore.reload()
                guard installationSnapshotIsCurrent(generation) else { return }
                await gateway.update(config: cfg)
                guard installationSnapshotIsCurrent(generation) else { return }
                config = cfg
                lastConfigSignature = signature
                configDiskGeneration += 1
                if firstRead { validateConfigInBackground(generation: generation, signature: signature) }
            }
        }
        await resolveProbePaths(generation: generation) // no-op after the first pulse
        guard installationSnapshotIsCurrent(generation) else { return }
        // Persisted hook totals come from audit.db, so they are read whether
        // or not the gateway answers. The store counts each row once and a
        // pulse reads only the rows written since the last one.
        let freshHookStats = await activeAudit.hookCallStats()
        guard installationSnapshotIsCurrent(generation) else { return }
        if freshHookStats.available { hookCallStats = freshHookStats }
        let persistedStats = Self.connectorStats(from: hookCallStats)
        connectorStatsAllTimeCache = persistedStats
        do {
            var snap = try await gateway.health()
            guard installationSnapshotIsCurrent(generation) else { return }
            if installationContext.permitsMutation,
               snap.subsystems.contains(where: { $0.name == "managed" }) {
                runtimeManagedConfigPaths.insert(installationContext.configURL.path)
                await bindSelectedInstallation(resolved: selectedInstallationContext())
                return
            }
            // Enrich connector rows: mode/rule pack from config, and the
            // persisted audit totals. tui/app.py::_overview_metric_data:
            // persisted aggregates are the counter source of truth; /health
            // describes the process since its last restart, and mixing the
            // two made the numbers jump between incompatible windows. Only a
            // store that cannot give the totals (an older schema) falls back
            // to the newest-rows window and the live counters.
            let stats = hookCallStats.available ? [:] : await activeAudit.connectorStats()
            guard installationSnapshotIsCurrent(generation) else { return }
            let usage = try? await gateway.aiUsage()
            guard installationSnapshotIsCurrent(generation) else { return }

            for i in snap.connectors.indices {
                let name = snap.connectors[i].name
                snap.connectors[i].mode = connectorValue(config.connectorModes, for: name)
                    ?? config.guardrailMode ?? "observe"
                snap.connectors[i].rulePack = connectorValue(config.connectorRulePacks, for: name) ?? "default"
                if hookCallStats.available {
                    let persisted = persistedStats.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
                    snap.connectors[i].calls = persisted?.hookCalls ?? 0
                    snap.connectors[i].blocks = persisted?.blocks ?? 0
                    snap.connectors[i].alerts = persisted?.alerts ?? 0
                    // tui/app.py::_connector_last_activity: the later of the
                    // gateway's last_activity_at and the newest audit row.
                    snap.connectors[i].lastActivity = [snap.connectors[i].liveLastActivity, persisted?.lastActivity]
                        .compactMap { $0 }.max()
                } else if let s = stats.first(where: { $0.key.caseInsensitiveCompare(name) == .orderedSame })?.value {
                    if snap.connectors[i].calls == 0 { snap.connectors[i].calls = s.hookCalls }
                    if snap.connectors[i].blocks == 0 { snap.connectors[i].blocks = s.blocks }
                    snap.connectors[i].alerts = s.alerts
                    snap.connectors[i].lastActivity = s.lastActivity ?? snap.connectors[i].liveLastActivity
                } else {
                    snap.connectors[i].lastActivity = snap.connectors[i].liveLastActivity
                }
            }
            connectorStatsCache = stats
            health = snap
            if let usage {
                aiSnapshot = usage
                aiFetchEverSucceeded = true
            }
            // normalize_filter parity: a torn-down connector or a
            // single-connector roster silently falls back to All so the app
            // can never stay trapped in a filter with no chrome to clear it.
            let names = activeConnectorNames
            if !connectorFilter.isEmpty,
               names.count <= 1 || !names.contains(where: { $0.lowercased() == connectorFilter.lowercased() }) {
                connectorFilter = ""
            }
            if !gatewayReachable, wasReachable == false, notifyGatewayOffline {
                notify(title: "DefenseClaw gateway recovered",
                       body: "Gateway is reachable again on port \(config.gatewayPort).", id: "gw-recovered-\(Date().timeIntervalSince1970)")
            }
            gatewayReachable = true
            lastGatewayError = nil
            gatewayStartupError = nil
        } catch let err as GatewayError {
            guard installationSnapshotIsCurrent(generation) else { return }
            if gatewayReachable, notifyGatewayOffline, case .offline = err {
                notify(title: "DefenseClaw gateway offline",
                       body: "Lost contact with the gateway on port \(config.gatewayPort).", id: "gw-offline-\(Date().timeIntervalSince1970)")
            }
            gatewayReachable = false
            lastGatewayError = err
        } catch {
            guard installationSnapshotIsCurrent(generation) else { return }
            gatewayReachable = false
        }
        guard installationSnapshotIsCurrent(generation) else { return }
        wasReachable = gatewayReachable

        // Scanner statuses don't depend on the gateway (binaries on PATH,
        // config, .env) — refresh them even when offline so the card stays
        // useful. guardrailState falls back to the last-known subsystem.
        let guardrailState = health.subsystems.first { $0.name == "guardrail" }?.state
        // Doctor cache: keep last-good on parse failure (TUI semantics).
        doctorCache = DoctorCache.load(dataDirectory: installationContext.dataDirectory) ?? doctorCache
        scanners = ScannerProbe.statuses(
            config: config,
            guardrailState: guardrailState,
            missingCredentials: (doctorCache?.isEmpty == false) ? doctorCache!.missingRequiredCredentials : nil,
            cliPath: probeCLIPath,
            shellFound: shellResolvedScanners
        )
        // A Fix error is only meaningful while a fixable row remains; once
        // the rows resolve (externally or via a later Fix), drop the banner.
        if scannerFixError != nil, !scanners.contains(where: { $0.fixSource != nil }) {
            scannerFixError = nil
        }
        // Session-scoped Total scans since the earliest connector session
        // start; all-time when no session window has ever been observed.
        let scanCount = await activeAudit.countScanResultsSince(sessionStart)
        guard installationSnapshotIsCurrent(generation) else { return }
        sessionTotalScans = scanCount

        // Prefer immutable canonical events; retain file fallback for older schemas.
        let history = await activeAudit.canonicalHistory()
        guard installationSnapshotIsCurrent(generation) else { return }
        _ = await activeStream.poll(canonicalHistory: history)
        guard installationSnapshotIsCurrent(generation) else { return }
        await refreshAlerts()
        guard installationSnapshotIsCurrent(generation) else { return }
        await refreshSandboxes()
        guard installationSnapshotIsCurrent(generation) else { return }
        await checkForUpdates() // throttled after success or failure
    }

    /// `force` reloads the runtime's alert list even when nothing it depends
    /// on has changed (the Refresh button, and after a disposition command).
    func refreshAlerts(force: Bool = false) async {
        if force { alertReloadRequested = true }
        guard !alertRefreshInProgress, !installationBindInProgress else { return }
        alertRefreshInProgress = true
        defer { alertRefreshInProgress = false }
        let generation = installationGeneration
        let activeAudit = audit
        let activeStream = stream
        let egress = await activeStream.egress
        guard installationSnapshotIsCurrent(generation) else { return }

        // count_recent_silent_bypass: allow-decision LLM-shaped bypasses in
        // the last 300s (passthrough+looks_like_llm, or the shape branch).
        let bypassCutoff = Date().addingTimeInterval(-300)
        let nextSilentBypassCount = egress.filter {
            let decision = $0.decision.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let branch = $0.branch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return $0.timestampParsed && $0.timestamp >= bypassCutoff
                && (decision == "allow" || decision == "allowed")
                && ((branch == "passthrough" && $0.looksLikeLLM) || branch == "shape")
        }.count

        // Whether anything the alert list depends on moved since it was last
        // loaded: a row that could be an alert, or a disposition (also one
        // recorded by the TUI or the CLI). The check is two index reads.
        let probe = await activeAudit.alertChangeProbe(sinceRow: alertLoadedRow)
        guard installationSnapshotIsCurrent(generation) else { return }
        // A pre-1.x runtime reads its queue in-process (no CLI), partly from
        // gateway.jsonl, which the probe does not watch: it loads every time.
        let runtimeV1 = installedRuntimeVersion?.hasPrefix("1.") == true
        let reloadDue = !runtimeV1 || alertReloadRequested || alertLoadError != nil || probe == nil
            || probe?.mayHaveNewAlerts == true || probe?.dispositions != alertLoadedDispositions
            || Date().timeIntervalSince(alertLoadedAt) >= Self.alertReloadInterval

        var fresh = unackedAlerts
        var rowsToNotify: [AlertRow] = []
        let highWater = Date(timeIntervalSince1970: seenAlertHighWater)
        var newest = highWater
        var detectionOnly = detectionOnlyFindings24h
        var lane = actionableLaneAlerts
        if reloadDue {
            var rows: [AlertRow]
            if runtimeV1 {
                // Release 1.0's canonical alert selection, with the rule,
                // decision and agent facts the runtime derives for each row.
                let result = await cli.run(arguments: ["alerts", "--json", "--limit", "500"], mutation: false)
                guard installationSnapshotIsCurrent(generation) else { return }
                guard result.succeeded, let parsed = RuntimeV1Alerts.parse(result.output) else {
                    alertLoadError = "The runtime alert list could not be refreshed. Previously loaded alerts may be stale; retry Refresh or review runtime diagnostics."
                    return
                }
                rows = parsed.map { .audit($0) }
                // The newest actionable alerts, read on their own as the
                // TUI's default view does: the newest 500 of every severity
                // can leave older CRITICAL / HIGH alerts out. Rows the list
                // above already holds keep its richer facts.
                let actionable = await activeAudit.actionableAlertEvents(limit: 500)
                guard installationSnapshotIsCurrent(generation) else { return }
                let listed = Set(parsed.map(\.id))
                if let actionable {
                    lane = actionable.filter { !listed.contains($0.id) }.map { .audit($0) }
                } else {
                    lane = lane.filter { row in row.alertID.map { !listed.contains($0) } ?? false }
                }
            } else {
                lane = []
                // Parity with the pre-1.x TUI's flat_rows: audit alert queue
                // (severity-bearing rows from list_alerts) + one row per scan
                // block grouped by scan_id from gateway.jsonl + egress rows.
                // Nested findings stay inside their block (the chips never
                // count them).
                let queue = await activeAudit.alertQueueEvents(limit: 500)
                guard installationSnapshotIsCurrent(generation) else { return }
                let blocks = await activeStream.scanBlocks
                guard installationSnapshotIsCurrent(generation) else { return }
                rows = queue.map { .audit($0) }
                rows += blocks.map { .scan($0) }
                rows += egress.suffix(100).filter {
                    let decision = $0.decision.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return (decision != "allow" && decision != "allowed") || $0.looksLikeLLM
                }.map { .egress($0) }
            }
            detectionOnly = await activeAudit.countDetectionOnlyFindings(since: Date().addingTimeInterval(-24 * 3600))
            guard installationSnapshotIsCurrent(generation) else { return }
            alertLoadError = nil
            alertReloadRequested = false
            alertLoadedAt = Date()
            alertLoadedRow = probe?.newestRow
            alertLoadedDispositions = probe?.dispositions ?? -1
            rows.sort { $0.timestamp > $1.timestamp }
            fresh = rows.filter { !dismissedIDs.contains($0.id) }
            lane = lane.filter { !dismissedIDs.contains($0.id) }

            // Determine notifications before the single publication block below.
            for row in fresh where row.timestamp > highWater {
                newest = max(newest, row.timestamp)
                let wantNotify = (row.severity == .critical && notifyCritical) || (row.severity == .high && notifyHigh)
                if wantNotify { rowsToNotify.append(row) }
            }
        }

        // Hook Calls and Blocks: the persisted totals of the Overview scope
        // (tui/app.py::_overview_metric_data — every rostered connector on a
        // multi-connector install, else every connector). An audit schema
        // that cannot give them falls back to the newest-rows window.
        var nextMetrics = OverviewEnforcementMetrics(findings: fresh.filter { $0.severity > .info }.count, updatedAt: Date())
        if hookCallStats.available {
            let roster = activeConnectorNames
            let totals = hookCallStats.totals(scope: roster.count > 1 ? roster : [])
            nextMetrics.hookCalls = totals.calls
            nextMetrics.blocks = totals.blocked
            nextMetrics.allowed = totals.allowed
            nextMetrics.warned = totals.warned
            nextMetrics.allTime = true
        } else {
            nextMetrics.hookCalls = await activeAudit.overviewHookCallCount()
            guard installationSnapshotIsCurrent(generation) else { return }
            nextMetrics.blocks = await activeAudit.overviewBlockCount()
        }

        guard installationSnapshotIsCurrent(generation) else { return }
        silentBypassCount = nextSilentBypassCount
        for row in rowsToNotify {
            notify(
                title: "\(row.severity.rawValue): \(row.action)",
                body: "Target: \(row.target)", // target + severity only — never payload contents
                id: row.id
            )
        }
        if newest > highWater { seenAlertHighWater = newest.timeIntervalSince1970 }
        // Publish only on real row changes so Table does not re-diff mid-gesture.
        // These adjacent assignments contain no suspension point, preventing a
        // frame where the badge and the detailed alert list disagree.
        if fresh != unackedAlerts {
            unackedAlerts = fresh
        }
        if lane != actionableLaneAlerts { actionableLaneAlerts = lane }
        if detectionOnly != detectionOnlyFindings24h { detectionOnlyFindings24h = detectionOnly }
        overviewEnforcementMetrics = nextMetrics
    }

    /// The Connectors table's audit totals from the persisted hook counters.
    private static func connectorStats(from stats: HookCallStats) -> [String: AuditStore.ConnectorStats] {
        guard stats.available else { return [:] }
        var out: [String: AuditStore.ConnectorStats] = [:]
        for (name, totals) in stats.connectors where name != HookCallStats.unattributed {
            out[name] = AuditStore.ConnectorStats(
                hookCalls: totals.calls, blocks: totals.blocked, alerts: totals.warned, lastActivity: totals.newest
            )
        }
        return out
    }

    // MARK: - Actions

    @discardableResult
    func runCommand(
        runID: UUID = UUID(),
        title: String,
        binary: String = "defenseclaw",
        arguments: [String],
        stopOpenCodeForUpgrade: Bool = false,
        standardInput: String? = nil,
        environment: [String: String] = [:],
        mutation: Bool = true,
        category: String = "other",
        origin: String,
        successEffects: [String] = [],
        suggestedNextAction: String = "",
        refreshOnSuccess: Bool = false,
        outputSummary: ((CLIResult) -> String)? = nil
    ) async -> CLIResult {
        if let upgradeID = runtimeUpgradeRunID, upgradeID != runID, mutation {
            return CLIResult(exitCode: 75, output: "A runtime upgrade is in progress. Wait for it to finish before making other changes.")
        }
        guard !(mutation && installationBindInProgress) else {
            return CLIResult(
                exitCode: 75,
                output: "Operation refused by the Mac app: wait for the installation switch to finish."
            )
        }
        if let startupRunID = gatewayStartupRunID, startupRunID != runID,
           binary == "defenseclaw-gateway", let action = arguments.first,
           GatewayAdminAction(rawValue: action) != nil {
            return CLIResult(
                exitCode: 75,
                output: "Automatic gateway startup is still running. Wait for its result or cancel it in Activity before starting, stopping, or restarting the gateway."
            )
        }
        // Any user mutation during the startup probe supersedes that probe,
        // including an explicit Stop that finishes before the probe returns.
        if mutation { commandGeneration += 1 }
        // `keys set` secrets: use the runtime's documented stdin flag when the
        // installed runtime accepts it (see SecretStandardInputTransport).
        let arguments = SecretStandardInputTransport.arguments(
            arguments, binary: binary, standardInput: standardInput, runtimeVersion: installedRuntimeVersion
        )
        let pendingRestart = configRestartPending
        let result = await activity.run(
            id: runID,
            title: title,
            binary: binary,
            arguments: arguments,
            stopOpenCodeForUpgrade: stopOpenCodeForUpgrade,
            standardInput: standardInput,
            environment: environment,
            mutation: mutation,
            category: category,
            origin: origin,
            successEffects: successEffects,
            suggestedNextAction: suggestedNextAction,
            outputSummary: outputSummary
        )
        if mutation, SetupTaskCatalog.clearsRestart(
            pending: configRestartPending, startedWith: pendingRestart,
            succeeded: result.succeeded, binary: binary, arguments: arguments
        ) {
            configRestartPending = nil
        }
        if result.succeeded, refreshOnSuccess {
            NotificationCenter.default.post(name: .dcRefreshPanel, object: nil)
            reloadConfig()
        }
        return result
    }

    /// Register a discovered hook connector without replacing existing peers.
    /// Proxy connectors need their full scanner/proxy wizard, so those route to
    /// Setup instead of attempting a lossy one-click configuration.
    func configureDetectedConnector(_ name: String) {
        let normalized = ConnectorOnboarding.normalizedConnector(name)
        guard TUIWizards.hookConnectors.contains(normalized) else {
            selectedPanel = .setup
            return
        }
        guard installationMutationsAllowed, !installationBindInProgress else { return }
        guard connectorSetupInFlight.insert(normalized).inserted else { return }
        let generation = installationGeneration
        connectorSetupError = nil
        Task {
            defer { connectorSetupInFlight.remove(normalized) }
            let commandName = ConnectorOnboarding.setupCommandName(normalized)
            let result = await runCommand(
                title: "Add \(friendlyConnectorName(normalized)) connector",
                arguments: ["setup", commandName, "--yes", "--mode", "observe"],
                category: "setup",
                origin: "Overview",
                successEffects: [
                    "\(friendlyConnectorName(normalized)) added to connector roster",
                    "Gateway restarted to wire \(friendlyConnectorName(normalized)) hooks",
                ],
                suggestedNextAction: "Resume the agent so it emits a fresh hook event."
            )
            guard installationSnapshotIsCurrent(generation) else { return }
            if result.succeeded {
                let updated = await configStore.reload()
                guard installationSnapshotIsCurrent(generation) else { return }
                await gateway.update(config: updated)
                guard installationSnapshotIsCurrent(generation) else { return }
                config = updated
                await pulse()
            } else {
                let detail = result.output
                    .split(separator: "\n")
                    .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
                    .map(String.init) ?? "exit \(result.exitCode)"
                connectorSetupError = "Could not add \(friendlyConnectorName(normalized)): \(detail)"
            }
        }
    }

    func isConnectorSetupInFlight(_ name: String) -> Bool {
        connectorSetupInFlight.contains(ConnectorOnboarding.normalizedConnector(name))
    }

    /// Acknowledge exactly the given alerts (TUI `x`): `defenseclaw alerts
    /// acknowledge --id <id>…`, recorded in Activity. Synthetic scan and
    /// egress rows of a pre-1.x runtime have no protected audit disposition
    /// and are hidden locally instead.
    func acknowledge(_ rows: [AlertRow]) async {
        await applyDisposition(.acknowledge, to: rows)
    }

    /// Dismiss exactly the given alerts from the active list (TUI `d`, `c`
    /// and `C`): `defenseclaw alerts dismiss --id <id>…`. The audit trail
    /// keeps the events.
    func dismissViaRuntime(_ rows: [AlertRow]) async {
        await applyDisposition(.dismiss, to: rows)
    }

    /// One disposition command per batch of exact alert IDs on a 1.x runtime
    /// (tui/panels/alerts.py::_alert_id_command_args). Every ID is checked
    /// against the gateway's own ID rule before it reaches argv. An older
    /// runtime only selects by severity, so there the whole severity class
    /// of each selected row is addressed, with the confirmation it asks for
    /// supplied on stdin.
    private func applyDisposition(_ disposition: AlertDispositionCommand.Disposition, to rows: [AlertRow]) async {
        guard !rows.isEmpty, !ackInProgress else { return }
        ackInProgress = true
        defer { ackInProgress = false }

        ackError = nil
        let auditRows = rows.filter { $0.alertID != nil }
        let localRows = rows.filter { $0.alertID == nil }
        let verb = disposition == .acknowledge ? "Acknowledge" : "Dismiss"
        let done = disposition == .acknowledge ? "acknowledged" : "dismissed"
        var failures: [String] = []
        func failureDetail(_ result: CLIResult) -> String {
            let detail = result.output
                .split(separator: "\n")
                .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
                .map { String($0.prefix(160)) }
            return "exit \(result.exitCode)" + (detail.map { ": \($0)" } ?? "")
        }

        if !auditRows.isEmpty {
            guard installationMutationsAllowed else {
                ackError = installationReadOnlyReason ?? "This installation is read only."
                return
            }
            if AlertDispositionCommand.supportsExactIDs(runtimeVersion: installedRuntimeVersion) {
                let plan = AlertDispositionCommand.exactInvocations(disposition, ids: auditRows.compactMap(\.alertID))
                if !plan.rejected.isEmpty {
                    failures.append("\(plan.rejected.count) alert(s) carry an ID the runtime does not accept and were left unchanged")
                }
                for (index, invocation) in plan.invocations.enumerated() {
                    let count = invocation.arguments.filter { $0 == "--id" }.count
                    let batch = plan.invocations.count > 1 ? " (batch \(index + 1) of \(plan.invocations.count))" : ""
                    let result = await runCommand(
                        title: "\(verb) \(count) alert\(count == 1 ? "" : "s")\(batch)",
                        arguments: invocation.arguments,
                        standardInput: invocation.standardInput,
                        category: "alerts",
                        origin: "Alerts",
                        successEffects: ["\(count) alert\(count == 1 ? "" : "s") \(done)"]
                    )
                    if !result.succeeded {
                        failures.append(failureDetail(result))
                        break // later batches would fail the same way; nothing is half-reported
                    }
                }
            } else {
                let severities = Set(auditRows.map(\.severity))
                for severity in severities.sorted(by: >) {
                    let invocation = disposition == .acknowledge
                        ? AlertDispositionCommand.acknowledge(severity: severity.rawValue)
                        : AlertDispositionCommand.dismiss(severity: severity.rawValue)
                    let result = await runCommand(
                        title: "\(verb) \(severity.rawValue) alerts",
                        arguments: invocation.arguments,
                        standardInput: invocation.standardInput,
                        category: "alerts",
                        origin: "Alerts",
                        successEffects: ["\(severity.rawValue) alerts \(done)"]
                    )
                    if !result.succeeded { failures.append("\(severity.rawValue): \(failureDetail(result))") }
                }
            }
        }
        if failures.isEmpty {
            for row in localRows { dismissedIDs.insert(row.id) }
            if !localRows.isEmpty { unackedAlerts.removeAll { row in localRows.contains { $0.id == row.id } } }
        } else {
            ackError = "alerts \(disposition.rawValue) failed — " + failures.joined(separator: "; ")
        }
        await refreshAlerts(force: true)
    }

    /// True when `alerts acknowledge|dismiss --id` is available, so a
    /// disposition addresses exactly the selected alerts.
    var alertDispositionsAreExact: Bool {
        AlertDispositionCommand.supportsExactIDs(runtimeVersion: installedRuntimeVersion)
    }

    func dismiss(_ rows: [AlertRow]) {
        for row in rows { dismissedIDs.insert(row.id) }
        unackedAlerts.removeAll { row in rows.contains { $0.id == row.id } }
    }

    // MARK: - OpenShell sandboxes

    /// The caller's own sandbox policy on a managed computer, as the daemon
    /// last explained it (the `managed` object of GET /policy/explain); nil
    /// until read, and on a computer that is not managed. On a managed
    /// computer it, not config.yaml, says what the organization lets the
    /// user unblock and run (SandboxesPanelModel.managed_explain).
    var sandboxManagedExplain: SandboxManagedExplain?
    /// When the last read of it failed, so a daemon that does not answer is
    /// asked again only after SandboxManagedExplain.retrySeconds.
    @ObservationIgnored private var sandboxExplainFailedAt: Date?

    func sandboxInspectionMayRead(generation: Int) -> Bool {
        installationSnapshotIsCurrent(generation) && !updateOperationInProgress
    }

    /// `sandbox.admin.allow_unblock` as this installation's config.yaml
    /// spells it (`openshell.admin.allow_unblock` in a config_version 9
    /// file), for the texts that name the switch.
    private var sandboxAllowUnblockKey: String {
        SandboxConfigKeys.displayKey(
            configVersion: SandboxConfigKeys.documentConfigVersion(config.raw), "sandbox.admin.allow_unblock"
        )
    }

    /// The organization's switches the panel honours before it asks the
    /// daemon. On a managed computer they come from the daemon's explain,
    /// never from the local file (admin_policy_from_explain); elsewhere
    /// from `sandbox.admin` in config.yaml, which an administrator-owned
    /// file (managed_enterprise) is not read for (admin_policy_from_config).
    var sandboxAdminPolicy: SandboxAdminPolicy {
        let key = sandboxAllowUnblockKey
        if sandbox.managed {
            return sandboxManagedExplain?.adminPolicy(allowUnblockKey: key) ?? SandboxAdminPolicy(allowUnblockKey: key)
        }
        let mode = (config.raw["deployment_mode"]?.string ?? "").lowercased()
        guard !["managed_enterprise", "managed"].contains(mode),
              let admin = config.raw.sandboxValue("sandbox.admin") else {
            return SandboxAdminPolicy(allowUnblockKey: key)
        }
        return SandboxAdminPolicy(
            allowUnblock: admin["allow_unblock"]?.bool,
            allowedHarnesses: admin["allowed_harnesses"]?.sequence?.compactMap(\.string) ?? [],
            allowUnblockKey: key
        )
    }

    private func sandboxConfigList(_ path: String) -> [String] {
        config.raw.sandboxValue(path)?.sequence?.compactMap(\.string)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
    }

    /// `sandbox.egress.unblocked`: the hosts every sandbox may reach.
    var sandboxSavedUnblocks: [String] { sandboxConfigList("sandbox.egress.unblocked") }
    /// `sandbox.harnesses`: the harnesses set up (empty: setup's defaults).
    var sandboxConfiguredHarnesses: [String] { sandboxConfigList("sandbox.harnesses") }
    /// `sandbox.wrappers`: the harnesses whose command runs sandboxed.
    var sandboxWrappedHarnesses: [String] { sandboxConfigList("sandbox.wrappers") }

    /// Whether the sandbox API is worth polling: sandboxes are on in
    /// config.yaml or at the daemon, or the operator is looking at them.
    private var sandboxesWatched: Bool {
        config.raw.sandboxValue("sandbox.enabled")?.bool == true || sandbox.status.enabled || selectedPanel == .sandboxes
    }

    /// Refresh status, sandboxes, asks and new activity (pulse-driven). A
    /// failed refresh keeps the last good snapshot: an empty list during a
    /// daemon restart would read as "no sandboxes", not as a lost connection.
    func refreshSandboxes() async {
        guard !sandboxRefreshInProgress, !installationBindInProgress, sandboxesWatched else { return }
        guard gatewayReachable else {
            // Say so, rather than "Loading…" forever or the last snapshot
            // (with live buttons) as if it were current.
            var next = sandbox
            next.markUnreachable(lastGatewayError.map { SandboxDecoding.message(for: $0) } ?? "")
            if next.error != sandbox.error { sandbox = next }
            return
        }
        sandboxRefreshInProgress = true
        defer { sandboxRefreshInProgress = false }
        let generation = installationGeneration
        let status: SandboxStatus
        do {
            status = try await gateway.sandboxStatus()
        } catch {
            guard installationSnapshotIsCurrent(generation) else { return }
            sandbox.error = SandboxDecoding.message(for: error)
            return
        }
        var rows: [SandboxRow]? = status.enabled ? nil : []
        var asks: [SandboxAsk]? = status.enabled ? nil : []
        var events: [SandboxActivity] = []
        var listError = ""
        var feedStartedOver = false
        if status.enabled {
            do { rows = try await gateway.sandboxes() } catch { listError = SandboxDecoding.message(for: error) }
            do { asks = try await gateway.sandboxApprovals() } catch {
                if listError.isEmpty { listError = SandboxDecoding.message(for: error) }
            }
            // Read from one event early: a restarted daemon numbers its
            // events from one again, which resuming after the old number
            // would skip (resumePointLost).
            do {
                events = try await gateway.sandboxActivity(since: max(0, sandbox.lastSeq - 1))
                if sandbox.resumePointLost(events) {
                    feedStartedOver = true
                    events = try await gateway.sandboxActivity(since: 0)
                }
            } catch {
                events = []
                if listError.isEmpty { listError = "Sandbox activity unavailable: " + SandboxDecoding.message(for: error) }
            }
        }
        guard installationSnapshotIsCurrent(generation) else { return }
        var next = sandbox
        if feedStartedOver {
            // The new daemon's buffer is read as at start: no notifications.
            next.restartFeed()
            sandboxActivitySynced = false
        }
        next.apply(status: status, sandboxes: rows, asks: asks)
        if !listError.isEmpty { next.error = listError }
        let notes = next.merge(events: events, notify: sandboxActivitySynced)
        if status.enabled { sandboxActivitySynced = true }
        sandbox = next
        if notifySandboxEvents {
            for note in notes { postSandboxNotification(note) }
        }
        await refreshSandboxManagedExplain(status: status, generation: generation)
    }

    /// On a managed computer, read the caller's own policy when it is new to
    /// the app or changed (the status's digest differs from the explain's),
    /// not on every pulse; a read that failed waits for the back-off before
    /// the next try (sandbox_panel._refresh_sandbox_snapshot).
    private func refreshSandboxManagedExplain(status: SandboxStatus, generation: Int) async {
        guard status.managed != nil else {
            if sandboxManagedExplain != nil { sandboxManagedExplain = nil }
            sandboxExplainFailedAt = nil
            return
        }
        guard SandboxManagedExplain.due(sandboxManagedExplain, status: status, failedAt: sandboxExplainFailedAt) else { return }
        _ = await loadSandboxManagedExplain(generation: generation)
    }

    /// Ask the daemon for the caller's own policy now (GET /policy/explain,
    /// read only) and keep its managed part. An answer without the policy
    /// keeps what was read before and counts as a failed read
    /// (SandboxesPanelModel.set_managed_explain). Returns whether the
    /// daemon answered with the policy.
    @discardableResult
    func loadSandboxManagedExplain(generation: Int? = nil) async -> Bool {
        let generation = generation ?? installationGeneration
        let payload = try? await gateway.sandboxPolicyExplain()
        guard installationSnapshotIsCurrent(generation) else { return false }
        guard let explain = SandboxManagedExplain.decode(payload) else {
            sandboxExplainFailedAt = Date()
            return false
        }
        sandboxExplainFailedAt = nil
        if sandboxManagedExplain != explain { sandboxManagedExplain = explain }
        return true
    }

    /// Unblock a destination for one sandbox (or, with `always`, every sandbox).
    func unblockSandboxDestination(host: String, sandbox name: String, always: Bool) async {
        // The host and the sandbox come from the daemon's feed: neither may
        // be read as a flag by `sandbox unblock`.
        guard SandboxCommands.validHostArgument(host), always || SandboxCommands.validName(name) else {
            sandboxActionMessage = "The destination or sandbox name is not one DefenseClaw can pass to sandbox unblock. Refresh and try again."
            sandboxActionFailed = true
            return
        }
        let key = "unblock|\(always ? "*" : name)|\(host)"
        let args = ["sandbox", "unblock", host] + (always ? ["--always"] : ["--sandbox", name])
        await runSandboxAction(key: key, title: "Unblock sandbox destination", arguments: args)
    }

    func decideSandboxAsk(_ ask: SandboxAsk, approve: Bool, always: Bool = false) async {
        guard SandboxCommands.validName(ask.sandbox), SandboxCommands.validApprovalID(ask.id) else {
            sandboxActionMessage = "The ask is not one DefenseClaw can pass to sandbox \(approve ? "approve" : "reject"). Refresh and try again."
            sandboxActionFailed = true
            return
        }
        // The daemon refuses approve --always for a port on this machine, a
        // private or IP-literal address, and while the organization turns
        // unblocks off: never run what cannot be done (SandboxAsk.alwaysRefusal).
        if approve, always, !ask.alwaysOffered(admin: sandboxAdminPolicy) {
            sandboxActionMessage = ask.alwaysNote(admin: sandboxAdminPolicy)
            sandboxActionFailed = true
            return
        }
        let args = ["sandbox", approve ? "approve" : "reject", ask.sandbox, ask.id] + (always ? ["--always"] : [])
        await runSandboxAction(key: "ask|\(ask.id)", title: approve ? "Approve sandbox request" : "Reject sandbox request", arguments: args)
    }

    func sandboxActionInFlight(_ key: String) -> Bool { sandboxActionsInFlight.contains(key) }

    /// Sandbox buttons act on what the daemon says now: not on a read-only
    /// installation, nor on the last good snapshot while the daemon is down.
    var sandboxActionsAvailable: Bool {
        installationMutationsAllowed && gatewayReachable && sandbox.state == "ready" && sandbox.error.isEmpty
    }

    private func runSandboxAction(key: String, title: String, arguments: [String]) async {
        guard sandboxActionsAvailable else {
            sandboxActionMessage = installationReadOnlyReason ?? "The sandbox snapshot is unavailable or stale. Refresh before acting."
            sandboxActionFailed = true
            return
        }
        guard !sandboxActionsInFlight.contains(key) else { return }
        sandboxActionsInFlight.insert(key)
        defer { sandboxActionsInFlight.remove(key) }
        let generation = installationGeneration
        let result = await runCommand(title: title, arguments: arguments, mutation: true,
                                      category: "sandbox", origin: "Sandboxes", refreshOnSuccess: true)
        guard installationSnapshotIsCurrent(generation) else { return }
        sandboxActionMessage = result.output
        sandboxActionFailed = !result.succeeded
        await refreshSandboxes()
    }

    private func postSandboxNotification(_ note: SandboxNotification) {
        let content = UNMutableNotificationContent()
        content.title = note.title
        content.body = note.body // destination and sandbox only, never request content
        content.sound = .default
        content.categoryIdentifier = note.kind == .blocked
            ? AppDelegate.sandboxBlockedCategory : AppDelegate.sandboxReviewCategory
        content.userInfo = ["kind": note.kind.rawValue, "sandbox": note.sandbox, "host": note.host,
                            "approvalID": note.approvalID]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: note.id, content: content, trigger: nil))
    }

    /// A notification button: Unblock lifts the block for that sandbox; every
    /// other response opens the Sandboxes panel.
    func handleSandboxNotification(action: String, userInfo: [AnyHashable: Any]) {
        let host = (userInfo["host"] as? String) ?? ""
        let name = (userInfo["sandbox"] as? String) ?? ""
        if action == AppDelegate.sandboxUnblockAction, !host.isEmpty, !name.isEmpty {
            Task { await unblockSandboxDestination(host: host, sandbox: name, always: false) }
            return
        }
        openSandboxes()
        AppDelegate.openMainWindow()
    }

    func openSandboxes() {
        selectedPanel = .sandboxes
    }

    // MARK: - Judge response history (TUI Logs → Verdicts, `J`)

    /// tui/services/judge_history.py::read_judge_response_history — the
    /// newest retained judge rows from the judge-bodies store and, for an
    /// install upgraded across the v8 cutover, the audit database. Both are
    /// read through AuditStore's read-only open path; nothing is created
    /// beside either file.
    func judgeResponseHistory(limit: Int = JudgeHistory.defaultLimit) async -> JudgeHistoryResult {
        let generation = installationGeneration
        let context = installationContext
        let boundAudit = audit
        // judge_history.py::_config_mapping: a config whose sandbox block has
        // the wrong shape for its config_version is a file the runtime
        // refuses, so no path is taken from it.
        let usable = SandboxConfigKeys.versionShapeError(config.raw) == nil
        let paths = JudgeHistory.resolvePaths(
            judgeBodiesPath: usable ? config.raw["observability.local.judge_bodies_path"]?.string : nil,
            localPath: usable ? config.raw["observability.local.path"]?.string : nil,
            dataDirectory: context.dataDirectory,
            auditDBURL: context.auditDBURL
        )
        func isFile(_ url: URL) -> Bool {
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
        func resolved(_ url: URL) -> String { url.resolvingSymlinksInPath().path }
        func records(at url: URL) async -> (rows: [[String: String]], hasTable: Bool)? {
            // The bound audit database already has an open read-only handle.
            if resolved(url) == resolved(context.auditDBURL) {
                return await boundAudit.judgeResponseRecords(limit: limit)
            }
            let store = AuditStore(url: url)
            let result = await store.judgeResponseRecords(limit: limit)
            await store.close()
            return result
        }
        var sources: [(authoritative: Bool, records: (rows: [[String: String]], hasTable: Bool)?, name: String)] = []
        if isFile(paths.authoritative) {
            sources.append((true, await records(at: paths.authoritative), paths.authoritative.lastPathComponent))
        }
        if isFile(paths.legacy), resolved(paths.legacy) != resolved(paths.authoritative) {
            sources.append((false, await records(at: paths.legacy), paths.legacy.lastPathComponent))
        }
        guard generation == installationGeneration else { return JudgeHistoryResult() }
        return JudgeHistory.result(sources: sources, limit: limit)
    }

    // MARK: - Desktop notifications toggle (TUI Overview / Logs `b`)

    /// tui/app.py::_notifications_currently_enabled — `notifications.enabled`
    /// in config.yaml; the runtime's default on macOS is on.
    var runtimeNotificationsEnabled: Bool {
        config.raw["notifications.enabled"]?.bool ?? true
    }

    /// tui/screens/notifications.py::notifications_command — flip the
    /// runtime's desktop notifications with `defenseclaw setup notifications
    /// on|off --yes`, recorded in Activity. Only ever called from a confirmed
    /// click.
    func setRuntimeNotifications(enabled: Bool) {
        guard installationMutationsAllowed else { return }
        let action = enabled ? "on" : "off"
        selectedPanel = .activity
        Task {
            _ = await runCommand(
                title: "Turn desktop notifications \(action)",
                arguments: ["setup", "notifications", action, "--yes"],
                mutation: true,
                category: "setup",
                origin: "Overview",
                successEffects: ["Desktop notifications turned \(action)"],
                refreshOnSuccess: true
            )
        }
    }

    // MARK: - Panel deep links

    func openAlerts(filter: AlertPanelRequest) {
        alertPanelRequest = filter
        selectedPanel = .alerts
    }

    func consumeAlertPanelRequest() -> AlertPanelRequest? {
        defer { alertPanelRequest = nil }
        return alertPanelRequest
    }

    func openAudit(preset: String) {
        auditPresetRequest = preset
        selectedPanel = .audit
    }

    func consumeAuditPresetRequest() -> String? {
        defer { auditPresetRequest = nil }
        return auditPresetRequest
    }

    func openLogs(_ request: LogPanelRequest) {
        logPanelRequest = request
        selectedPanel = .logs
    }

    func consumeLogPanelRequest() -> LogPanelRequest? {
        defer { logPanelRequest = nil }
        return logPanelRequest
    }

    // MARK: - Self-update

    /// Check GitHub once per launch so a previous process's throttle cannot
    /// hide an update prompt, then recheck both releases every 6h by the pulse.
    func checkForUpdates(force: Bool = false) async {
        guard !updateOperationInProgress else { return }
        let now = Date().timeIntervalSince1970
        // A brief network outage at launch should not hide updates for six hours.
        let interval: TimeInterval = lastCheckFailed ? 15 * 60 : 6 * 3600
        guard force || !runtimeReleaseChecked || now - lastUpdateCheckTime >= interval else { return }
        lastUpdateCheckTime = now
        lastMacAppUpdateCheckTime = now
        lastRuntimeUpdateCheckTime = now

        let appRelease = await refreshMacAppUpdate(manual: force)
        let runtimeRelease = await refreshRuntimeUpdate(manual: force)
        lastCheckFailed = (appRelease == nil || runtimeRelease == nil)
    }

    /// Check only this macOS app. Used by Settings when the user wants to keep
    /// the DefenseClaw runtime untouched.
    func checkForMacAppUpdate(force: Bool = false) async {
        guard !updateOperationInProgress else { return }
        guard force || Date().timeIntervalSince1970 - lastMacAppUpdateCheckTime > 6 * 3600 else { return }
        lastMacAppUpdateCheckTime = Date().timeIntervalSince1970

        _ = await refreshMacAppUpdate(manual: force)
        lastCheckFailed = appUpdateCheckFailed || runtimeUpdateCheckFailed
    }

    /// Check only the underlying DefenseClaw runtime.
    func checkForRuntimeUpdate(force: Bool = false) async {
        guard !updateOperationInProgress else { return }
        // Always refresh the local version. Only the network release lookup is
        // subject to the six-hour throttle.
        await refreshInstalledRuntimeVersion()
        guard force || !runtimeReleaseChecked || Date().timeIntervalSince1970 - lastRuntimeUpdateCheckTime > 6 * 3600 else { return }
        lastRuntimeUpdateCheckTime = Date().timeIntervalSince1970

        _ = await refreshRuntimeUpdate(manual: force, refreshInstalledVersion: false)
        lastCheckFailed = appUpdateCheckFailed || runtimeUpdateCheckFailed
    }

    private func refreshMacAppUpdate(manual: Bool) async -> ReleaseInfo? {
        upgradeState = .checking
        defer {
            if upgradeState == .checking { upgradeState = .idle }
        }

        // Mac app. A nil release means the check FAILED (offline, API rate
        // limit) — keep any previously known update rather than clearing it.
        let appRelease = await updater.latestRelease()
        if let release = appRelease {
            appUpdateCheckFailed = false
            publishedAppVersion = release.version
            if UpdateChecker.isNewer(release.version, than: UpdateChecker.currentVersion) {
                if manual || release.version != availableUpdate?.version { updateBannerDismissed = false }
                availableUpdate = release
            } else {
                availableUpdate = nil
            }
        } else {
            appUpdateCheckFailed = true
        }
        return appRelease
    }

    /// Detect the locally installed CLI without contacting GitHub. Settings
    /// calls this when opened, and startup calls it even when release checks
    /// are still inside their persisted throttle window.
    func refreshExistingRuntimeInstallation() async -> RuntimeInstallFilesystem.ExistingRuntime? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if let existing = RuntimeInstallFilesystem.existingRuntime(
            home: home,
            dataHome: installationContext.homeRoot.path,
            venvDir: installationContext.venvURL.path,
            selectedCLI: await cli.locateBinary()
        ) {
            existingRuntimeInstallation = existing
            return existing
        }
        if let cliPath = await cli.locateBinary() {
            let existing = RuntimeInstallFilesystem.ExistingRuntime(
                marker: cliPath,
                kind: .installed
            )
            existingRuntimeInstallation = existing
            return existing
        }
        if let gatewayPath = await cli.locateBinary(named: "defenseclaw-gateway") {
            let existing = RuntimeInstallFilesystem.ExistingRuntime(
                marker: gatewayPath,
                kind: .installed
            )
            existingRuntimeInstallation = existing
            return existing
        }
        existingRuntimeInstallation = nil
        return nil
    }

    func refreshInstalledRuntimeVersion(upgradeRunID: UUID? = nil) async {
        guard !runtimeVersionCheckInProgress, !installationBindInProgress,
              runtimeUpgradeRunID == nil || runtimeUpgradeRunID == upgradeRunID else { return }
        let generation = installationGeneration
        runtimeVersionCheckInProgress = true
        defer { runtimeVersionCheckInProgress = false }

        _ = await refreshExistingRuntimeInstallation()
        guard installationSnapshotIsCurrent(generation) else { return }
        let locatedBinary = await cli.locateBinary()
        guard installationSnapshotIsCurrent(generation) else { return }
        guard locatedBinary != nil else {
            installedRuntimeVersion = nil
            availableRuntimeUpdate = nil
            runtimeSetupCommands = nil
            runtimeDiscoveryCommands = nil
            runtimeRootCommands = nil
            runtimeVersionError = "DefenseClaw CLI not found. Set its path in Connection."
            return
        }

        let result = await cli.run(arguments: ["--version"], mutation: false)
        guard installationSnapshotIsCurrent(generation) else { return }
        if result.succeeded, let version = UpdateChecker.parseVersion(result.output) {
            installedRuntimeVersion = version
            if let update = availableRuntimeUpdate, !UpdateChecker.isNewer(update.version, than: version) {
                availableRuntimeUpdate = nil
            }
            let setupHelp = await cli.run(arguments: ["setup", "--help"], mutation: false)
            guard installationSnapshotIsCurrent(generation) else { return }
            runtimeSetupCommands = setupHelp.succeeded
                ? CommandRegistry.setupCommands(from: setupHelp.output)
                : nil
            let runtimeHelp = await cli.run(arguments: ["agent", "discovery", "runtime", "--help"], mutation: false)
            guard installationSnapshotIsCurrent(generation) else { return }
            runtimeDiscoveryCommands = runtimeHelp.succeeded
                ? CommandRegistry.setupCommands(from: runtimeHelp.output) : nil
            let rootHelp = await cli.run(arguments: ["--help"], mutation: false)
            guard installationSnapshotIsCurrent(generation) else { return }
            runtimeRootCommands = rootHelp.succeeded
                ? CommandRegistry.setupCommands(from: rootHelp.output) : nil
            runtimeVersionError = nil
            // A detected, working CLI supersedes an earlier bundled-install
            // failure (e.g. the user installed via the shell script instead);
            // don't leave a stale red "failed" label for the life of this
            // menu-bar process. Activity retains the full failure record.
            if case .failed = runtimeInstallState { runtimeInstallState = .idle }
        } else {
            installedRuntimeVersion = nil
            availableRuntimeUpdate = nil
            runtimeSetupCommands = nil
            runtimeDiscoveryCommands = nil
            runtimeRootCommands = nil
            runtimeVersionError = result.succeeded
                ? "Could not read the installed runtime version."
                : "Runtime version check failed (exit \(result.exitCode))."
        }
    }

    private func refreshRuntimeUpdate(manual: Bool, refreshInstalledVersion: Bool = true) async -> ReleaseInfo? {
        runtimeUpgradeState = .checking
        defer {
            if runtimeUpgradeState == .checking { runtimeUpgradeState = .idle }
        }

        // DefenseClaw runtime: installed via `defenseclaw --version`,
        // latest from the upstream repo's releases.
        if refreshInstalledVersion {
            await refreshInstalledRuntimeVersion()
        }
        // Check release availability even for source installs. Showing a newer
        // release never authorizes replacing an operator-managed checkout.
        let runtimeRelease = await updater.latestRuntimeRelease()
        runtimeReleaseChecked = true
        runtimeUpdateCheckFailed = runtimeRelease == nil
        if let runtimeRelease { publishedRuntimeVersion = runtimeRelease.version }
        if let installed = installedRuntimeVersion, let latest = runtimeRelease {
            if UpdateChecker.isNewer(latest.version, than: installed) {
                if manual || latest.version != availableRuntimeUpdate?.version { runtimeBannerDismissed = false }
                availableRuntimeUpdate = latest
            } else {
                availableRuntimeUpdate = nil
            }
        } else if installedRuntimeVersion == nil {
            availableRuntimeUpdate = nil
        }
        return runtimeRelease
    }

    /// Summarize the runtime updater's failure while retaining full redacted
    /// output in Activity and Settings.
    nonisolated static func summarizeUpgradeFailure(_ output: String, exitCode: Int32) -> String {
        if output.contains("No solution found when resolving dependencies") {
            // Pull the conflicting package names if present, for specificity.
            let pkg = output.contains("cisco-ai-mcp-scanner") ? "cisco-ai-mcp-scanner" : "a dependency"
            return "Upstream packaging conflict in this DefenseClaw release: its Python wheel and \(pkg) pin incompatible versions of the same library, so it cannot be installed in any environment. This is a bug in the release itself — not the app — and there is no upgrade flag that fixes it. Wait for a corrected upstream release. (Copy Full Upgrade Log in Settings for details.)"
        }
        if output.localizedCaseInsensitiveContains("could not determine latest release") {
            return "Couldn't reach the release server (offline or GitHub rate-limited). Try again shortly."
        }
        // Fall back to the most meaningful single line.
        let errorLine = RuntimeUpgradeAgents.failureSummary(output)
        return errorLine ?? "defenseclaw upgrade exited \(exitCode). See Copy Full Upgrade Log in Settings."
    }

    func performBothUpgrades() {
        guard let app = availableUpdate, let runtime = availableRuntimeUpdate,
              !sourceDevelopmentRuntimeDetected, !updateOperationInProgress else { return }
        Task {
            guard availableRuntimeUpdate == runtime, availableUpdate == app,
                  await runRuntimeUpgradeIfAvailable(), availableUpdate == app else { return }
            performUpgrade()
        }
    }

    func performRuntimeUpgrade() {
        Task {
            _ = await runRuntimeUpgradeIfAvailable()
        }
    }

    struct SourceRuntimeSwitchRequest: Equatable {
        let release: ReleaseInfo
        let installedVersion: String
        let context: InstallationContext
        let plan: RuntimeInstallFilesystem.SourceSwitchPlan
        let binaryOverride: String?
    }

    var sourceRuntimeSwitchRequest: SourceRuntimeSwitchRequest? {
        guard sourceDevelopmentRuntimeDetected, installationMutationsAllowed,
              !updateOperationInProgress, !runtimeVersionCheckInProgress,
              let installed = installedRuntimeVersion, installed.hasPrefix("1."),
              let release = availableRuntimeUpdate, release.version.hasPrefix("1."),
              UpdateChecker.isNewer(release.version, than: installed) else { return nil }
        let override = UserDefaults.standard.string(forKey: CLIRunner.pathOverrideKey)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let plan = RuntimeInstallFilesystem.sourceSwitchPlan(home: home,
            dataHome: installationContext.homeRoot.path, config: installationContext.configURL.path,
            selectedCLI: override ?? installationContext.runtimeCLIURL.path) else { return nil }
        let targetVenv = installationContext.homeRoot.appendingPathComponent(".venv").resolvingSymlinksInPath().path
        if let pinned = ProcessInfo.processInfo.environment["DEFENSECLAW_VENV"],
           URL(fileURLWithPath: pinned).resolvingSymlinksInPath().path != targetVenv { return nil }
        return SourceRuntimeSwitchRequest(release: release, installedVersion: installed,
            context: installationContext, plan: plan, binaryOverride: override)
    }

    func performSourceRuntimeSwitch(_ request: SourceRuntimeSwitchRequest) {
        guard runtimeUpgradeRunID == nil else { return }
        guard sourceRuntimeSwitchRequest == request else {
            runtimeUpgradeState = .failed("The runtime selection or available release changed. Review it and confirm the switch again.")
            return
        }
        Task { _ = await runRuntimeUpgradeIfAvailable(sourceSwitch: request) }
    }

    func stopOpenCodeAndUpgrade(_ request: OpenCodeUpgradeRetry) {
        guard runtimeUpgradeRunID == nil, !updateOperationInProgress else { return }
        guard openCodeUpgradeRetry == request, request.context == installationContext,
              request.release == availableRuntimeUpdate else {
            runtimeUpgradeState = .failed("The runtime selection or available release changed. Retry the upgrade before stopping OpenCode.")
            openCodeUpgradeRetry = nil
            return
        }
        Task { _ = await runRuntimeUpgradeIfAvailable(sourceSwitch: request.sourceSwitch, openCodeConsent: request) }
    }

    private func runRuntimeUpgradeIfAvailable(sourceSwitch: SourceRuntimeSwitchRequest? = nil, openCodeConsent: OpenCodeUpgradeRetry? = nil) async -> Bool {
        guard runtimeUpgradeRunID == nil, !updateOperationInProgress,
              !installationBindInProgress, !runtimeVersionCheckInProgress else { return false }
        guard installationMutationsAllowed else {
            runtimeUpgradeState = .failed(installationReadOnlyReason ?? "This installation is read only.")
            return false
        }
        guard !activity.entries.contains(where: { $0.status.isActive }),
              !firstRunSetupInProgress, !gatewayStartupInProgress else {
            runtimeUpgradeState = .failed("Wait for the current command or setup to finish, then retry the runtime upgrade.")
            return false
        }
        let runID = UUID()
        let generation = installationGeneration
        let context = installationContext
        runtimeUpgradeRunID = runID
        openCodeUpgradeRetry = nil
        runtimeUpgradeState = .checking
        runtimeUpgradeLog = ""
        runtimeUpgradeLogTail = ""
        defer {
            runtimeUpgradeRunID = nil
            if runtimeUpgradeState == .checking { runtimeUpgradeState = .idle }
        }
        // Refresh both provenance and version immediately before mutation.
        await refreshInstalledRuntimeVersion(upgradeRunID: runID)
        guard installationSnapshotIsCurrent(generation), selectedInstallationContext() == context else { return false }
        if let request = sourceSwitch {
            guard sourceDevelopmentRuntimeDetected, request.context == context,
                  request.release == availableRuntimeUpdate, request.installedVersion == installedRuntimeVersion,
                  request.binaryOverride == UserDefaults.standard.string(forKey: CLIRunner.pathOverrideKey),
                  RuntimeInstallFilesystem.sourceSwitchPlan(home: FileManager.default.homeDirectoryForCurrentUser.path,
                    dataHome: context.homeRoot.path, config: context.configURL.path,
                    selectedCLI: await cli.locateBinary() ?? "") == request.plan else {
                runtimeUpgradeState = .failed("The source installation changed. Review it and confirm the switch again.")
                return false
            }
        }
        if sourceDevelopmentRuntimeDetected, sourceSwitch == nil {
            runtimeUpgradeLog = runtimeInstallationPolicyNotice ?? "Source/development runtime left unchanged."
            return true
        }
        guard let installed = installedRuntimeVersion else {
            runtimeUpgradeState = .failed(runtimeVersionError ?? "Could not verify the installed runtime version.")
            return false
        }
        guard let release = availableRuntimeUpdate,
              UpdateChecker.isNewer(release.version, than: installed) else { return true }
        guard let selectedCLI = await cli.locateBinary(), installationSnapshotIsCurrent(generation) else { return false }
        // Confirmation is scoped to the installation, executable and release shown.
        // Recheck after the awaited version/path probes, not just when the button is pressed.
        if let consent = openCodeConsent,
           consent.context != context || consent.release != release || consent.cliPath != selectedCLI {
            runtimeUpgradeState = .failed("The runtime selection or available release changed. Retry the upgrade before stopping OpenCode.")
            return false
        }
        // Legacy release protocols retain their authenticated resolver workflow.
        guard release.version.hasPrefix("1.") else {
            guard let command = RuntimeUpgradeResolverCommand.authenticated(releaseTag: release.tag) else {
                runtimeUpgradeState = .failed("The available release identifier is not canonical.")
                return false
            }
            let guidance = "This legacy release requires the authenticated upgrade resolver in Terminal."
            runtimeUpgradeLog = guidance
            runtimeUpgradeState = .actionRequired(guidance: guidance, command: command)
            return false
        }
        guard let invocation = RuntimeUpgradeResolverCommand.invocation(cliPath: selectedCLI,
                home: context.homeRoot.path, config: context.configURL.path,
                venv: sourceSwitch == nil ? context.venvURL.path : context.homeRoot.appendingPathComponent(".venv").path, releaseTag: release.tag),
              invocation.arguments.last == release.version else {
            runtimeUpgradeState = .failed("The available release version or selected installation paths are invalid. Nothing was changed.")
            return false
        }
        guard await cli.beginExclusiveOperation(id: runID) else {
            runtimeUpgradeState = .failed("A runtime command is still running. Wait for it to finish, then retry the upgrade.")
            return false
        }
        runtimeUpgradeState = .installing
        await audit.setSuspendedForUpgrade(true)
        let result = await runCommand(runID: runID, title: sourceSwitch == nil ? "Upgrade DefenseClaw runtime to \(release.version)" : "Switch to published runtime \(release.version)",
            binary: invocation.binary, arguments: invocation.arguments, stopOpenCodeForUpgrade: openCodeConsent != nil, environment: invocation.environment,
            category: "upgrade", origin: "Runtime Update")
        runtimeUpgradeLog = activity.entries.first(where: { $0.id == runID })?.output ?? result.output
        var verified = false
        if result.succeeded {
            let check = await cli.run(binary: sourceSwitch?.plan.releaseCLI ?? invocation.binary, arguments: ["--version"], mutation: false, runID: runID)
            if check.succeeded, let version = UpdateChecker.parseVersion(check.output) {
                verified = version == release.version || UpdateChecker.isNewer(version, than: release.version)
            }
        }
        if let request = sourceSwitch, verified {
            verified = RuntimeInstallFilesystem.selectedReleaseReplacedSource(
                home: FileManager.default.homeDirectoryForCurrentUser.path,
                dataHome: context.homeRoot.path, selectedCLI: request.plan.releaseCLI)
                && request.binaryOverride == UserDefaults.standard.string(forKey: CLIRunner.pathOverrideKey)
        }
        await audit.setSuspendedForUpgrade(false)
        await cli.endExclusiveOperation(id: runID)
        if let request = sourceSwitch, verified {
            // Switch app selection only after verifying the updater's launcher
            // swap. Never rewrite or delete source metadata ourselves.
            if request.binaryOverride != nil {
                UserDefaults.standard.set(request.plan.launcher, forKey: CLIRunner.pathOverrideKey)
            }
            let savedLog = runtimeUpgradeLog
            await cli.invalidateBinaryCache()
            await bindSelectedInstallation(upgradeRunID: runID)
            runtimeUpgradeLog = savedLog
        }
        await refreshInstalledRuntimeVersion(upgradeRunID: runID)
        runtimeUpgradeLogTail = runtimeUpgradeLog.split(separator: "\n").last.map(String.init) ?? ""
        if verified {
            runtimeUpgradeState = .idle
            reloadConfig()
            NotificationCenter.default.post(name: .dcRefreshPanel, object: nil)
            return true
        }
        let failure = result.succeeded
            ? "The updater finished, but the installed runtime could not be verified as \(release.version) or newer. See Activity for output."
            : (result.cancelled ? "Runtime upgrade cancelled. Check Activity and the installed runtime before retrying."
               : Self.summarizeUpgradeFailure(runtimeUpgradeLog, exitCode: result.exitCode))
        if result.runtimeUpgradeNeedsOpenCodeStop, !result.cancelled {
            openCodeUpgradeRetry = OpenCodeUpgradeRetry(release: release, context: context, sourceSwitch: sourceSwitch, cliPath: selectedCLI)
        }
        runtimeUpgradeState = .failed(failure)
        return false
    }

    /// Targets the installation that produced the warning. The installed CLI
    /// authenticates the release-owned resolver before replacing any audit
    /// files; the app only prepares the explicit operator command.
    func auditStoreRecoveryCommand(
        expectedGeneration: Int,
        expectedBinaryPath: String?
    ) async -> String? {
        guard installationSnapshotIsCurrent(expectedGeneration) else { return nil }
        guard let expectedBinaryPath,
              await cli.locateBinary() == expectedBinaryPath else { return nil }
        let versionResult = await cli.run(
            binary: expectedBinaryPath,
            arguments: ["--version"],
            mutation: false
        )
        guard installationSnapshotIsCurrent(expectedGeneration),
              await cli.locateBinary() == expectedBinaryPath,
              versionResult.succeeded,
              let installedVersion = UpdateChecker.parseVersion(versionResult.output) else {
            return nil
        }
        return RuntimeAuditRecoveryCommand.command(for: RuntimeAuditRecoveryTarget(
            homeRoot: installationContext.homeRoot,
            configURL: installationContext.configURL,
            venvURL: installationContext.venvURL,
            runtimeCLIURL: URL(fileURLWithPath: expectedBinaryPath, isDirectory: false),
            installedVersion: installedVersion,
            permitsMutation: installationContext.permitsMutation
        ))
    }

    /// Download, install over the current bundle, and restart the app.
    func performUpgrade() {
        guard runtimeUpgradeRunID == nil, !updateOperationInProgress,
              let release = availableUpdate else { return }
        upgradeState = .downloading
        Task {
            let failure = await updater.downloadAndInstall(release) { state in
                Task { @MainActor in self.upgradeState = state }
            }
            if let failure {
                upgradeState = .failed(failure)
            }
            // On success the app terminates and relaunches — nothing to do here.
        }
    }

    // MARK: - Services card (Overview hero, parity with the TUI SERVICES panel)

    /// The nine SERVICES rows mirrored from the TUI's `service_cards()`, in the
    /// same order: each carries a runtime state (from /health) and a one-line
    /// detail sourced from the matching subsystem's details and/or config.
    var services: [ServiceStatus] {
        let running = Set(["running", "active", "enabled"])

        // Agent: roll the per-connector states into one aggregate, the way an
        // operator reads the CONNECTORS table — running only when all are up,
        // degraded when some are, disabled when every one is down/absent.
        let connStates = health.connectors.map { $0.state.lowercased() }
        let up = connStates.filter { running.contains($0) }.count
        let roster = config.connectors
        let disabledN = roster.filter { connectorIsDisabled($0) }.count
        let rosterTotal = roster.count
        let enabledTotal = max(rosterTotal - disabledN, 0)
        let multiConnector = rosterTotal > 1

        let agentState: String = {
            // TUI: health None → "unknown" unconditionally.
            guard gatewayReachable else { return "unknown" }
            guard multiConnector else {
                // Single-connector: the primary connector's live state.
                return health.primaryConnector?.state.nonEmpty ?? "unknown"
            }
            guard !connStates.isEmpty else {
                // No live rows: every rostered connector killed → disabled;
                // else a pre-connectors[] gateway falls back to the singular
                // primary connector's state.
                if rosterTotal > 0, disabledN == rosterTotal { return "disabled" }
                return health.primaryConnector?.state.nonEmpty ?? "unknown"
            }
            if up == connStates.count { return "running" }
            if up > 0 { return "degraded" }
            return connStates.first ?? "unknown"
        }()
        let agentDetail: String = {
            guard multiConnector else {
                // Single-connector: friendly name + live counters, or the
                // configured-but-not-connected hint (TUI agent_detail).
                let configured = (config.connectorMode ?? config.connectorName ?? "")
                guard let primary = health.primaryConnector else {
                    return configured.isEmpty ? "" : "\(friendlyConnectorName(configured)) (configured, not connected)"
                }
                var parts = [friendlyConnectorName(primary.name)]
                if !primary.toolInspectionMode.isEmpty { parts.append(primary.toolInspectionMode) }
                if primary.requests > 0 { parts.append("\(primary.requests) req") }
                if primary.toolBlocks > 0 { parts.append("\(primary.toolBlocks) tool blocks") }
                if primary.subprocessBlocks > 0 { parts.append("\(primary.subprocessBlocks) subprocess blocks") }
                return parts.joined(separator: " - ")
            }
            if disabledN == 0 {
                if connStates.isEmpty { return "\(rosterTotal) connectors configured" }
                if up == rosterTotal { return "\(rosterTotal) connectors active" }
                return "\(up)/\(rosterTotal) connectors running"
            }
            // One or more kill switches: report the disabled count separately.
            let suffix = " · \(disabledN) disabled"
            if enabledTotal == 0 { return "0 active\(suffix)" }
            if !connStates.isEmpty, up < enabledTotal { return "\(up)/\(enabledTotal) running\(suffix)" }
            return "\(enabledTotal) active\(suffix)"
        }()

        func sub(_ key: String) -> HealthSnapshot.Subsystem? { health.subsystem(key) }
        func state(_ key: String, default def: String = "disabled") -> String {
            sub(key)?.state ?? def
        }

        // Gateway: standalone-mode summary when disabled, else uptime.
        // `health.gateway` is the OpenClaw fleet uplink. A hook-only roster
        // never uses it, so its "disabled" says nothing about the sidecar:
        // the row then shows the sidecar's own availability and uptime
        // (overview_state.py::subsystem_state / gateway_detail).
        let uplinkUnused = fleetUplinkUnused
        let gatewayDetail: String = {
            let g = sub("gateway")
            if !uplinkUnused, (g?.state.lowercased() ?? "") == "disabled",
               let summary = g?.details["summary"], !summary.isEmpty {
                return summary
            }
            let secs = health.uptimeMs / 1000
            guard secs > 0 else { return "" }
            let h = secs / 3600, m = (secs % 3600) / 60
            return h > 0 ? "up \(h)h \(m)m" : "up \(m)m"
        }()
        let gatewayState = uplinkUnused ? gatewayAvailability.state : state("gateway")
        // Telemetry: a failing export is not a healthy service
        // (overview_state.py::subsystem_state, GAP-2432).
        let telemetryState: String = {
            let reported = state("telemetry")
            let healthy = ["running", "healthy"].contains(reported.trimmingCharacters(in: .whitespaces).lowercased())
            return healthy && !health.failingExportDestinations.isEmpty ? "degraded" : reported
        }()

        // Watchdog: "N skill dirs, M plugin dirs".
        let watchdogDetail: String = {
            guard let d = sub("watcher")?.details else { return "" }
            var parts: [String] = []
            if let s = d["skill_dirs"] { parts.append("\(s) skill dirs") }
            if let p = d["plugin_dirs"] { parts.append("\(p) plugin dirs") }
            return parts.joined(separator: ", ")
        }()

        // Guardrail: from config (mode, port, rule pack) — only when enabled.
        let guardrailDetail: String = {
            guard config.guardrailEnabled else { return "" }
            var parts: [String] = []
            if let m = config.guardrailMode, !m.isEmpty { parts.append(m) }
            // Hook checks the rules decided without a judge verdict, then the
            // judge's state, right after the mode (TUI guardrail_detail).
            let judge = sub("guardrail")?.details ?? [:]
            if let fallbacks = judge["judge_fallbacks"].flatMap({ Int($0) }), fallbacks > 0 { parts.append("fallbacks \(fallbacks)") }
            if let judgeState = judge["judge_state"], ["failing", "degraded"].contains(judgeState) {
                parts.append("judge \(judgeState): \(judge["judge_failed_calls"] ?? "0")/\(judge["judge_recent_calls"] ?? "0") calls failed")
            }
            if let p = config.guardrailPort { parts.append("port \(p)") }
            if !config.guardrailRulePack.isEmpty { parts.append(config.guardrailRulePack) }
            return parts.joined(separator: ", ")
        }()

        // AI Discovery: "N active, M new, mode".
        let aiDetail: String = {
            guard let d = sub("ai_discovery")?.details else { return "" }
            var parts: [String] = []
            if let a = d["active_signals"] { parts.append("\(a) active") }
            if let n = d["new_signals"] { parts.append("\(n) new") }
            if let mode = d["mode"], !mode.isEmpty { parts.append(mode) }
            return parts.joined(separator: ", ")
        }()

        var rows = [
            ServiceStatus(key: "gateway", name: "Gateway", state: gatewayState, detail: gatewayDetail),
            ServiceStatus(key: "agent", name: "Agent", state: agentState, detail: agentDetail),
            ServiceStatus(key: "watchdog", name: "Watchdog", state: state("watcher"), detail: watchdogDetail),
            ServiceStatus(key: "guardrail", name: "Guardrail", state: state("guardrail"), detail: guardrailDetail),
            ServiceStatus(key: "api", name: "API", state: state("api"), detail: sub("api")?.details["addr"] ?? ""),
        ]
        // The gateway does not always report sink health; a permanent
        // "disabled" row for a service nobody reported only adds noise, so
        // the row exists only when /health names it (tui/app.py
        // ::_service_reported, GAP-1158).
        if let sinks = sub("sinks"),
           !["", "unknown"].contains(sinks.state.trimmingCharacters(in: .whitespaces).lowercased()) {
            // Deliberate Mac extra: the TUI leaves the Sinks detail empty,
            // but the /health summary ("1 of 1 enabled") is worth showing.
            rows.append(ServiceStatus(key: "sinks", name: "Sinks", state: sinks.state,
                                      detail: sinks.details["summary"] ?? ""))
        }
        rows += [
            ServiceStatus(key: "telemetry", name: "Telemetry", state: telemetryState,
                          detail: health.telemetryDetail),
            ServiceStatus(key: "ai_discovery", name: "AI Discovery", state: state("ai_discovery"), detail: aiDetail),
            ServiceStatus(key: "sandbox", name: "Sandbox", state: state("sandbox"), detail: ""),
        ]
        return rows
    }

    /// overview_state.py::_fleet_uplink_unused — the OpenClaw fleet uplink is
    /// off and no configured connector would use it. Only the proxy
    /// connectors (OpenClaw, ZeptoClaw) talk to a fleet; with no connector
    /// configured yet the daemon's own wording stays.
    var fleetUplinkUnused: Bool {
        guard gatewayReachable,
              (health.subsystem("gateway")?.state ?? "").trimmingCharacters(in: .whitespaces).lowercased() == "disabled"
        else { return false }
        var names = Set((config.connectors + Array(config.connectorModes.keys)).map(ConnectorOnboarding.normalizedConnector))
        names.insert(ConnectorOnboarding.normalizedConnector(config.connectorName ?? ""))
        names.insert(ConnectorOnboarding.normalizedConnector(config.displayClawMode))
        names.remove("")
        return !names.isEmpty && names.isDisjoint(with: ["openclaw", "zeptoclaw"])
    }

    /// overview_state.py::gateway_availability_from_health — whether the
    /// local sidecar is up. A /health answer with the fleet uplink disabled
    /// still proves the daemon is online, the normal hook-only topology.
    var gatewayAvailability: (state: String, detail: String) {
        guard gatewayReachable else { return ("offline", "") }
        func normalized(_ key: String) -> String {
            (health.subsystem(key)?.state ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        }
        func detail(_ key: String) -> String {
            let subsystem = health.subsystem(key)
            return subsystem?.detail?.nonEmpty ?? subsystem?.details["summary"] ?? ""
        }
        switch normalized("api") {
        case "stopped", "offline", "down": return ("offline", detail("api"))
        case "error", "failed": return ("error", detail("api"))
        case "starting", "reconnecting": return ("starting", detail("api"))
        default: break
        }
        switch normalized("gateway") {
        case "running", "ready", "healthy", "ok", "active", "disabled": return ("running", detail("gateway"))
        case "starting", "reconnecting": return ("starting", detail("gateway"))
        case "stopped", "offline", "down": return ("offline", detail("gateway"))
        case "error", "failed": return ("error", detail("gateway"))
        default: return ("unknown", detail("gateway"))
        }
    }

    // MARK: - Command-output chrome (TUI Y / Ctrl+S / Shift+D)

    /// The TUI's Y yank: copy the LAST command's output body (no header) to
    /// the clipboard, with the two warn cases surfaced as notifications.
    func copyLastCommandOutput() {
        guard let entry = activity.entries.first else {
            toast(.warn, "No command output to copy yet.")
            return
        }
        let body = entry.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            toast(.warn, "Last command produced no output.")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.output, forType: .string)
        toast(.success, "Copied last output to clipboard (\(entry.output.count) characters).")
    }

    /// The TUI Activity panel's `!`: run a finished entry's command again,
    /// through the same recorded path. Only entries that kept a rerun plan
    /// qualify (CommandActivityEntry.Rerun.plan), and a mutation is run only
    /// on an installation that allows one; the caller confirms it first.
    func rerunActivityEntry(_ entry: CommandActivityEntry) {
        guard let rerun = entry.rerun, entry.finishedAt != nil else { return }
        guard !rerun.mutation || installationMutationsAllowed else {
            toast(.warn, installationReadOnlyReason ?? "This installation is read only.")
            return
        }
        Task {
            await runCommand(
                title: entry.title, binary: rerun.binary, arguments: rerun.arguments,
                mutation: rerun.mutation, category: entry.category, origin: "Activity",
                refreshOnSuccess: rerun.mutation
            )
        }
    }

    /// Write one entry's output, with the run-header preamble, where the
    /// person chooses (the TUI saves any Activity entry, not only the last).
    func activityExportText(_ entry: CommandActivityEntry) -> String {
        let iso = ISO8601DateFormatter()
        return """
        # \(entry.command)
        # \(entry.statusLabel.lowercased())
        # started \(iso.string(from: entry.startedAt))
        # saved   \(iso.string(from: Date()))

        """ + entry.output + "\n"
    }

    /// The TUI's Ctrl+S: write the last command's output (with the run-header
    /// preamble) to <data_dir>/last-run.log with mode 0600 from creation.
    func exportLastCommandOutput() {
        guard let entry = activity.entries.first else {
            toast(.warn, "No command output to save yet.")
            return
        }
        let iso = ISO8601DateFormatter()
        let header = """
        # \(entry.command)
        # \(entry.statusLabel.lowercased())
        # started \(iso.string(from: entry.startedAt))
        # saved   \(iso.string(from: Date()))

        """
        guard installationMutationsAllowed else {
            toast(.warn, installationReadOnlyReason ?? "This installation is read only.")
            return
        }
        let target = installationContext.dataDirectory.appendingPathComponent("last-run.log")
        do {
            try SecureFileWriter.write(header + entry.output + "\n", to: target)
            toast(.success, "Wrote last-run.log → \(target.path)")
        } catch {
            toast(.error, "Save failed: \(error.localizedDescription)")
        }
    }

    /// The TUI's Shift+D background diagnose: run `defenseclaw doctor`
    /// silently (no panel switch, no Activity entry), report a one-line
    /// summary, and reload the doctor cache it rewrites.
    func runBackgroundDiagnose() {
        guard !diagnoseRunning, !installationBindInProgress else {
            toast(.info, "Diagnose already running — waiting for the current probe to finish.")
            return
        }
        let generation = installationGeneration
        let dataDirectory = installationContext.dataDirectory
        diagnoseRunning = true
        toast(.info, "Running defenseclaw doctor…")
        Task {
            // TUI: 60s budget, then kill the probe.
            let runID = UUID()
            let watchdog = Task {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { await cli.cancel(runID: runID) }
            }
            let result = await cli.run(arguments: ["doctor"], mutation: true, runID: runID)
            watchdog.cancel()
            diagnoseRunning = false
            guard installationSnapshotIsCurrent(generation) else { return }
            doctorCache = DoctorCache.load(dataDirectory: dataDirectory) ?? doctorCache
            let lines = result.output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            let summary = Self.diagnoseSummaryLine(lines)
            if result.succeeded {
                toast(.success, "Doctor OK · " + (summary.isEmpty ? "All checks completed." : summary), title: "Doctor OK")
            } else {
                toast(.error, "Doctor exit \(result.exitCode)" + ((lines.last ?? "").isEmpty ? "" : " · \(lines.last ?? "")"), title: "Doctor exit \(result.exitCode)")
            }
        }
    }

    /// TUI _diagnose_summary_line: prefer a "summary" line, then known result
    /// needles scanned in reverse, then the first line.
    private static func diagnoseSummaryLine(_ lines: [String]) -> String {
        func trimmed(_ line: String) -> String {
            line.trimmingCharacters(in: CharacterSet(charactersIn: ": -=")).trimmingCharacters(in: .whitespaces)
        }
        if let summary = lines.last(where: { $0.lowercased().contains("summary") }) {
            return trimmed(summary)
        }
        for needle in ["checks passed", "issues detected", "issue(s)", "failures", "errors", "ok"] {
            if let hit = lines.reversed().first(where: { $0.lowercased().contains(needle) }) {
                return trimmed(hit)
            }
        }
        return lines.first.map(trimmed) ?? ""
    }

    // MARK: - Attention notices (TUI build_notices, emission order = display order)

    /// Earliest connector session start from /health connectors[].since —
    /// nil means no live session window (fall back to all-time counts).
    var sessionStart: Date? {
        health.connectors.compactMap(\.since).min()
            ?? health.primaryConnector?.since
            ?? health.subsystem("guardrail")?.since
    }

    /// High-confidence local agents that DefenseClaw knows how to configure but
    /// which are absent from both config and live /health. These are surfaced as
    /// unmanaged candidates; discovery alone never changes enforcement state.
    var detectedUnconfiguredConnectors: [ConnectorRegistrationCandidate] {
        var managed = Set(config.connectors.map(ConnectorOnboarding.normalizedConnector))
        if let legacy = config.connectorName?.nonEmpty {
            managed.insert(ConnectorOnboarding.normalizedConnector(legacy))
        }
        for name in health.connectors.map(\.name) {
            managed.insert(ConnectorOnboarding.normalizedConnector(name))
        }
        if let primary = health.primaryConnector?.name.nonEmpty {
            managed.insert(ConnectorOnboarding.normalizedConnector(primary))
        }

        var best: [String: ConnectorRegistrationCandidate] = [:]
        for signal in aiSnapshot.signals {
            let name = ConnectorOnboarding.normalizedConnector(signal.supportedConnector)
            let score = max(signal.confidence, signal.identityScore, signal.presenceScore)
            guard !name.isEmpty,
                  signal.state.lowercased() != "gone",
                  score >= 0.8,
                  // Presence must agree (a leftover config dir from an
                  // uninstalled agent keeps identity high forever while
                  // presence decays with the confidence half-life). Older
                  // gateways that omit the axis remain compatible, but an
                  // explicitly reported zero is a real very-low score.
                  signal.hasEligiblePresence(minimum: 0.8),
                  // Only hook connectors have the additive one-click path;
                  // proxy connectors need their dedicated Setup flow.
                  TUIWizards.hookConnectors.contains(name),
                  !managed.contains(name)
            else { continue }

            let candidate = ConnectorRegistrationCandidate(
                name: name,
                confidence: score,
                lastSeen: signal.lastSeen ?? signal.lastActive,
                canConfigureInline: TUIWizards.hookConnectors.contains(name)
            )
            if let current = best[name] {
                let currentDate = current.lastSeen ?? .distantPast
                let candidateDate = candidate.lastSeen ?? .distantPast
                if candidate.confidence < current.confidence
                    || (candidate.confidence == current.confidence && candidateDate <= currentDate) {
                    continue
                }
            }
            best[name] = candidate
        }
        return Self.knownConnectors.compactMap { best[$0] }
    }

    /// Gateway start / stop / restart, shared by Overview and the Gateway
    /// menu. Runs `defenseclaw-gateway <action>` through runCommand and shows
    /// Activity so the live output is visible. `action` comes only from the
    /// fixed UI call sites.
    func runGatewayLifecycle(_ action: String) {
        guard ["start", "stop", "restart"].contains(action) else { return }
        let effect: String
        switch action {
        case "start": effect = "Gateway started"
        case "stop": effect = "Gateway stopped"
        default: effect = "Gateway restarted"
        }
        selectedPanel = .activity
        Task {
            _ = await runCommand(
                title: Self.gatewayActionTitle(action.capitalized),
                binary: "defenseclaw-gateway",
                arguments: [action],
                mutation: true,
                category: "daemon",
                origin: "Overview",
                successEffects: [effect],
                refreshOnSuccess: true
            )
        }
    }

    func requestGatewayAction(_ action: GatewayAdminAction) {
        AppDelegate.openMainWindow()
        pendingGatewayAction = action
    }

    static func gatewayActionTitle(_ action: String) -> String {
        UserDefaults.standard.bool(forKey: "gatewayAdministratorMode")
            ? "\(action) Gateway as Administrator" : "\(action) Gateway"
    }

    var overviewNotices: [OverviewNotice] {
        var notices: [OverviewNotice] = []
        // overview_state.py::build_notices reads the sidecar's availability,
        // not the fleet uplink: a /health answer with the uplink disabled is
        // a running gateway.
        let availability = gatewayAvailability
        let gatewayBroken = ["", "unknown", "offline", "stopped", "error", "failed"].contains(availability.state)
        let gatewayStandalone = gatewayReachable
            && (health.subsystem("gateway")?.state ?? "").trimmingCharacters(in: .whitespaces).lowercased() == "disabled"
        let guardrailOff = !config.guardrailEnabled
        // 1.0.7 runs the venv copy of skill-scanner even when it is not
        // linked into PATH, so an unlinked install is not "unavailable". Until
        // the first pulse resolves the probe paths the answer is unknown, not
        // "unavailable": a venv-only install must not flash the notice at launch.
        let skillScannerAvailable = !probeResolved || ScannerProbe.available(
            "skill-scanner", cliPath: probeCLIPath, shellFound: shellResolvedScanners
        )

        if gatewayBroken && guardrailOff && !skillScannerAvailable {
            notices.append(.init(level: .info, message: "First time? Head to the Setup panel to configure DefenseClaw.", action: .openSetup))
        }
        if gatewayBroken {
            if gatewayReachable, ["error", "failed"].contains(availability.state) {
                let suffix = availability.detail.isEmpty ? "" : ": \(availability.detail)"
                notices.append(.init(level: .error, message: "Gateway health check failed\(suffix)"))
            } else if gatewayReachable, availability.state == "unknown" {
                notices.append(.init(level: .warn, message: "Gateway status is not available yet"))
            } else {
                notices.append(.init(level: .error, message: gatewayStartupError
                    ?? (gatewayStartupInProgress
                        ? "Starting the gateway automatically…"
                        : "Gateway is offline"),
                    action: gatewayStartupInProgress ? nil : .startGateway))
            }
        } else if availability.state == "starting" {
            notices.append(.init(level: .info, message: "Gateway is starting - health checks will retry automatically"))
        } else if gatewayStandalone, !fleetUplinkUnused {
            // overview_state.py::gateway_standalone_hint: the fleet hint says
            // nothing to a hook-only roster, which never uses the uplink.
            let details = health.subsystem("gateway")?.details ?? [:]
            if let hint = (details["hint"]?.nonEmpty ?? details["summary"]?.nonEmpty) {
                notices.append(.init(level: .info, message: hint))
            }
        }
        if !config.rosterError.isEmpty {
            notices.append(.init(level: .error, message: "Connector roster degraded: \(config.rosterError) - showing a reduced view; check your connector config"))
        }
        if !config.loadError.isEmpty {
            notices.append(.init(level: .error, message: config.loadError))
        }
        let unmanaged = detectedUnconfiguredConnectors
        if !unmanaged.isEmpty {
            let names = unmanaged.map { friendlyConnectorName($0.name) }.joined(separator: ", ")
            notices.append(.init(
                level: .warn,
                message: "Detected but not configured: \(names) - add from the Connectors card or Setup",
                action: .openSetup
            ))
        }
        if installDetected, guardrailOff {
            // Connectors are set up but the guardrail is off, as after
            // `defenseclaw uninstall`: say that nothing is guarded.
            let message = (config.connectors.isEmpty && config.connectorModes.isEmpty)
                ? "LLM guardrail not configured - set it up in Setup → Guardrail"
                : "Guardrail is off - no connector is guarded; set it up in Setup → Guardrail"
            notices.append(.init(level: .warn, message: message, action: .openSetup))
        }
        if !skillScannerAvailable {
            notices.append(.init(level: .warn, message: "skill-scanner unavailable - repair the DefenseClaw installation"))
        }
        if silentBypassCount > 0 {
            notices.append(.init(level: .warn, message: "\(silentBypassCount) silent LLM bypass event(s) in the last 5m - see Alerts -> egress", action: .openAlerts))
        }
        // A stopped gateway leaves its last /health payload behind; a notice
        // read from it would be stale.
        let failingExports = gatewayReachable ? health.failingExportDestinations : []
        if let first = failingExports.first {
            let names = failingExports.prefix(2).joined(separator: ", ")
                + (failingExports.count > 2 ? " (+\(failingExports.count - 2) more)" : "")
            notices.append(.init(
                level: .warn,
                message: "Telemetry export failing: \(names) - check it with: defenseclaw setup observability test \(first)"
            ))
        }
        if let doctor = doctorCache, !doctor.isEmpty {
            let contradicted = doctor.checks.filter { !doctorCheckStaleReason($0).isEmpty }
            let removed = contradicted.filter { doctorDestinationRemoved($0) }
            let staleFailures = contradicted.filter { $0.status == "fail" }.count
            let effectiveFailed = max(doctor.failed - staleFailures, 0)
            if effectiveFailed > 0 {
                notices.append(.init(level: .error, message: "Doctor found \(effectiveFailed) failure(s) - see the Doctor card or run: defenseclaw doctor", action: .runHealthCheck))
            } else if !contradicted.isEmpty, removed.count == contradicted.count {
                // A failing check for a destination that was removed since
                // the run is not a current failure.
                notices.append(.init(level: .info, message: "Doctor checked \(removed.count) removed destination(s) - run Health Check to refresh", action: .runHealthCheck))
            } else if !contradicted.isEmpty {
                notices.append(.init(level: .info, message: "Doctor cache shows \(contradicted.count) stale failure(s) that /health disagrees with - run Health Check to refresh", action: .runHealthCheck))
            } else if doctor.isStale() {
                notices.append(.init(level: .info, message: "Doctor cache is stale - run Health Check to re-probe", action: .runHealthCheck))
            }

            let repairFailed = doctor.repairCount("failed")
            let repairBlocked = doctor.repairCount("blocked")
            let outcome = doctor.outcomeState()
            if repairFailed > 0 || repairBlocked > 0 {
                var parts: [String] = []
                if repairFailed > 0 { parts.append("\(repairFailed) failed") }
                if repairBlocked > 0 { parts.append("\(repairBlocked) blocked") }
                notices.append(.init(level: .error, message: "Doctor repairs: \(parts.joined(separator: ", ")) - see the Doctor card"))
            } else if outcome == "failed", effectiveFailed == 0, removed.isEmpty,
                      !doctorFailedOnlyStale(staleFailures: staleFailures, effectiveFailed: effectiveFailed) {
                // Not for a run whose only failures are stale: that would be
                // a red banner beside "1 stale failure(s)".
                notices.append(.init(level: .error, message: "The last Doctor run ended with a failed outcome - see the Doctor card", action: .runHealthCheck))
            } else if outcome == "warning", doctor.warned == 0 {
                notices.append(.init(level: .warn, message: "The last Doctor run needs operator attention - see the Doctor card"))
            }

            let missing = doctor.missingRequiredCredentials
            if !missing.isEmpty {
                let preview = missing.prefix(2).joined(separator: ", ")
                let overflow = missing.count > 2 ? " (+\(missing.count - 2) more)" : ""
                notices.append(.init(level: .error, message: "Missing required API key(s): \(preview)\(overflow) - run: defenseclaw keys fill-missing", action: .openSetup))
            }
        }
        // TUI parity: health=None (gateway unreachable) skips this block —
        // otherwise stale drift/zero-requests notices freeze alongside the
        // "Gateway is offline" error.
        var idleNotice: OverviewNotice?
        if gatewayReachable, let primary = health.primaryConnector, installDetected {
            let live = primary.name.trimmingCharacters(in: .whitespaces)
            // The drift check compares against the TUI's claw_mode: claw.mode
            // with the loader's "openclaw" default, blank when the config names
            // no connector (NOT connectorMode's fallback chain).
            let configured = config.displayClawMode.trimmingCharacters(in: .whitespaces)
            if ConnectorOnboarding.hasConnectorDrift(configured: configured, live: live,
                                                       registered: Array(config.connectorModes.keys)) {
                notices.append(.init(level: .warn, message: "Connector drift: configured \(friendlyConnectorName(configured)) but gateway is routing for \(friendlyConnectorName(live)) - restart the sidecar after editing claw.mode"))
            }
            // The idle notice is informational and only true until the first
            // hook event, so it goes last. Any guarded traffic counts
            // (overview_state.py::_connector_saw_traffic): OpenClaw's exec
            // checks are tool inspections, not requests.
            if health.uptimeMs > 60_000 {
                let rosterCount = max(config.connectorModes.count, config.connectors.count)
                if rosterCount > 1, !health.connectors.isEmpty {
                    // One idle connector out of several is normal; only say
                    // something when none of them has seen a hook event.
                    if !health.connectors.contains(where: \.sawTraffic) {
                        idleNotice = .init(
                            level: .info,
                            message: "No hook events in \(Self.durationLabel(uptimeMs: health.uptimeMs)) - normal until an agent runs; run Health Check if this persists",
                            action: .runHealthCheck
                        )
                    }
                } else if !primary.sawTraffic {
                    idleNotice = .init(level: .info, message: Self.zeroRequestsNotice(live: live, uptimeMs: health.uptimeMs))
                }
            }
        }
        if let idleNotice { notices.append(idleNotice) }
        return notices
    }

    /// tui/app.py::_overview_alert_review_notice — what stands in for
    /// "Runtime signals are quiet" while critical or high alerts wait.
    var overviewAlertReviewNotice: OverviewNotice? {
        let count = unackedAlerts.filter { $0.severity >= .high }.count
        guard count > 0 else { return nil }
        let noun = count == 1 ? "alert needs" : "alerts need"
        return .init(level: .warn, message: "\(count) critical/high \(noun) review", action: .openAlerts)
    }

    private static func durationLabel(uptimeMs: Int) -> String {
        let secs = uptimeMs / 1000
        let h = secs / 3600, m = (secs % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : (m > 0 ? "\(m)m" : "\(secs)s")
    }

    /// TUI zero_connector_requests_notice.
    private static func zeroRequestsNotice(live: String, uptimeMs: Int) -> String {
        let name = friendlyConnectorName(live)
        let formatted = durationLabel(uptimeMs: uptimeMs)
        let lead = "\(name) connector has seen 0 hook events since the gateway started \(formatted) ago"
        switch live.trimmingCharacters(in: .whitespaces).lowercased() {
        case "codex":
            return "\(lead) - normal until Codex emits a hook/notify event; verify ~/.codex hooks if this persists"
        case "claudecode":
            return "\(lead) - normal until Claude Code or Claude Cowork emits a hook event; verify Claude Code hooks if this persists"
        case "omnigent":
            return "\(name) connector has seen 0 policy events since the gateway started \(formatted) ago - normal until OmniGent emits a supported policy callback; verify OmniGent policy setup if this persists"
        case "hermes", "cursor", "devin", "geminicli", "copilot", "openhands", "antigravity", "opencode", "amp":
            return "\(lead) - normal until the agent emits a supported hook; verify connector hook setup if this persists"
        default:
            return "\(name) connector has seen 0 requests since the gateway started \(formatted) ago - verify your agent is dialing the gateway port (gateway.port)"
        }
    }

    /// TUI live_health_contradicts: a cached fail/warn check is STALE when
    /// /health says the subsystem is actually running.
    func liveHealthContradicts(_ check: DoctorCache.Check) -> Bool {
        guard gatewayReachable, ["fail", "warn"].contains(check.status) else { return false }
        func running(_ key: String) -> Bool {
            (health.subsystem(key)?.state ?? "").lowercased() == "running"
        }
        switch check.label.trimmingCharacters(in: .whitespaces).lowercased() {
        case "sidecar api": return running("api")
        case "guardrail proxy": return running("guardrail")
        // The sidecar's availability, not the fleet uplink's state.
        case "openclaw gateway", "gateway": return gatewayAvailability.state == "running"
        case let label where label.hasPrefix("otel"): return running("telemetry")
        default: return false
        }
    }

    /// overview_state.py::_doctor_destination_removed — a failing
    /// "Destination: <name>" check for a destination that was removed since
    /// the run. Known only while the gateway reports its loaded destinations.
    func doctorDestinationRemoved(_ check: DoctorCache.Check) -> Bool {
        let label = check.label.trimmingCharacters(in: .whitespaces)
        guard gatewayReachable, ["fail", "warn"].contains(check.status),
              label.lowercased().hasPrefix("destination:"), !health.observabilityRows.isEmpty else { return false }
        let name = label.dropFirst("destination:".count).trimmingCharacters(in: .whitespaces).lowercased()
        guard !name.isEmpty else { return false }
        return !health.observabilityRows.contains { $0.target != "audit_sinks" && $0.name.lowercased() == name }
    }

    /// overview_state.py::doctor_check_stale_reason — why a cached check no
    /// longer describes the live state, or "".
    func doctorCheckStaleReason(_ check: DoctorCache.Check) -> String {
        if liveHealthContradicts(check) { return "live state OK" }
        if doctorDestinationRemoved(check) { return "destination removed" }
        return ""
    }

    /// overview_state.py::_doctor_failed_only_stale — the run failed only on
    /// checks the live state now contradicts.
    private func doctorFailedOnlyStale(staleFailures: Int, effectiveFailed: Int) -> Bool {
        guard let doctor = doctorCache else { return false }
        return staleFailures > 0 && effectiveFailed == 0
            && doctor.repairCount("failed") == 0 && doctor.repairCount("blocked") == 0
            && doctor.outcomeState() == "failed"
    }

    // MARK: - Doctor box (TUI doctor_box)

    struct DoctorBoxState {
        struct CheckRow: Identifiable {
            var badge: String   // FAIL | WARN | STALE
            var label: String
            var detail: String
            var stale: Bool
            var id: String { "\(badge)-\(label)" }
        }
        var empty = true
        var summaryParts: [String] = []
        var ageLabel = ""
        var stale = false
        var checks: [CheckRow] = []
        var allGreen = false
        /// "healthy" | "warning" | "failed" | "stale" | "" — the run's
        /// fail-closed outcome (schema-2 caches state it; a failed or
        /// blocked repair fails a run whose health checks all passed).
        var runOutcome = ""
        /// "2 applied", "1 failed", … when the run made or planned repairs.
        var repairSummaryParts: [String] = []
        var note = ""
    }

    var doctorBox: DoctorBoxState {
        let unmanaged = detectedUnconfiguredConnectors
        let registrationCheck: DoctorBoxState.CheckRow? = unmanaged.isEmpty ? nil : .init(
            badge: "WARN",
            label: "Connector registration",
            detail: "Detected but not configured: \(unmanaged.map { friendlyConnectorName($0.name) }.joined(separator: ", ")). Add from the Connectors card.",
            stale: false
        )
        guard let doctor = doctorCache, !doctor.isEmpty else {
            guard let registrationCheck else { return DoctorBoxState() }
            return DoctorBoxState(
                empty: false,
                summaryParts: ["1 warn"],
                checks: [registrationCheck],
                allGreen: false
            )
        }
        let top = doctor.topFailures(3)
        let staleFailures = doctor.checks.filter { $0.status == "fail" && !doctorCheckStaleReason($0).isEmpty }.count
        let staleWarnings = doctor.checks.filter { $0.status == "warn" && !doctorCheckStaleReason($0).isEmpty }.count
        let effectiveFailed = max(doctor.failed - staleFailures, 0)
        let effectiveWarned = max(doctor.warned - staleWarnings, 0) + (registrationCheck == nil ? 0 : 1)
        let staleCount = staleFailures + staleWarnings

        var parts: [String] = []
        if doctor.passed > 0 { parts.append("\(doctor.passed) pass") }
        if effectiveFailed > 0 { parts.append("\(effectiveFailed) fail") }
        if effectiveWarned > 0 { parts.append("\(effectiveWarned) warn") }
        if staleCount > 0 { parts.append("\(staleCount) stale") }
        if doctor.skipped > 0 { parts.append("\(doctor.skipped) skip") }

        var rows = top.map { check in
            let reason = doctorCheckStaleReason(check)
            let detail: String
            if reason == "destination removed" {
                detail = check.detail.isEmpty ? "(\(reason))" : "\(check.detail) (\(reason))"
            } else if !reason.isEmpty, !check.detail.isEmpty {
                detail = "\(check.detail) (live state OK)"
            } else {
                detail = check.detail
            }
            return DoctorBoxState.CheckRow(
                badge: reason.isEmpty ? check.status.uppercased() : "STALE",
                label: check.label,
                detail: detail,
                stale: !reason.isEmpty
            )
        }
        if let registrationCheck { rows.append(registrationCheck) }

        var outcome = doctor.outcomeState()
        var stale = doctor.isStale()
        var note = ""
        if doctorFailedOnlyStale(staleFailures: staleFailures, effectiveFailed: effectiveFailed) {
            // The only failures are ones /health now contradicts, so the run
            // is out of date, not failed.
            outcome = "stale"
        }
        var allGreen = rows.isEmpty && ["", "healthy"].contains(outcome)
        if allGreen, !gatewayReachable {
            // A passing run from before the gateway stopped must not read
            // "All checks passing" beside an offline gateway.
            outcome = "stale"
            stale = true
            allGreen = false
            note = "The gateway stopped after this run."
        }
        return DoctorBoxState(
            empty: false,
            summaryParts: parts,
            ageLabel: doctor.ageLabel(),
            stale: stale,
            checks: rows,
            allGreen: allGreen,
            runOutcome: outcome,
            repairSummaryParts: doctor.repairSummaryParts,
            note: note
        )
    }

    // MARK: - Connectors table rows (TUI _overview_connector_rows)

    /// The dashboard's agent table: configured connectors, active /health
    /// rows, and high-confidence discovered-but-unconfigured candidates.
    /// Discovery never activates a connector; candidates render with an
    /// explicit repair action in Overview.
    var connectorTableRows: [ConnectorHealth] {
        // Configured = the guardrail.connectors roster; the legacy singular
        // connector.name/guardrail.connector shape counts only when the
        // roster is empty — the runtime's active_connectors() treats a
        // populated roster as exclusive, so a stale singular key on a
        // migrated config must not render a ghost row.
        var configured = config.connectors
        if configured.isEmpty, let legacy = config.connectorName?.nonEmpty {
            configured.append(legacy)
        }
        var seen = Set(configured.map { $0.lowercased() })
        var extras: [String] = []
        var liveNames = health.connectors.map(\.name)
        if let primary = health.primaryConnector?.name { liveNames.append(primary) }
        for name in liveNames {
            let lower = name.lowercased()
            guard !lower.isEmpty, seen.insert(lower).inserted else { continue }
            extras.append(name)
        }
        let candidates = detectedUnconfiguredConnectors
        let candidatesByName = Dictionary(uniqueKeysWithValues: candidates.map { ($0.name, $0) })
        var unmanaged: [String] = []
        for candidate in candidates where seen.insert(candidate.name).inserted {
            unmanaged.append(candidate.name)
        }
        let roster = configured
            + extras.sorted { $0.lowercased() < $1.lowercased() }
            + unmanaged.sorted()

        // The gateway runs every connector in one process, so its own
        // availability stands in for a connector it publishes no row for;
        // with the gateway stopped the row says so instead of "unknown"
        // (tui/app.py::_overview_connector_rows, GAP-2586).
        let availability = gatewayAvailability.state
        let fallbackStatus = !gatewayReachable
            ? "offline"
            : (availability == "running" ? "active" : availability)
        // tui/app.py::_connector_alert_count: with the runtime's canonical
        // alert list loaded, ALERTS is what that connector's Alerts scope
        // lists, not the count of warned hook calls.
        let canonicalAlerts = installedRuntimeVersion?.hasPrefix("1.") == true
        func alertCount(_ name: String, fallback: Int) -> Int {
            guard canonicalAlerts else { return fallback }
            let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
            return unackedAlerts.filter { $0.connectorName.trimmingCharacters(in: .whitespaces).lowercased() == wanted }.count
        }
        return roster.map { name in
            let lower = name.lowercased()
            if let candidate = candidatesByName[ConnectorOnboarding.normalizedConnector(name)] {
                return ConnectorHealth(
                    name: candidate.name,
                    mode: "—",
                    rulePack: "—",
                    lastActivity: candidate.lastSeen,
                    calls: 0,
                    blocks: 0,
                    alerts: 0,
                    state: "not configured",
                    since: nil
                )
            }
            // connectorDisabled stores the raw roster key — match it
            // case-insensitively like every other name comparison here.
            let disabled = connectorIsDisabled(name)
            // Live rows only while the gateway answers — pulse() keeps the
            // last /health snapshot on error, and a frozen "running" row on
            // a dead gateway lies. Offline falls through to the audit-stats
            // fallback whose status is "unknown" (TUI health=None semantics).
            if gatewayReachable, var row = health.connectors.first(where: { $0.name.lowercased() == lower }) {
                if disabled { row.state = "disabled" }
                row.alerts = alertCount(name, fallback: row.alerts)
                return row
            }
            // TUI Tier 2: all-time totals; windowed cache only as a last
            // resort on pre-v7 schemas without the connector column.
            let stats = connectorStatsAllTimeCache.first { $0.key.lowercased() == lower }?.value
                ?? connectorStatsCache.first { $0.key.lowercased() == lower }?.value
            // Legacy gateways report the hooked agent only via the singular
            // /health connector object — overlay its live state/counters
            // (only while the gateway answers; see above).
            if gatewayReachable, let primary = health.primaryConnector, primary.name.lowercased() == lower {
                // Persisted totals first; the live counters only when the
                // audit store cannot give them (an older schema).
                var calls = stats?.hookCalls ?? 0
                var blocks = stats?.blocks ?? 0
                if !hookCallStats.available {
                    if primary.requests > 0 { calls = primary.requests }
                    if primary.toolBlocks + primary.subprocessBlocks > 0 { blocks = primary.toolBlocks + primary.subprocessBlocks }
                }
                return ConnectorHealth(
                    name: name,
                    mode: connectorValue(config.connectorModes, for: name)?.nonEmpty ?? config.guardrailMode ?? "observe",
                    rulePack: connectorValue(config.connectorRulePacks, for: name)?.nonEmpty ?? "default",
                    lastActivity: [stats?.lastActivity, primary.lastActivityAt].compactMap { $0 }.max(),
                    calls: calls,
                    blocks: blocks,
                    alerts: alertCount(name, fallback: stats?.alerts ?? 0),
                    state: disabled ? "disabled" : primary.state,
                    since: primary.since,
                    requests: primary.requests,
                    toolBlocks: primary.toolBlocks,
                    subprocessBlocks: primary.subprocessBlocks,
                    liveLastActivity: primary.lastActivityAt,
                    coworkRequests: primary.coworkRequests
                )
            }
            return ConnectorHealth(
                name: name,
                mode: connectorValue(config.connectorModes, for: name)?.nonEmpty ?? config.guardrailMode ?? "observe",
                rulePack: connectorValue(config.connectorRulePacks, for: name)?.nonEmpty ?? "default",
                lastActivity: stats?.lastActivity,
                calls: stats?.hookCalls ?? 0,
                blocks: stats?.blocks ?? 0,
                alerts: alertCount(name, fallback: stats?.alerts ?? 0),
                state: disabled ? "disabled" : fallbackStatus,
                since: nil
            )
        }
    }

    // MARK: - Configuration box (Overview, parity with the TUI CONFIGURATION panel)

    /// The global CONFIGURATION rows shown above the Connectors table, mirroring
    /// the TUI's "All connectors" configuration view (Agents / Redaction /
    /// Policy posture / Enforcement / Human approval / Environment / dirs / LLM
    /// / AI Defense).
    var configurationRows: [ConfigurationRow] {
        // Connector selected via the shared filter: the box narrows to that
        // connector's rows (TUI _connector_configuration_lines), with the
        // machine-wide settings suffixed "(global)".
        if !connectorFilter.isEmpty {
            return connectorConfigurationRows(connectorFilter)
        }
        // Roster size: live connector rows first, then the config roster.
        let agentCount = health.connectors.isEmpty ? config.connectors.count : health.connectors.count
        let multiConnector = config.connectorModes.count > 1 || config.connectors.count > 1

        // First row: "Agents: N active" when multi-connector, else the single
        // connector's name (TUI's active_connector_name()).
        let agentRow: ConfigurationRow = {
            if multiConnector || agentCount > 1 {
                return .init(label: "Agents", value: "\(agentCount) active")
            }
            let name = (config.connectorName ?? config.connectorMode ?? "").lowercased()
            return .init(label: "Agent", value: name)
        }()

        let redactionProfile = config.redactionDefaultProfile.isEmpty ? "unset" : config.redactionDefaultProfile
        let redaction = "default \(redactionProfile)"
        let approval = config.hiltEnabled ? "ON (min \(config.hiltMinSeverity))" : "OFF"

        var rows: [ConfigurationRow] = [
            agentRow,
            .init(label: "Redaction", value: redaction),
            .init(label: "Policy posture", value: policyPosture),
            .init(label: "Enforcement", value: enforcementLabel),
            .init(label: "Human approval", value: approval),
            .init(label: "Environment", value: (config.environment?.isEmpty == false ? config.environment! : "unknown")),
            .init(label: "Policy dir", value: config.policyDir?.nonEmpty ?? "—"),
            .init(label: "Data dir", value: config.dataDir?.nonEmpty ?? "—"),
        ]
        if let provider = config.llmProvider?.nonEmpty {
            rows.append(.init(label: "LLM provider", value: provider))
        }
        if let model = config.llmModel?.nonEmpty {
            rows.append(.init(label: "LLM model", value: model))
        }
        if let endpoint = config.aiDefenseEndpoint?.nonEmpty {
            rows.append(.init(label: "AI Defense origin", value: GatewayClient.redactEndpoint(endpoint, hidePath: true)))
        }
        return rows
    }

    /// Connector-scoped CONFIGURATION rows (TUI _connector_configuration_lines):
    /// Connector/Mode/Rule pack/Guardrail/Status/Last activity from the live
    /// roster row, then the global posture rows tagged "(global)".
    private func connectorConfigurationRows(_ name: String) -> [ConfigurationRow] {
        let row = health.connectors.first { $0.name.lowercased() == name.lowercased() }
        let mode = row?.mode.nonEmpty ?? connectorValue(config.connectorModes, for: name)?.nonEmpty ?? "?"
        let rulePack = row?.rulePack.nonEmpty ?? connectorValue(config.connectorRulePacks, for: name)?.nonEmpty ?? "default"
        let status = row?.state.nonEmpty ?? "unknown"
        let lastActivity = row?.lastActivity.map { DCDates.relative($0) } ?? "none"
        // Per-connector kill switch (guardrail.connectors.<name>.enabled:
        // false) outranks the global flag, exactly like connector_is_disabled.
        let guardrail = (connectorIsDisabled(name) || !config.guardrailEnabled)
            ? "disabled" : "enabled"
        let redactionProfile = config.redactionDefaultProfile.isEmpty ? "unset" : config.redactionDefaultProfile
        let redaction = "default \(redactionProfile) (global)"
        let approval = config.hiltEnabled ? "ON (global min \(config.hiltMinSeverity))" : "OFF (global)"

        // Exactly the TUI's rows: 8 fixed + optional Environment. LLM/AI
        // Defense rows stay global-view-only.
        var rows: [ConfigurationRow] = [
            .init(label: "Connector", value: "\(friendlyConnectorName(name)) (\(name.lowercased()))"),
            .init(label: "Mode", value: mode),
            .init(label: "Rule pack", value: rulePack),
            .init(label: "Guardrail", value: guardrail),
            .init(label: "Status", value: status),
            .init(label: "Last activity", value: lastActivity),
            .init(label: "Redaction", value: redaction),
            .init(label: "Human approval", value: approval),
        ]
        if let cowork = coworkLine(for: name) {
            rows.append(.init(label: "Cowork", value: cowork))
        }
        if let env = config.environment?.nonEmpty {
            rows.append(.init(label: "Environment", value: "\(env) (global)"))
        }
        return rows
    }

    /// overview_state.py::cowork_line — the Cowork row of the Claude Code
    /// connector, from /health. Claude Cowork runs Claude Desktop's bundled
    /// Claude Code engine, which runs the hooks DefenseClaw installed, so its
    /// events reach the claudecode connector. nil for any other connector or
    /// when the gateway reports no claudecode row.
    func coworkLine(for connector: String) -> String? {
        guard gatewayReachable, ConnectorOnboarding.normalizedConnector(connector) == "claudecode",
              let row = health.connectors.first(where: { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == "claudecode" })
        else { return nil }
        guard row.coworkRequests > 0 else { return "no Cowork event since the gateway started" }
        let last = row.coworkLastActivity.map { DCDates.relative($0) } ?? "unknown"
        return "\(row.coworkRequests) event(s) since the gateway started, last \(last)"
    }

    /// Mirrors the TUI's `_policy_posture`.
    private var policyPosture: String {
        let mode = config.guardrailMode?.nonEmpty ?? "observe"
        let scanner = config.guardrailRulePack.nonEmpty ?? "default"
        let packs = Set(config.connectorRulePacks.values.filter { !$0.isEmpty })
        if config.connectorModes.count > 1 {
            let modes = Set(config.connectorModes.values.filter { !$0.isEmpty })
            if packs.count > 1 || modes.count > 1 { return "per-connector (see roster)" }
            let onlyPack = packs.first ?? scanner
            let onlyMode = modes.first ?? mode
            return "all connectors: \(onlyMode) (\(onlyPack))"
        }
        if mode == "action" { return "action: block CRIT, alert MED+ (\(scanner))" }
        return "balanced: block CRIT, alert MED+ (\(scanner))"
    }

    /// Mirrors the TUI's `_enforcement_label`.
    private var enforcementLabel: String {
        if config.connectorModes.count > 1 {
            return "\(config.connectorModes.count) connectors (hook observability)"
        }
        let connector = (config.connectorName ?? config.connectorMode ?? "").lowercased()
        let mode = config.guardrailMode?.nonEmpty ?? "observe"
        if connector.isEmpty { return "not configured (\(mode))" }
        if connector == "openclaw" || connector == "zeptoclaw" {
            return "\(connector) proxy guardrail (\(mode))"
        }
        return "\(connector) hook observability (\(mode))"
    }

    // MARK: - Connector filter (multi-connector parity, connector_filter.py)

    /// Active connector names in roster order — config first, then live health.
    /// ≤1 means single-connector: no filter chrome (the TUI hides the chip).
    /// TUI parity (connector_filter.active_connector_names is config-driven):
    /// the configured roster leads — disabled connectors stay filterable so
    /// their history can be scoped — and live-only names follow.
    var activeConnectorNames: [String] {
        ActiveConnectorRoster.names(
            configured: config.connectors,
            legacy: config.connectorName,
            live: health.connectors.map(\.name),
            primary: health.primaryConnector?.name
        )
    }

    /// Step the filter All → conn0 → conn1 → … → All (collapses to All when ≤1).
    func cycleConnectorFilter() {
        let names = activeConnectorNames
        guard names.count > 1 else { connectorFilter = ""; return }
        let order = [""] + names
        let idx = order.firstIndex(of: connectorFilter) ?? 0
        connectorFilter = order[(idx + 1) % order.count]
    }

    /// True when a row attributed to `connector` is visible under the filter.
    /// All shows everything; an explicit filter requires an exact match and
    /// hides unattributed rows (connector_filter.filter_allows).
    func connectorFilterAllows(_ connector: String) -> Bool {
        let current = connectorFilter.trimmingCharacters(in: .whitespaces).lowercased()
        if current.isEmpty { return true }
        return current == connector.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Enforcement metrics scoped to the active connector filter. All → the
    /// shared global snapshot; a selected connector reads its enriched
    /// ConnectorHealth row (live gateway counters with the audit fallback
    /// already applied in pulse(), same as the TUI's CONNECTORS table source)
    /// and Findings narrow to alert rows attributed to that connector.
    var scopedEnforcementMetrics: OverviewEnforcementMetrics {
        guard !connectorFilter.isEmpty else { return overviewEnforcementMetrics }
        var metrics = OverviewEnforcementMetrics(
            findings: unackedAlerts.filter {
                $0.severity > .info && connectorFilterAllows($0.connectorName)
            }.count,
            updatedAt: overviewEnforcementMetrics.updatedAt
        )
        if hookCallStats.available {
            // The selected connector's persisted totals, as the unfiltered
            // tile shows the roster's (tui/app.py::_overview_metric_data).
            let totals = hookCallStats.totals(scope: [connectorFilter])
            metrics.hookCalls = totals.calls
            metrics.blocks = totals.blocked
            metrics.allowed = totals.allowed
            metrics.warned = totals.warned
            metrics.allTime = true
            return metrics
        }
        let row = health.connectors.first { $0.name.lowercased() == connectorFilter.lowercased() }
        // No live health row (gateway offline / older gateway): fall back to
        // the pulse-cached audit stats, like the TUI's audit-derived scope
        // breakdown.
        let fallback = connectorStatsCache.first { $0.key.lowercased() == connectorFilter.lowercased() }?.value
        metrics.hookCalls = row?.calls ?? fallback?.hookCalls ?? 0
        metrics.blocks = row?.blocks ?? fallback?.blocks ?? 0
        return metrics
    }

    /// Hook calls counted outside the Overview's connector scope ("outside
    /// roster N" on the unfiltered multi-connector tile): rows of connectors
    /// no longer rostered, or rows no connector could be attributed to.
    var hookCallsOutsideRoster: Int {
        guard hookCallStats.available, connectorFilter.isEmpty else { return 0 }
        let roster = activeConnectorNames
        guard roster.count > 1 else { return 0 }
        return max(hookCallStats.totals().calls - hookCallStats.totals(scope: roster).calls, 0)
    }

    /// The filtered SCANNERS box's "policy" context row: "{mode} · {rule pack}"
    /// from config only (TUI _connector_policy_label — live-row fallbacks
    /// would fabricate "observe · default" where the TUI hides the row).
    var connectorPolicyLabel: String {
        guard !connectorFilter.isEmpty else { return "" }
        let mode = connectorValue(config.connectorModes, for: connectorFilter)?.nonEmpty ?? ""
        let pack = connectorValue(config.connectorRulePacks, for: connectorFilter)?.nonEmpty ?? ""
        return [mode, pack].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Per-connector aibom coverage (TUI _request_enforcement_inventory)

    /// One snapshot per connector from `aibom scan --json --connector <name>`,
    /// shared by the filtered Overview boxes. nil entry = not yet loaded
    /// ("scan pending" in the UI).
    var enforcementInventory: [String: ConnectorScanMetrics] = [:]
    @ObservationIgnored private var enforcementInventoryRequested = false
    private var enforcementInventoryInProgress = false

    /// One-shot per app session, multi-connector only — dispatches the same
    /// per-connector aibom scans the Inventory panel runs and caches the
    /// coverage counts. Renders keep calling this idempotently.
    func requestEnforcementInventory() {
        guard installationMutationsAllowed,
              !installationBindInProgress,
              !enforcementInventoryRequested,
              activeConnectorNames.count > 1
        else { return }
        let generation = installationGeneration
        let connectorNames = activeConnectorNames
        enforcementInventoryRequested = true
        enforcementInventoryInProgress = true
        Task {
            defer { enforcementInventoryInProgress = false }
            for name in connectorNames {
                guard installationSnapshotIsCurrent(generation) else { return }
                let result = await cli.run(
                    arguments: ["aibom", "scan", "--json", "--connector", name],
                    mutation: true
                )
                guard installationSnapshotIsCurrent(generation) else { return }
                guard result.succeeded,
                      let parsed = InventoryOutputParser.parse(result.output),
                      let document = parsed.documents.first
                else { continue }
                enforcementInventory[name] = Self.scanMetrics(from: document)
            }
        }
    }

    /// TUI _connector_scan_metrics: verdict sets BLOCK/ALLOW over skills;
    /// scanned = skills+plugins carrying any scan_* evidence; scannable =
    /// |skills| + |plugins|; MCPs have no verdicts (count only).
    private static func scanMetrics(from document: [String: Any]) -> ConnectorScanMetrics {
        let blockSet: Set<String> = ["block", "blocked", "deny", "denied", "quarantine", "quarantined"]
        let allowSet: Set<String> = ["allow", "allowed", "clean", "ok", "pass"]
        let skills = (document["skills"] as? [[String: Any]]) ?? []
        let plugins = (document["plugins"] as? [[String: Any]]) ?? []
        let mcps = (document["mcp"] as? [[String: Any]]) ?? []

        func verdict(_ item: [String: Any]) -> String {
            ((item["policy_verdict"] as? String)?.nonEmpty
                ?? (item["verdict"] as? String) ?? "").lowercased()
        }
        func hasScanEvidence(_ item: [String: Any]) -> Bool {
            if let target = item["scan_target"] as? String, !target.isEmpty { return true }
            if let findings = item["scan_findings"] as? Int, findings > 0 { return true }
            if let severity = item["scan_severity"] as? String, !severity.isEmpty { return true }
            return false
        }

        return ConnectorScanMetrics(
            skills: skills.count,
            skillsBlocked: skills.filter { blockSet.contains(verdict($0)) }.count,
            skillsAllowed: skills.filter { allowSet.contains(verdict($0)) }.count,
            mcps: mcps.count,
            scanned: (skills + plugins).filter(hasScanEvidence).count,
            scannable: skills.count + plugins.count
        )
    }

    /// Connector roster for filesystem catalog scans: live health first,
    /// then config's guardrail.connectors, then every known connector so
    /// the panels work regardless of agent type.
    /// Every agent DefenseClaw knows how to hook — the catalog-scan and
    /// Connectors-table fallback roster.
    static let knownConnectors = ["openclaw", "zeptoclaw", "codex", "claudecode", "hermes",
                                  "cursor", "devin", "copilot",
                                  "antigravity", "opencode", "amp", "kiro"]

    func configuredConnectors() -> [String] {
        let fromHealth = health.connectors.map(\.name)
        if !fromHealth.isEmpty { return fromHealth }
        if !config.connectors.isEmpty { return config.connectors }
        return Self.knownConnectors
    }

    /// The launch-time counterpart of the blocking check in pulse(): run
    /// `config validate` off the pulse path and raise the banner if the file
    /// does not load. Only this signature's verdict is applied.
    private func validateConfigInBackground(generation: Int, signature: String) {
        Task { [weak self] in
            guard let self else { return }
            let validation = await self.cli.run(arguments: ["config", "validate"], mutation: false)
            guard self.installationSnapshotIsCurrent(generation), self.lastConfigSignature == signature else { return }
            guard let problem = ConfigValidation.invalidConfigSummary(
                fileName: self.installationContext.configURL.lastPathComponent,
                exitCode: validation.exitCode, output: validation.output, cancelled: validation.cancelled
            ) else { return }
            if self.config.loadError.isEmpty { self.config.loadError = problem }
        }
    }

    func reloadConfig() {
        Task {
            let selected = selectedInstallationContext()
            if selected != installationContext,
               !selected.hasSamePaths(as: installationContext),
               !installationContextSwitchAllowed {
                return
            }
            await bindSelectedInstallation(resolved: selected)
            await resolveProbePaths(force: true) // path override may have changed
            await pulse()
        }
    }

    /// One-click repair for a scanner that exists in the DefenseClaw install
    /// but isn't linked into a PATH dir: recreate the installer's
    /// ~/.local/bin symlinks (binary + its -api/-pre-commit siblings), then
    /// re-probe so the row flips to "installed" immediately. The plan is
    /// decided in Swift (never clobbers a working link or a real file) but
    /// each mutation runs as a recorded /bin/ln step so the Activity pane
    /// shows exactly what changed on disk.
    func fixScanner(_ status: ScannerStatus) {
        guard installationMutationsAllowed, !installationBindInProgress else { return }
        guard let source = status.fixSource else { return }
        guard scannerFixInFlight.insert(status.name).inserted else { return }
        let generation = installationGeneration
        scannerFixError = nil
        Task {
            defer { scannerFixInFlight.remove(status.name) }
            let plan: [ScannerProbe.PlannedLink]
            do {
                plan = try ScannerProbe.linkPlan(name: status.name, source: source)
            } catch {
                scannerFixError = "\(status.name): \(error.localizedDescription)"
                return
            }
            if !plan.isEmpty {
                let binDir = FileManager.default.homeDirectoryForCurrentUser.path + "/.local/bin"
                let mkdir = await runCommand(
                    title: "Prepare ~/.local/bin",
                    binary: "/bin/mkdir",
                    arguments: ["-p", binDir],
                    category: "setup",
                    origin: "Scanners Fix"
                )
                guard installationSnapshotIsCurrent(generation) else { return }
                guard mkdir.succeeded else {
                    scannerFixError = "\(status.name): could not create ~/.local/bin (exit \(mkdir.exitCode))."
                    return
                }
                for link in plan {
                    let result = await runCommand(
                        title: "Link \(link.target) into ~/.local/bin",
                        binary: "/bin/ln",
                        arguments: ["-sfh", link.source, link.destination],
                        category: "setup",
                        origin: "Scanners Fix",
                        successEffects: ["\(link.target) linked into ~/.local/bin"]
                    )
                    guard installationSnapshotIsCurrent(generation) else { return }
                    guard result.succeeded else {
                        scannerFixError = "\(status.name): linking \(link.target) failed (exit \(result.exitCode))."
                        return
                    }
                }
            }
            guard installationSnapshotIsCurrent(generation) else { return }
            let guardrailState = health.subsystems.first { $0.name == "guardrail" }?.state
            scanners = ScannerProbe.statuses(
                config: config,
                guardrailState: guardrailState,
                missingCredentials: (doctorCache?.isEmpty == false) ? doctorCache!.missingRequiredCredentials : nil,
                cliPath: probeCLIPath,
                shellFound: shellResolvedScanners
            )
        }
    }

    private func connectorValue(_ values: [String: String], for name: String) -> String? {
        values.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    private func connectorIsDisabled(_ name: String) -> Bool {
        config.connectorDisabled.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// tui/app.py notify_toast: the result of a menu action (copy, export,
    /// diagnose…), shown in the main window. macOS presents no banner for
    /// the frontmost app, so while the app is active the toast is the only
    /// visible feedback; with no window to show it in, a system
    /// notification carries the same text.
    func toast(_ level: AppToast.Level, _ message: String, title: String = "DefenseClaw") {
        let toast = AppToast(level: level, message: message)
        toasts = AppToast.stack(toasts, adding: toast)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(level.lifetime))
            self?.dismissToast(toast)
        }
        let windowVisible = NSApp.windows.contains {
            $0.isVisible && !$0.isMiniaturized && $0.identifier?.rawValue.contains("main") == true
        }
        if !NSApp.isActive || !windowVisible {
            notify(title: title, body: message, id: "toast-\(toast.id.uuidString)")
        }
    }

    func dismissToast(_ toast: AppToast) {
        toasts.removeAll { $0.id == toast.id }
    }

    private func notify(title: String, body: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
