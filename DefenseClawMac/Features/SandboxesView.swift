// Copyright 2026 Cisco Systems, Inc. and its affiliates
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// SPDX-License-Identifier: Apache-2.0

// OpenShell sandboxes: the Sandboxes panel, the menu-bar section and the
// Overview card. All three render AppState.sandbox (pulse-refreshed from the
// daemon's /api/v1/sandbox API). Unblock and ask decisions go to the daemon;
// stop, review, undo and a pull to a branch run the CLI so their output lands
// in Activity (the CLI says when a stop ends a detached run, and remembers
// what a copy held as it stopped; the daemon's stop keeps the run's log for
// `sandbox logs`). Harness sessions (run, connect) need a terminal, and so
// does a pull that applies to the working tree after showing the changes,
// so the app offers the command to copy rather than a window pretending to
// be one: "New Run…" composes the `sandbox run` command line the TUI's
// launch dialog builds. On a managed computer the panel shows the caller's
// own policy as the daemon gives it, never config.yaml.

import AppKit
import SwiftUI

struct SandboxesView: View {
    @Environment(AppState.self) private var appState
    @State private var selection: SandboxRow.ID?
    @State private var confirmStop: SandboxRow?
    /// The sandbox whose undo preview is open (the TUI's U): the sheet reads
    /// `sandbox undo NAME --preview` first, then asks.
    @State private var undoRequest: SandboxUndoRequest?
    /// The TUI's n (the launch dialog) and e (the caller's own policy).
    @State private var showLaunch = false
    @State private var launchRemoval: (row: SandboxRow, generation: Int)?
    @State private var showPolicy = false
    /// The feed event whose detail rows are open, and whether the whole
    /// feed is listed rather than its newest rows.
    @State private var expandedEvent: SandboxActivity.ID?
    @State private var showAllActivity = false
    /// A stop the CLI refused (exit 5) because the MicroVM disk could not be
    /// synced: the refusal names `sandbox stop NAME --discard-unsynced`, so
    /// the row offers it, after a confirmation, until a stop or delete lands.
    @State private var confirmDiscardStop: SandboxRow?
    @State private var unsyncedStops: Set<String> = []
    /// The TUI's d key (`sandbox delete NAME`, which asks on a terminal).
    @State private var confirmDelete: SandboxRow?
    @State private var confirmAlways: SandboxAsk?
    @State private var confirmAlwaysUnblock: SandboxActivity?
    /// Pull to a branch the user names (the TUI's "Put it on a branch you
    /// name" pull action): the row asked for, and the name typed.
    @State private var pullToNamedBranch: SandboxRow?
    @State private var branchName = ""
    /// The selected sandbox's process tree (GET …/processes, re-read every
    /// poll while it runs) and the detached run its stop kept (GET …/logs,
    /// read once per selection of a stopped sandbox); keyed by name so a
    /// stale read never shows under another row.
    @State private var processTrees: [String: Any] = [:]
    @State private var detachedRuns: [String: String] = [:]

    private var snapshot: SandboxSnapshot { appState.sandbox }
    /// What the organization lets the user unblock and run: the daemon's
    /// explain on a managed computer, `sandbox.admin` in config.yaml elsewhere.
    private var admin: SandboxAdminPolicy { appState.sandboxAdminPolicy }
    /// The daemon answers with lists (sandboxes, asks, feed) whenever
    /// sandboxes are on, also while it is not connected to OpenShell or the
    /// account's profile refuses them; the TUI keeps showing them then, with
    /// the row actions gone (sandbox_panel._sync_sandbox_controls).
    private var listsShown: Bool { snapshot.status.loaded && snapshot.status.enabled }
    private var selected: SandboxRow? {
        guard let selection else { return nil }
        return snapshot.sandboxes.first { $0.id == selection }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let message = appState.sandboxActionMessage {
                Label(message, systemImage: appState.sandboxActionFailed ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(appState.sandboxActionFailed ? Cisco.orange : Cisco.green)
                    .textSelection(.enabled)
            }
            if listsShown {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if snapshot.state != "ready" { unavailableBanner }
                        sandboxTable
                        if let selected {
                            SandboxInspectorView(row: selected, overview: AnyView(detail(selected)))
                                .id("\(appState.installationGeneration)|\(selected.name)")
                        } else {
                            Text("Select a sandbox to inspect its policy, network destinations, health, and logs.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        asksCard
                        SandboxVaultCard()
                        activityCard
                    }
                }
            } else {
                notReady
                ScrollView { SandboxVaultCard() }
            }
        }
        .padding(16)
        .task { await appState.refreshSandboxes() }
        .task(id: processKey) { await loadProcesses() }
        .task(id: runLogKey) { await loadDetachedRun() }
        .onChange(of: snapshot.sandboxes) { _, rows in
            // A sandbox stopped or deleted outside the app drops its refusal.
            let live = Set(rows.filter(\.running).map(Self.unsyncedKey))
            unsyncedStops = unsyncedStops.intersection(live)
        }
        .sheet(isPresented: $showLaunch, onDismiss: {
            defer { launchRemoval = nil }
            guard let pending = launchRemoval, pending.generation == appState.installationGeneration,
                  appState.sandboxActionsAvailable, snapshot.sandboxes.contains(pending.row) else { return }
            confirmDelete = pending.row
        }) {
            SandboxLaunchSheet(
                choices: SandboxHarness.choices(configured: appState.sandboxConfiguredHarnesses, allowed: admin.allowedHarnesses),
                backends: SandboxLaunchValues.backendChoices(snapshot.status),
                defaultFolder: defaultLaunchFolder,
                copyOnlyNote: snapshot.status.copyOnlyNote,
                reviewRemoval: { launchRemoval = ($0, appState.installationGeneration) }
            )
            .environment(appState)
        }
        .sheet(isPresented: $showPolicy) {
            SandboxPolicySheet().environment(appState)
        }
        .sheet(item: $undoRequest) { request in
            let row = request.row
            SandboxUndoSheet(
                row: row,
                preview: {
                    await appState.runCommand(
                        title: "Preview undo of \(row.name)", arguments: SandboxCommands.undoPreview(row.name),
                        mutation: false, category: "info", origin: "Sandboxes"
                    )
                },
                undo: { runCLI("Undo \(row.name)", ["sandbox", "undo", row.name, "--yes"]) }
            )
        }
        .alert(
            "Pull \(pullToNamedBranch?.name ?? "") to a branch you name",
            isPresented: Binding(get: { pullToNamedBranch != nil }, set: { if !$0 { pullToNamedBranch = nil } }),
            presenting: pullToNamedBranch
        ) { row in
            TextField("Branch", text: $branchName)
            Button("Pull") { pull(row, toBranch: branchName) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            Text("Puts \(row.name)'s work on the branch (sandbox pull --branch-name); your working tree stays as it is. "
                + "A branch name has no spaces and does not start with -.")
        }
        .confirmationDialog(
            "Stop \(confirmStop?.name ?? "")?",
            isPresented: Binding(get: { confirmStop != nil }, set: { if !$0 { confirmStop = nil } }),
            presenting: confirmStop
        ) { row in
            // The CLI looks for a detached run first and says so in Activity;
            // the daemon's stop marks the run interrupted and keeps its log
            // for `sandbox logs`.
            Button("Stop", role: .destructive) { runCLI("Stop \(row.name)", ["sandbox", "stop", row.name, "--yes"]) }
        } message: { row in
            Text("Ends the harness session running in \(row.name), and a detached run (sandbox run --detach) if one "
                + "is still going; DefenseClaw keeps that run's log for: defenseclaw sandbox logs \(row.name). "
                + "The sandbox is kept: resume it with defenseclaw sandbox connect \(row.name).")
        }
        .confirmationDialog(
            "Stop \(confirmDiscardStop?.name ?? "") without syncing its disk?",
            isPresented: Binding(get: { confirmDiscardStop != nil }, set: { if !$0 { confirmDiscardStop = nil } }),
            presenting: confirmDiscardStop
        ) { row in
            Button("Stop anyway (lose unsynced work)", role: .destructive) {
                runCLI("Stop \(row.name) --discard-unsynced", SandboxCommands.stopDiscardingUnsynced(row.name))
            }
        } message: { row in
            Text(SandboxCommands.discardUnsyncedWarning(name: row.name))
        }
        .confirmationDialog(
            "Delete \(confirmDelete?.name ?? "")?",
            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
            presenting: confirmDelete
        ) { row in
            Button("Delete", role: .destructive) { runCLI("Delete \(row.name)", SandboxCommands.delete(row.name)) }
        } message: { row in
            Text(SandboxCommands.deleteWarning(name: row.name, copyMode: row.copyMode))
        }
        .confirmationDialog(
            "Always allow \(confirmAlways?.destination ?? "")?",
            isPresented: Binding(get: { confirmAlways != nil }, set: { if !$0 { confirmAlways = nil } }),
            presenting: confirmAlways
        ) { ask in
            Button("Always allow") { Task { await appState.decideSandboxAsk(ask, approve: true, always: true) } }
        } message: { _ in
            Text(SandboxUnblockText.alwaysAllow(managed: snapshot.managed, key: unblockedConfigKey))
        }
        .confirmationDialog(
            "Unblock \(confirmAlwaysUnblock?.host ?? "") everywhere?",
            isPresented: Binding(get: { confirmAlwaysUnblock != nil }, set: { if !$0 { confirmAlwaysUnblock = nil } }),
            presenting: confirmAlwaysUnblock
        ) { event in
            Button("Unblock in every sandbox") {
                Task { await appState.unblockSandboxDestination(host: event.host, sandbox: event.sandbox, always: true) }
            }
        } message: { event in
            Text(unblockEverywhereText(event))
        }
    }

    /// Why it was blocked first, so the user knows what the unblock lifts,
    /// then what "everywhere" means (sandbox_panel._sandbox_unblock).
    private func unblockEverywhereText(_ event: SandboxActivity) -> String {
        let blocked = SandboxUnblockText.blocked(why: snapshot.blockExplanation(sandbox: event.sandbox, host: event.host))
        return blocked + (blocked.hasSuffix(".") ? " " : ". ")
            + SandboxUnblockText.confirmEverywhere(managed: snapshot.managed, key: unblockedConfigKey)
    }

    /// The launch form's folder: the selected, else the newest, sandbox's
    /// project when it is still a folder (sandbox_panel._sandbox_default_folder;
    /// the app has no working folder of its own to fall back to).
    private var defaultLaunchFolder: String {
        let newest = snapshot.sandboxes.filter { !$0.project.isEmpty }
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        for row in (selected.map { [$0] } ?? []) + newest where !row.project.isEmpty {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: row.project, isDirectory: &isDirectory), isDirectory.boolValue {
                return row.project
            }
        }
        return ""
    }

    /// `sandbox.egress.unblocked` as this installation's config.yaml spells
    /// it: `openshell.egress.unblocked` in a config_version 9 file
    /// (sandbox_keys.sandbox_display_key).
    private var unblockedConfigKey: String {
        SandboxConfigKeys.displayKey(
            configVersion: SandboxConfigKeys.documentConfigVersion(appState.config.raw),
            "sandbox.egress.unblocked"
        )
    }

    /// Re-read the tree each poll while the selected sandbox runs with its
    /// process tree on; a stopped sandbox has no live processes.
    private var processKey: String {
        guard let selected, selected.processTree, selected.running else { return "" }
        return "\(appState.installationGeneration)|\(selected.name)|\(snapshot.fetchedAt?.timeIntervalSince1970 ?? 0)"
    }

    /// One read as a stopped sandbox is selected (the TUI reads it as the
    /// detail opens); a running sandbox has no kept run to show.
    private var runLogKey: String {
        guard let selected, !selected.running else { return "" }
        // While no answer is cached (a transport failure), re-read on each poll.
        let pending = detachedRuns[selected.name] == nil ? "|\(snapshot.fetchedAt?.timeIntervalSince1970 ?? 0)" : ""
        return "\(appState.installationGeneration)|\(selected.name)|\(selected.phase)\(pending)"
    }

    private func loadProcesses() async {
        guard let selected, selected.processTree, selected.running else { return }
        let name = selected.name
        guard let payload = try? await appState.gateway.sandboxProcesses(name: name) else {
            processTrees[name] = nil
            return
        }
        processTrees[name] = payload
    }

    private func loadDetachedRun() async {
        guard let selected, !selected.running else { return }
        let name = selected.name
        do {
            // nil is the daemon's 404: no log was kept (a definitive "").
            let kept = try await appState.gateway.sandboxRunLog(name: name)
            detachedRuns[name] = kept?.text(name: name) ?? ""
        } catch {
            detachedRuns[name] = nil
        }
    }

    /// The alerts the Alerts panel lists for this sandbox (raised since it
    /// was created), by severity.
    private func raisedAlerts(_ row: SandboxRow) -> [Severity: Int] {
        SandboxRaisedAlerts.counts(for: row, alerts: appState.unackedAlerts)
    }

    private func pull(_ row: SandboxRow, toBranch branch: String) {
        if let problem = SandboxRow.branchNameProblem(branch) {
            appState.sandboxActionMessage = problem
            appState.sandboxActionFailed = true
            return
        }
        let name = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        runCLI("Pull \(row.name) to branch \(name)", row.pullToBranchArguments(named: name))
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sandboxes").font(.title3.weight(.semibold))
                Text(snapshot.headline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                // The caller's own policy on a managed computer (the
                // daemon's answer), else the organization policy config.yaml
                // sets (SandboxesPanelModel.admin_line).
                let adminLine = snapshot.adminLine()
                if !adminLine.isEmpty {
                    Text(adminLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if !snapshot.staleNote.isEmpty {
                    Text(snapshot.staleNote)
                        .font(.caption2)
                        .foregroundStyle(Cisco.orange)
                }
                let wrapped = SandboxWrappers.summary(
                    harnesses: appState.sandboxConfiguredHarnesses, wrappers: appState.sandboxWrappedHarnesses
                )
                if !wrapped.isEmpty {
                    Text(wrapped).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if snapshot.managed {
                Button {
                    showPolicy = true
                } label: {
                    Label("Your Policy…", systemImage: "building.2")
                }
                .help("What your organization requires, allows and blocks for your sandboxes, as the DefenseClaw daemon explains it.")
            }
            wrappersMenu
            Button {
                showLaunch = true
            } label: {
                Label("New Run…", systemImage: "plus")
            }
            .disabled(snapshot.state != "ready")
            .help(snapshot.state == "ready"
                ? "Compose a sandboxed run. A harness session needs a terminal: the command is copied for you to paste."
                : (snapshot.state == "off" ? snapshot.offHint : snapshot.headline))
            Button {
                Task { await appState.refreshSandboxes() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(!appState.gatewayReachable)
        }
    }

    /// Sandboxes are on, but cannot run now (the daemon is not connected to
    /// OpenShell, or the account's profile refuses them): the lists stay,
    /// under the reason.
    private var unavailableBanner: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(snapshot.headline, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(Cisco.orange)
                .textSelection(.enabled)
            Spacer()
            // A managed computer's reason is the organization's: no setup
            // advice goes with it.
            if !snapshot.managed {
                Button("Run sandbox doctor") { runCLI("Sandbox doctor", ["sandbox", "doctor"], mutation: false) }
                    .controlSize(.small)
            }
            DocsLearnMoreLink(snapshot.managed ? .sandboxAccountDenied : .sandboxesUnavailable)
                .font(.caption)
        }
    }

    /// "Sandboxed by default": the shell wrapper per configured harness
    /// (the TUI's w, sandbox_panel._sandbox_wrappers_menu). Turning one on
    /// needs sandboxes that can run; turning one off never does.
    private var wrappersMenu: some View {
        let items = SandboxWrappers.items(
            harnesses: appState.sandboxConfiguredHarnesses, wrappers: appState.sandboxWrappedHarnesses
        )
        let blocked = SandboxWrappers.enableBlocked(state: snapshot.state, offHint: snapshot.offHint)
        return Menu {
            Section(SandboxWrappers.subtitle) {
                ForEach(items) { item in
                    Button(item.command.isEmpty
                        ? "\(SandboxText.safe(item.name, limit: 64)): unknown harness"
                        : "\(item.on ? "Turn off" : "Turn on") for \(item.command) (now \(item.on ? "on" : "off"))") {
                        setWrapper(item, enable: !item.on)
                    }
                    .disabled(SandboxWrappers.arguments(for: item, enable: !item.on) == nil || (!item.on && !blocked.isEmpty))
                    .help(SandboxWrappers.hint(for: item, blocked: blocked))
                }
            }
            if !blocked.isEmpty, items.contains(where: { !$0.on }) {
                Section { Text(blocked) }
            }
        } label: {
            Label("Sandboxed by Default", systemImage: "terminal")
        }
        .fixedSize()
        .disabled(!appState.installationMutationsAllowed)
        .help(appState.installationReadOnlyReason ?? SandboxWrappers.subtitle)
    }

    /// `defenseclaw sandbox enable|disable COMMAND`, recorded in Activity.
    private func setWrapper(_ item: SandboxWrappers.Item, enable: Bool) {
        guard let arguments = SandboxWrappers.arguments(for: item, enable: enable) else { return }
        if enable {
            let blocked = SandboxWrappers.enableBlocked(state: snapshot.state, offHint: snapshot.offHint)
            guard blocked.isEmpty else {
                appState.sandboxActionMessage = blocked.hasSuffix(".") ? blocked : blocked + "."
                appState.sandboxActionFailed = true
                return
            }
        }
        // A wrapper is the user's shell rc, not a sandbox: it does not need
        // the daemon's snapshot to be current, and config.yaml
        // (sandbox.wrappers) is re-read afterwards.
        runCLI("sandbox \(enable ? "enable" : "disable") \(item.command)", arguments, needsSnapshot: false, reloadsConfig: true)
    }

    @ViewBuilder
    private var notReady: some View {
        switch snapshot.state {
        // A managed computer says why in the organization's words: no setup
        // advice, and nothing about another account
        // (SandboxesPanelModel.managed_off_text).
        case "off" where snapshot.managed:
            DCEmptyState(title: "Sandboxes are off", message: snapshot.headline, systemImage: "building.2")
            DocsLearnMoreLink(.sandboxAccountDenied)
        case "off" where !snapshot.status.gatewayElsewhere.isEmpty:
            // Setup would stop at the other account's gateway (GAP-0307).
            DCEmptyState(
                title: "Sandboxes are off for this account",
                message: snapshot.headline,
                systemImage: "person.2.slash"
            )
            Button("Run sandbox doctor") { runCLI("Sandbox doctor", ["sandbox", "doctor"], mutation: false) }
        case "off":
            DCEmptyState(
                title: "Sandboxes are off",
                message: "Run coding agents in an NVIDIA OpenShell sandbox that sees only your project folder. "
                    + "Open Setup → Sandbox, or run: defenseclaw sandbox setup",
                systemImage: "cube.transparent"
            )
            Button("Open Setup") { appState.selectedPanel = .setup }
            DocsLearnMoreLink(.sandboxesOff)
        case "unavailable":
            DCEmptyState(title: "Sandboxes are unavailable", message: snapshot.headline, systemImage: "exclamationmark.triangle")
            Button("Run sandbox doctor") { runCLI("Sandbox doctor", ["sandbox", "doctor"], mutation: false) }
            DocsLearnMoreLink(snapshot.managed ? .sandboxAccountDenied : .sandboxesUnavailable)
        default:
            DCEmptyState(title: "Sandboxes", message: snapshot.headline, systemImage: "cube.transparent")
        }
    }

    private var sandboxTable: some View {
        DCCard("Sandboxes", systemImage: "cube.transparent") {
            if snapshot.sandboxes.isEmpty {
                Text("No sandboxes yet. In a project folder run: defenseclaw sandbox run claude")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                // sandbox_state.runtime_column: the backend each sandbox runs
                // on, shown once more than one backend is set up (runtime
                // 1.0.12+). Two tables, because a conditional column needs
                // macOS 14.4 and the app runs on 14.0.
                if snapshot.status.backends.count > 1 {
                    Table(snapshot.sandboxes, selection: $selection) {
                        TableColumn("Name", value: \.name)
                        // The raw name, as the TUI's Runtime cell shows
                        // it (`sandbox.backend or "openshell"`); the detail's
                        // Backend row carries the display name.
                        TableColumn("Runtime") { row in Text(row.backend.isEmpty ? SandboxBackend.defaultName : row.backend) }
                        sandboxColumns
                    }
                    .frame(minHeight: 140, idealHeight: 200)
                } else {
                    Table(snapshot.sandboxes, selection: $selection) {
                        TableColumn("Name", value: \.name)
                        sandboxColumns
                    }
                    .frame(minHeight: 140, idealHeight: 200)
                }
            }
        }
    }

    /// Every sandbox column after the name (and the optional Runtime).
    @TableColumnBuilder<SandboxRow, Never>
    private var sandboxColumns: some TableColumnContent<SandboxRow, Never> {
        TableColumn("Phase") { row in StatePill(raw: row.phase.isEmpty ? "unknown" : row.phase) }
        TableColumn("Harness", value: \.harnessLabel)
        TableColumn("Pack/Profile", value: \.policyLabel)
        TableColumn("Mode") { row in Text(row.workdirMode.isEmpty ? "—" : row.workdirMode) }
        TableColumn("Up", value: \.uptimeText)
        TableColumn("Sites") { row in
            Text("\(row.destinations) (\(row.blocked) blocked)\(row.aiSitesText)")
                .help(row.sitesText)
        }
        // The row's health alerts, then how many alerts it raised
        // (the TUI's alerts_cell).
        TableColumn("Alerts") { row in
            let raised = SandboxRaisedAlerts.cellText(raisedAlerts(row))
            if row.alerts.isEmpty, raised.isEmpty {
                Text("—").foregroundStyle(.secondary)
            } else {
                Label(
                    [row.alerts.isEmpty ? "" : "\(row.alerts.count)", raised].filter { !$0.isEmpty }.joined(separator: ", "),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(Cisco.orange)
                .help((row.alerts + [SandboxRaisedAlerts.detailText(raisedAlerts(row))]).filter { !$0.isEmpty }.joined(separator: "\n"))
            }
        }
    }

    /// The detail's label/value pairs, in the TUI's order (detail_pairs).
    private func detailPairs(_ row: SandboxRow) -> [(String, String)] {
        // detail_pairs (1.0.12+): the backend follows the harness.
        var pairs: [(String, String)] = [("Harness", row.harnessLabel), ("Backend", SandboxBackend.label(row.backend))]
        if snapshot.managed {
            pairs.append(("Your policy", snapshot.policyLine().replacingOccurrences(of: "Your policy: ", with: "")))
        }
        if row.repoPolicy { pairs.append(("Repo policy", row.repoPolicyText)) }
        pairs += [
            ("Skip-permissions", row.yolo ? "on" : "off"),
            ("Project", row.project.isEmpty ? "—" : "\(row.project) → \(row.workdir) (\(row.workdirMode))"),
            ("Sites", row.sitesText),
            ("Tool calls", "\(row.toolCalls) (\(row.toolBlocked) blocked" + (row.toolAsked > 0 ? ", \(row.toolAsked) asked)" : ")")),
        ]
        if !row.running, let run = detachedRuns[row.name], !run.isEmpty { pairs.append(("Detached run", run)) }
        pairs += [
            ("Hook events", row.hookEventsLabel),
            // The verdict without the advice written for the agent.
            ("Last tool block", row.lastToolBlock.isEmpty ? "—" : row.lastToolBlock),
        ]
        if row.pendingApprovals > 0 { pairs.append(("Asks waiting", String(row.pendingApprovals))) }
        if !row.image.isEmpty { pairs.append(("Image", row.image)) }
        if row.processTree {
            // A stopped sandbox has no live processes, and a failed read has
            // none to show: the last tree is never shown as current.
            let payload = row.running ? processTrees[row.name] : nil
            let tree = SandboxProcessTree.lines(from: payload)
            pairs.append(("Processes", tree.isEmpty
                ? SandboxProcessTree.placeholder(from: payload, running: row.running)
                : tree.joined(separator: "\n")))
        }
        pairs.append(("Undo", row.undoLabel))
        let raised = SandboxRaisedAlerts.detailText(raisedAlerts(row))
        if !raised.isEmpty { pairs.append(("Alerts", raised)) }
        for violation in row.violations { pairs.append(("Policy clamp", violation)) }
        for warning in row.warnings { pairs.append(("Warning", warning)) }
        return pairs
    }

    private func detail(_ row: SandboxRow) -> some View {
        DCCard(row.name, systemImage: "info.circle") {
            KeyValueGrid(pairs: detailPairs(row))
            ForEach(row.alerts, id: \.self) { alert in
                Label(alert, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Cisco.orange)
            }
            HStack {
                Button("Stop…") { confirmStop = row }
                    .disabled(!row.running)
                if row.running, unsyncedStops.contains(Self.unsyncedKey(row)) {
                    Button("Stop anyway…") { confirmDiscardStop = row }
                        .help("defenseclaw sandbox stop \(row.name) --discard-unsynced: stops it without syncing its disk, losing what it wrote since its last sync.")
                }
                if row.copyMode {
                    // A copy's work comes back through pull, which shows it
                    // first; applying it merges into the working tree, so it
                    // runs in a terminal. A branch leaves the tree alone.
                    Button("Copy pull command") { copy(row.pullCommand) }
                        .help("Paste it in a terminal: it shows the changes, then --apply, --branch or --patch-out FILE brings them back.")
                    Button("Pull to branch") {
                        runCLI("Pull \(row.name) to branch dc/\(row.name)", row.pullToBranchArguments)
                    }
                    .help("Puts \(row.name)'s work on branch dc/\(row.name); your working tree stays as it is.")
                    Button("Pull to branch…") {
                        branchName = "dc/\(row.name)"
                        pullToNamedBranch = row
                    }
                    .help("Puts \(row.name)'s work on a branch you name (sandbox pull --branch-name); your working tree stays as it is.")
                } else {
                    Button("Review changes") {
                        runCLI("Review \(row.name)", ["sandbox", "review", row.name], mutation: false)
                    }
                }
                Button("Undo…") { undoRequest = SandboxUndoRequest(row: row) }
                    .disabled(!row.undoOffered)
                    .help(row.copyMode
                        ? "Shows what reverting the last pull --apply of \(row.name) would change, then asks."
                        : "Shows what undo would change (sandbox undo --preview), then asks.")
                Button("Delete…") { confirmDelete = row }
                    .help("defenseclaw sandbox delete \(row.name): removes the sandbox with its providers, credentials and snapshots.")
                Button("Copy connect command") { copy("defenseclaw sandbox connect \(ShellQuoting.quote(row.name))") }
            }
            .controlSize(.small)
            // The name comes from the daemon's list: only a name DefenseClaw
            // gives a sandbox goes into a command line.
            .disabled(!appState.sandboxActionsAvailable || !SandboxCommands.validName(row.name))
        }
    }

    private var asksCard: some View {
        DCCard("Asks", systemImage: "questionmark.circle") {
            if snapshot.asks.isEmpty {
                Text(SandboxSnapshot.noAsksText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                // Under allow_unblock: false the daemon refuses
                // approve --always; say so once, above the asks.
                if admin.unblockRefused {
                    Label(admin.alwaysRefusal, systemImage: "building.2")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(snapshot.asks) { ask in
                    SandboxAskRow(ask: ask) { confirmAlways = ask }
                }
            }
        }
    }

    /// How many feed rows show before "Show all": the newest, as before the
    /// feed kept the TUI's 500.
    private static let activityPreview = 60

    private var activityCard: some View {
        DCCard("Activity", systemImage: "waveform") {
            let saved = appState.sandboxSavedUnblocks
            let all = snapshot.activity
            let events = Array(all.reversed().prefix(showAllActivity ? SandboxSnapshot.feedLimit : Self.activityPreview))
            if events.isEmpty {
                Text("No activity yet. Destinations, blocks, tool blocks and findings appear here as they happen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                // openshell.admin.allow_unblock: false makes the daemon
                // report every block as not unblockable, so say why Unblock
                // is not offered (SandboxesPanelModel._unblock_action).
                if admin.unblockRefused, !snapshot.currentBlocks().isEmpty {
                    Label(admin.unblockRefusal, systemImage: "building.2")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    DocsLearnMoreLink(.sandboxAdminControls)
                        .font(.caption)
                } else if !snapshot.currentBlocks().isEmpty {
                    DocsLearnMoreLink(.sandboxNetwork, title: "About Blocked Sites")
                        .font(.caption)
                }
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(events) { event in
                        activityRow(event, savedUnblocks: saved)
                    }
                }
                if all.count > Self.activityPreview {
                    Button(showAllActivity ? "Show the newest \(Self.activityPreview)" : "Show all \(all.count) events") {
                        showAllActivity.toggle()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
        }
    }

    /// One feed row: time, glyph, sandbox, summary, and Unblock for a
    /// blocked destination still in force. A click on the row opens its
    /// detail (the TUI's Enter): category, reason, who decided a tool
    /// verdict, and whether, and why not, the block can be lifted.
    @ViewBuilder
    private func activityRow(_ event: SandboxActivity, savedUnblocks: [String]) -> some View {
        let note = snapshot.feedNote(event, admin: admin, savedUnblocks: savedUnblocks)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    expandedEvent = expandedEvent == event.id ? nil : event.id
                } label: {
                    HStack(spacing: 8) {
                        Text(event.time.map { $0.formatted(date: .omitted, time: .standard) } ?? "--:--:--")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(event.glyph)
                            .foregroundStyle(event.glyph == "✓" ? Cisco.green : (event.glyph == "✗" ? Cisco.red : Cisco.orange))
                        Text(event.sandbox).font(.caption).foregroundStyle(.secondary)
                        Text(event.summary).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show this event's details")
                Spacer()
                if snapshot.unblockOffered(event, admin: admin) {
                    SandboxUnblockMenu(
                        event: event,
                        why: snapshot.blockExplanation(sandbox: event.sandbox, host: event.host),
                        managed: snapshot.managed
                    ) { confirmAlwaysUnblock = event }
                } else if !note.isEmpty {
                    Text(note).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if expandedEvent == event.id {
                KeyValueGrid(pairs: snapshot.activityDetailPairs(event, admin: admin, savedUnblocks: savedUnblocks))
                    .padding(8)
                    .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    /// The refusal belongs to one sandbox, not to its name: a later sandbox
    /// created under the same --name must not inherit "Stop anyway…".
    static func unsyncedKey(_ row: SandboxRow) -> String {
        "\(row.name)|\(row.createdAt?.timeIntervalSince1970 ?? 0)"
    }

    /// Run one `defenseclaw sandbox …` command through the app's recorded
    /// command path, so Activity shows its argv, output and exit status. A
    /// mutation acts on what the daemon says now (sandboxActionsAvailable),
    /// unless it is one that does not depend on the sandbox snapshot (a
    /// shell wrapper: `needsSnapshot: false`), which still needs an
    /// installation the app may change. `reloadsConfig` re-reads config.yaml
    /// after a success, for a command that writes it.
    private func runCLI(
        _ title: String, _ arguments: [String], mutation: Bool = true,
        needsSnapshot: Bool = true, reloadsConfig: Bool = false
    ) {
        func allowed() -> Bool {
            guard mutation else { return true }
            return needsSnapshot ? appState.sandboxActionsAvailable : appState.installationMutationsAllowed
        }
        guard allowed() else { return }
        Task {
            guard allowed() else { return }
            let generation = appState.installationGeneration
            let result = await appState.runCommand(
                title: title, arguments: arguments, mutation: mutation, category: "sandbox", origin: "Sandboxes",
                refreshOnSuccess: reloadsConfig
            )
            guard generation == appState.installationGeneration else { return }
            if arguments.prefix(2) == ["sandbox", "stop"], arguments.count > 2, result.exitCode == 5 {
                let name = arguments[2]
                appState.sandboxActionMessage = SandboxStopOutcome.keptRunning(name: name, output: result.output)
                if SandboxStopOutcome.refusedForUnsyncedDisk(output: result.output),
                   let row = snapshot.sandboxes.first(where: { $0.name == name }) {
                    unsyncedStops.insert(Self.unsyncedKey(row))
                }
            } else {
                appState.sandboxActionMessage = result.output
                if result.succeeded, arguments.count > 2, ["stop", "delete"].contains(arguments[1]) {
                    unsyncedStops = unsyncedStops.filter { !$0.hasPrefix(arguments[2] + "|") }
                }
            }
            appState.sandboxActionFailed = !result.succeeded
            await appState.refreshSandboxes()
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        appState.sandboxActionMessage = "Copied: \(text)"
        appState.sandboxActionFailed = false
    }
}

/// Unblock for this sandbox, or (after a confirmation) for every sandbox.
struct SandboxUnblockMenu: View {
    @Environment(AppState.self) private var appState
    let event: SandboxActivity
    /// Why DefenseClaw blocked the destination, so the user knows what the
    /// unblock lifts (the TUI's unblock menu says it as its subtitle).
    var why = ""
    /// A managed computer's daemon ends a session unblock at the sandbox's
    /// next start and keeps an "always" one in the organization's gateway.
    var managed = false
    var always: () -> Void

    var body: some View {
        let key = "unblock|\(event.sandbox)|\(event.host)"
        Menu("Unblock") {
            Section(SandboxUnblockText.blocked(why: why)) {
                if !event.sandbox.isEmpty {
                    Button("Only in \(event.sandbox)") {
                        Task { await appState.unblockSandboxDestination(host: event.host, sandbox: event.sandbox, always: false) }
                    }
                    .help(SandboxUnblockText.onlyHere(managed: managed))
                }
                Button("In every sandbox (always)…", action: always)
            }
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(appState.sandboxActionInFlight(key) || !appState.sandboxActionsAvailable)
        .help(SandboxUnblockText.blocked(why: why) + " " + SandboxUnblockText.onlyHere(managed: managed))
    }
}

/// One rare ask with its decision buttons.
struct SandboxAskRow: View {
    @Environment(AppState.self) private var appState
    let ask: SandboxAsk
    var always: () -> Void
    var compact = false
    /// The ask's detail rows (the TUI's Enter): its ID, rationale,
    /// OpenShell's notes, how often it was tried and which decisions are open.
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: ask.risky ? "exclamationmark.shield.fill" : "questionmark.circle")
                    .foregroundStyle(ask.risky ? Cisco.orange : Cisco.blue)
                // Every endpoint Approve opens, not only the first: one ask
                // can cover several ports of one host.
                Text("\(ask.sandbox) wants \(ask.kindLabel): \(ask.opens)")
                    .font(.caption.weight(.medium))
                    .lineLimit(compact ? 2 : 3)
                    .help(ask.opens)
            }
            if !compact, !(ask.reason.isEmpty && ask.binary.isEmpty) {
                Text([ask.binary, ask.reason].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            let admin = appState.sandboxAdminPolicy
            // The daemon opens a port on this machine, and a private or
            // IP-literal address, for one sandbox only and refuses
            // approve --always for them: say why instead of offering it
            // (the TUI's AskRow.always_refusal).
            let alwaysNote = ask.alwaysNote(admin: admin)
            if !compact, !ask.alwaysRefusal.isEmpty {
                Text(alwaysNote).font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Button(ask.endpoints.count > 1 ? "Approve all \(ask.endpoints.count)" : "Approve") {
                    Task { await appState.decideSandboxAsk(ask, approve: true) }
                }
                .help("Opens \(ask.opens) for \(ask.sandbox)")
                if !compact {
                    Button("Always…", action: always)
                        .disabled(!ask.alwaysOffered(admin: admin))
                        .help(alwaysNote.isEmpty ? "Approve it for every future sandbox too (asks first)." : alwaysNote)
                }
                Button("Reject") { Task { await appState.decideSandboxAsk(ask, approve: false) } }
                if !compact {
                    Button(showDetails ? "Hide details" : "Details") { showDetails.toggle() }
                        .buttonStyle(.link)
                }
            }
            .controlSize(.small)
            .disabled(appState.sandboxActionInFlight("ask|\(ask.id)") || !appState.sandboxActionsAvailable)
            if !compact, showDetails {
                KeyValueGrid(pairs: ask.detailPairs(admin: admin))
                    .padding(8)
                    .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}

/// The menu-bar popover's Sandboxes section: active sandboxes, blocked
/// destinations with Unblock, and the rare asks. Hidden until sandboxes are on.
struct SandboxMenuSection: View {
    @Environment(AppState.self) private var appState
    var openPanel: () -> Void

    var body: some View {
        let snapshot = appState.sandbox
        if snapshot.status.loaded, snapshot.status.enabled {
            VStack(alignment: .leading, spacing: 6) {
                Button(action: openPanel) {
                    HStack(spacing: 6) {
                        Image(systemName: "cube.transparent").foregroundStyle(Cisco.blue)
                        Text("Sandboxes").font(.caption.weight(.semibold))
                        Text(snapshot.state == "ready"
                             ? "\(snapshot.active.count) active"
                             : "unavailable")
                            .font(.caption2)
                            .foregroundStyle(snapshot.state == "ready" ? Color.secondary : Cisco.orange)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
                if !snapshot.staleNote.isEmpty {
                    Text(snapshot.staleNote)
                        .font(.caption2)
                        .foregroundStyle(Cisco.orange)
                        .lineLimit(2)
                }
                ForEach(snapshot.active.prefix(3)) { row in
                    HStack(spacing: 6) {
                        Circle().fill(row.alerts.isEmpty ? Cisco.green : Cisco.orange).frame(width: 6, height: 6)
                        Text(row.name).font(.caption).lineLimit(1)
                        Spacer()
                        Text("\(row.harnessLabel) · \(row.uptimeText)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                let admin = appState.sandboxAdminPolicy
                ForEach(Array(snapshot.recentBlocks.filter { snapshot.unblockOffered($0, admin: admin) }.prefix(2))) { event in
                    HStack(spacing: 6) {
                        Text("✗").foregroundStyle(Cisco.red)
                        Text(event.summary).font(.caption2).lineLimit(1)
                        Spacer()
                        Button("Unblock") {
                            Task {
                                await appState.unblockSandboxDestination(host: event.host, sandbox: event.sandbox, always: false)
                            }
                        }
                        .controlSize(.mini)
                        .help("Unblock \(event.host) for \(event.sandbox) (use the Sandboxes panel to unblock everywhere)")
                        .disabled(!appState.sandboxActionsAvailable)
                    }
                }
                ForEach(snapshot.asks.prefix(2)) { ask in
                    SandboxAskRow(ask: ask, always: openPanel, compact: true)
                }
                if let message = appState.sandboxActionMessage {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(appState.sandboxActionFailed ? Cisco.orange : .secondary)
                        .lineLimit(2)
                }
            }
        }
    }
}

/// Overview's Sandboxes card. Empty until sandboxes were set up.
struct SandboxOverviewCard: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let snapshot = appState.sandbox
        if snapshot.status.loaded, snapshot.status.enabled {
            DCCard("Sandboxes", systemImage: "cube.transparent") {
                Text(snapshot.headline)
                    .font(.caption)
                    .foregroundStyle(snapshot.state == "ready" ? Color.secondary : Cisco.orange)
                if !snapshot.staleNote.isEmpty {
                    Text(snapshot.staleNote)
                        .font(.caption2)
                        .foregroundStyle(Cisco.orange)
                }
                HStack(spacing: 18) {
                    metric("Active", "\(snapshot.active.count)")
                    metric("Blocked sites", "\(snapshot.sandboxes.reduce(0) { $0 + $1.blocked })")
                    metric("Asks", "\(snapshot.asks.count)", tint: snapshot.asks.isEmpty ? .primary : Cisco.orange)
                    // Health alerts plus the alerts each sandbox raised (the
                    // TUI's alerts_cell).
                    let alerts = snapshot.sandboxes.reduce(0) {
                        $0 + $1.alerts.count + SandboxRaisedAlerts.total(SandboxRaisedAlerts.counts(for: $1, alerts: appState.unackedAlerts))
                    }
                    metric("Alerts", "\(alerts)", tint: alerts > 0 ? Cisco.orange : .primary)
                }
                Button("Open Sandboxes") { appState.openSandboxes() }
                    .controlSize(.small)
            }
        }
    }

    private func metric(_ title: String, _ value: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(tint)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
