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

// Setup panel (spec §9.13): TUI setup workflows as data-driven native forms,
// each ending in a review step that shows the exact `defenseclaw setup …`
// command before applying via CLIRunner. Plus a typed config editor whose
// section catalog is dumped from the installed runtime (self-updating on
// runtime upgrades) and whose saves go through the runtime's own writer.

import SwiftUI

// MARK: - Wizard model (data-driven; one table per wizard)

struct WizardField: Identifiable {
    enum Kind {
        case text(placeholder: String)
        case secure(placeholder: String)
        case choice(options: [String])
        case bool       // click-style paired flag: --key / --no-key
        case flagOnly   // bare flag: emit --key when on, nothing when off
    }

    let key: String          // CLI flag name, e.g. "provider" → --provider=
    let label: String
    let kind: Kind
    var defaultValue: String = ""
    /// Only shown when (other field key, required value) matches — ports _SETUP_DRIVER_FLAGS.
    var visibleWhen: (key: String, equals: [String])? = nil
    /// Optional second condition, ANDed with visibleWhen (e.g. action==setup
    /// AND connector is a proxy connector).
    var visibleWhen2: (key: String, equals: [String])? = nil
    /// Optional third driver for provider-family auth subgroups.
    var visibleWhen3: (key: String, equals: [String])? = nil
    var help: String = ""
    /// TUI form rule (tui/panels/setup.py _wizard_args): a field left at the
    /// value it opened on emits no flag, a change always emits one — so an
    /// untouched Run never rewrites a setting the CLI would otherwise keep.
    var emitsOnlyOnChange: Bool = false
    /// Hidden on runtimes older than this major (runtime 1.0.x additions
    /// a 0.8.x CLI rejects as unknown options). An unknown runtime version
    /// counts as pre-1.0, as SecretStandardInputTransport does.
    var minimumRuntimeMajor: Int? = nil
    /// On pre-1.0 runtimes the field takes this kind (a click `is_flag`
    /// toggle has no --no- form; a choice list is narrower) and default.
    var legacyKind: Kind? = nil
    var legacyDefault: String? = nil

    var id: String { key }
}

struct WizardDefinition: Identifiable {
    let id: String
    let title: String
    let icon: String
    let blurb: String
    /// Verb prefix, e.g. ["setup", "llm"] or ["setup"] (+ commandField) or ["agent", "discovery"].
    let baseArgs: [String]
    /// Field whose VALUE becomes the next positional argument (the subcommand),
    /// optionally renamed via commandMap — e.g. connector "claudecode" → "claude-code".
    var commandField: String? = nil
    var commandMap: [String: String] = [:]
    /// Append --yes (only where the CLI supports -y/--yes).
    var appendYes: Bool = false
    /// Append --non-interactive (setup llm / guardrail style commands, which
    /// otherwise treat flags as prompt pre-fills and still prompt — aborting
    /// without a TTY).
    var appendNonInteractive: Bool = false
    /// True for subcommands with no flags — they only run as interactive
    /// terminal wizards, so the sheet offers Copy Command instead of Apply.
    var interactiveOnly: Bool = false
    /// Optional exact argv builder for setup areas whose command shape is
    /// conditional or emits follow-up commands. The Bool requests masked
    /// secret values for review display.
    var commandBuilder: (([String: String], Bool) -> [[String]])? = nil
    /// Field delivered through stdin instead of argv (currently `keys set`).
    var secretInputField: String? = nil
    /// Secret fields exported only to the child process environment. Values
    /// are masked in review and Activity history and never enter argv.
    var secretEnvironment: (([String: String]) -> [String: String])? = nil
    /// Optional form validation. Returning a message keeps Review disabled and
    /// surfaces the same requirement before invoking the CLI.
    var validation: (([String: String]) -> String?)? = nil
    /// Optional live-config prefill: values derived from config.yaml override
    /// static defaults so an untouched apply never resets current posture.
    var liveDefaults: ((YAMLNode) -> [String: String])? = nil
    /// Exact argv builder that also sees the values the form opened on (the
    /// TUI field's `default`): a field left at the value it opened on emits
    /// no flag, so an untouched Run never rewrites a setting the CLI keeps
    /// when the flag is omitted. Takes precedence over `commandBuilder`.
    var baselineCommandBuilder: ((_ values: [String: String], _ opened: [String: String]) -> [[String]])? = nil
    /// tui/panels/setup.py _DEPENDENT_FIELD_REBUILDERS: when one of `drivers`
    /// changes, `seed` re-derives the dependent fields from config.yaml for
    /// the new selection (their values and the baseline they opened on), so
    /// one connector's policy is never shown, or written, for another.
    var dependentDefaults: (drivers: [String], seed: (YAMLNode, [String: String]) -> [String: String])? = nil
    /// Values computed from the form's other values — visibility drivers a
    /// field's three ANDed `visibleWhen` rules cannot express (an OR, a
    /// fourth condition). Never edited, never emitted.
    var derivedValues: (([String: String]) -> [String: String])? = nil
    let fields: [WizardField]
}

// MARK: - Setup panel

struct SetupView: View {
    @Environment(AppState.self) private var appState
    @State private var activeWizard: WizardDefinition?
    @State private var showRedactionPolicy = false
    @State private var showRuntimeControls = false
    @State private var wizardSearch = ""
    /// What the Status column's read-only probes reported (`keys list
    /// --json`, `setup observability list --json`); nil until they answer.
    @State private var statusCredentials: SetupTaskCatalog.Credentials?
    @State private var statusDestinations: [SetupTaskCatalog.Destination]?
    @State private var latestProbe: UUID?

    /// What each task is rated from (setup_catalog.task_status): config.yaml,
    /// the configured connector set, gateway reachability and the probes.
    private var statusInputs: SetupTaskCatalog.Inputs {
        let config = appState.config
        let single = config.activeConnector
        return SetupTaskCatalog.Inputs(
            raw: config.raw,
            activeConnectors: config.connectors.isEmpty ? (single.isEmpty ? [] : [single]) : config.connectors,
            gatewayReachable: appState.gatewayReachable,
            credentials: statusCredentials,
            destinations: statusDestinations,
            failingExports: Set(appState.health.observabilityRows.filter {
                $0.target != "audit_sinks" && ($0.state.lowercased() == "failing" || $0.circuit.lowercased() == "open")
            }.map(\.name)),
            restartPending: appState.configRestartPending != nil
        )
    }

    /// The TUI loads the credential snapshot and the observability plan as
    /// the Setup panel opens. Both are listings (no values, nothing written)
    /// and run unrecorded, like the config catalog dump.
    private func loadTaskStatusProbes() async {
        let probe = UUID()
        latestProbe = probe
        let generation = appState.installationGeneration
        let cli = appState.cli
        async let keys = cli.run(arguments: ["keys", "list", "--json"], mutation: false)
        async let plan = cli.run(arguments: ["setup", "observability", "list", "--json"], mutation: false)
        let (keysResult, planResult) = await (keys, plan)
        guard generation == appState.installationGeneration, latestProbe == probe, !Task.isCancelled else { return }
        if keysResult.succeeded, !keysResult.outputTruncated, let parsed = SetupTaskCatalog.credentials(fromKeysList: keysResult.output) {
            statusCredentials = parsed
        } else {
            statusCredentials = .init(error: "keys list --json failed")
        }
        statusDestinations = planResult.succeeded && !planResult.outputTruncated
            ? SetupTaskCatalog.destinations(fromObservabilityList: planResult.output) : nil
    }

    @ViewBuilder
    private var setupDetails: some View {
        if let credentials = statusCredentials, !credentials.entries.isEmpty {
            DisclosureGroup("Credential status (\(credentials.rows))") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                    ForEach(Array(credentials.entries.enumerated()), id: \.offset) { _, entry in
                        GridRow {
                            Text(entry.name).font(.system(.caption, design: .monospaced))
                            Text(entry.requirement.replacingOccurrences(of: "_", with: " ").capitalized)
                            Text(entry.configured ? "Set" : "Unset")
                                .foregroundStyle(!entry.configured && entry.requirement == "required" ? Cisco.orange : Color.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                DocsLearnMoreLink(DocsLinks.wizard("credentials"), title: "How credentials are stored")
            }
        }
        if let destinations = statusDestinations, !destinations.isEmpty {
            DisclosureGroup("Telemetry destinations (\(destinations.count))") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Redaction controls which details leave this Mac. Mixed destinations can send some data unchanged.")
                    ForEach(Array(destinations.enumerated()), id: \.offset) { _, destination in
                        HStack {
                            Text(destination.name).bold()
                            Text(destination.enabled ? "Enabled" : "Disabled")
                            Text(destination.redaction.isEmpty ? "Redaction unknown" : destination.redaction)
                        }
                    }
                    DocsLearnMoreLink(DocsLinks.wizard("observability"), title: "Review telemetry exports")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func statusColor(_ status: SetupTaskStatus) -> Color {
        switch status.state {
        case .ok: Cisco.green
        case .attention: Cisco.orange
        case .off, .notApplicable: .secondary
        }
    }

    /// The task's Status cell, with what needs fixing (and the command that
    /// fixes it) as its tooltip — the TUI's Status column and task detail.
    @ViewBuilder
    private func statusBadge(_ id: String, inputs: SetupTaskCatalog.Inputs) -> some View {
        if let status = SetupTaskCatalog.status(for: id, inputs) {
            let problems = SetupTaskCatalog.problems(for: id, inputs)
            Text(status.label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(statusColor(status))
                .lineLimit(1)
                .help(problems.isEmpty ? status.label
                      : problems.map { $0.fix.isEmpty ? "\($0.title): \($0.detail)" : "\($0.title): \($0.detail) Fix: \($0.fix)" }
                        .joined(separator: "\n"))
                .accessibilityLabel("Status: \(status.label)")
        }
    }

    /// Presentation grouping for the setup wizards. Layout only: the wizard
    /// catalog is TUIWizards.all, and any wizard not named here lands in
    /// "More" so a newly ported one is never hidden.
    private static let groupOrder: [(title: String, caption: String, ids: [String])] = [
        ("Essentials", "What most installs need: agents, keys, the model, and the gateway.",
         ["connector", "credentials", "llm", "guardrail", "gateway"]),
        ("Protection", "Scanners, enforcement actions, sandboxing, and discovery.",
         ["skill-scanner", "mcp-scanner", "guardrail-actions", "sandbox", "acp-guard",
          "ai-discovery", "trusted-paths", "token-rotation"]),
        ("Integrations", "Send findings and telemetry elsewhere, or add external catalogs and providers.",
         ["ai-defense", "splunk", "splunk-dashboards", "galileo", "local-observability",
          "observability", "webhooks", "notification-routing", "registries", "custom-providers"]),
    ]

    private var wizardGroups: [(title: String, caption: String, wizards: [WizardDefinition])] {
        let query = wizardSearch.trimmingCharacters(in: .whitespaces).lowercased()
        func matches(_ wizard: WizardDefinition) -> Bool {
            query.isEmpty || wizard.title.lowercased().contains(query) || wizard.blurb.lowercased().contains(query)
        }
        var remaining = TUIWizards.all
        var groups: [(title: String, caption: String, wizards: [WizardDefinition])] = []
        for group in Self.groupOrder {
            let wizards = group.ids.compactMap { id in remaining.first { $0.id == id } }
            remaining.removeAll { group.ids.contains($0.id) }
            let visible = wizards.filter(matches)
            if !visible.isEmpty { groups.append((group.title, group.caption, visible)) }
        }
        let rest = remaining.filter(matches)
        if !rest.isEmpty { groups.append(("More", "", rest)) }
        return groups
    }

    private func wizardTile(_ wizard: WizardDefinition, inputs: SetupTaskCatalog.Inputs) -> some View {
        Button {
            activeWizard = wizard
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: wizard.icon)
                        .font(.title3)
                        .foregroundStyle(Cisco.blue)
                    Text(wizard.title).font(.headline)
                    Spacer()
                }
                // The Status column of the TUI's task list.
                statusBadge(wizard.id, inputs: inputs)
                Text(wizard.blurb)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(minHeight: 108, maxHeight: .infinity, alignment: .topLeading)
            .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(!appState.installationMutationsAllowed)
    }

    var body: some View {
        let inputs = statusInputs
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let reason = appState.installationReadOnlyReason {
                    Label(reason, systemImage: "lock.shield")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Cisco.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                ForEach(SetupTaskCatalog.readinessProblems(inputs), id: \.title) { problem in
                    HStack(alignment: .firstTextBaseline) {
                        Label(problem.title, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Cisco.orange)
                        Text(problem.detail).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        switch problem.title {
                        case "Restart Pending": DocsLearnMoreLink(.restartRequired, title: "Restart guide")
                        case "Registry / Asset Policy": DocsLearnMoreLink(DocsLinks.panel("registries"), title: "Registry guide")
                        case "Required Credentials": DocsLearnMoreLink(DocsLinks.wizard("credentials"), title: "Credential guide")
                        case "Telemetry": DocsLearnMoreLink(DocsLinks.wizard("observability"), title: "Export guide")
                        default: DocsLearnMoreLink(.setupProblems, title: "Troubleshoot")
                        }
                    }.font(.callout)
                }
                if !appState.installationMutationsAllowed {
                    AIDefenseInspectionView()
                }
                setupDetails.font(.callout)
                if !wizardSearch.isEmpty, wizardGroups.isEmpty {
                    Text("No setup areas match “\(wizardSearch)”.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(wizardGroups, id: \.title) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title).font(.title3.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            if !group.caption.isEmpty {
                                Text(group.caption).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12, alignment: .top)], spacing: 12) {
                            ForEach(group.wizards) { wizard in
                                wizardTile(wizard, inputs: inputs)
                            }
                        }
                    }
                }
                if wizardSearch.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Policy and Runtime").font(.title3.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        HStack {
                            Button("Model Routing, Budgets & Usage") { appState.selectedPanel = .routing }
                            statusBadge("semantic-routing", inputs: inputs)
                            Button("Guardrail Cascade & Runtime Controls…") { showRuntimeControls = true }
                            Button("Agent Substrate") { appState.selectedPanel = .substrate }
                        }
                        .disabled(!Runtime1010Features.supported(appState.installedRuntimeVersion))
                        HStack {
                            Button { showRedactionPolicy = true } label: {
                                Label("Redaction Policy — inspect profiles, buckets, destinations, and routes", systemImage: "eye.slash")
                            }
                            .disabled(appState.runtimeSetupCommands?.contains("redaction") != true)
                            statusBadge("redaction", inputs: inputs)
                        }
                    }
                }

                Divider().padding(.vertical, 4)

                Text("Config Editor").font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Typed, sectioned config.yaml editor generated from the installed runtime's own catalog — new runtime settings appear here automatically. Changes are diff-reviewed, saved through the runtime's config writer, and flagged when a gateway restart is needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ConfigEditorView()
            }
            .padding(16)
        }
        .searchable(text: $wizardSearch, prompt: "Search setup areas")
        .task(id: appState.installationGeneration) {
            statusCredentials = nil
            statusDestinations = nil
            await loadTaskStatusProbes()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dcRefreshPanel)) { _ in
            Task { await loadTaskStatusProbes() }
        }
        // A finished wizard changes what the probes report.
        .onChange(of: appState.configDiskGeneration) { _, _ in
            Task { await loadTaskStatusProbes() }
        }
        .sheet(item: $activeWizard) { wizard in
            WizardSheet(wizard: wizard)
                .environment(appState)
        }
        .sheet(isPresented: $showRuntimeControls) {
            VStack {
                RuntimeFeaturesView(area: .controls).environment(appState)
                Button("Done") { showRuntimeControls = false }.padding(.bottom)
            }.frame(width: 850, height: 720)
        }
        .sheet(isPresented: $showRedactionPolicy) {
            RedactionPolicySheet().environment(appState)
        }
    }
}

// MARK: - Wizard sheet

struct WizardSheet: View {
    let wizard: WizardDefinition
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var values: [String: String] = [:]
    /// The values the form opened on (static defaults + live config), the
    /// baseline for fields that emit only when changed.
    @State private var seededValues: [String: String] = [:]
    /// What `sandbox doctor` said about this machine while the Sandbox form
    /// is open (the TUI's machine line under Install OpenShell).
    @State private var sandboxMachine: TUIWizards.SandboxMachineCheck?
    @State private var sandboxMachineCheckFailed = false
    /// One line per backend of `sandbox backends --json` (runtime 1.0.12+);
    /// empty when it did not answer.
    @State private var sandboxBackendLines: [String] = []
    /// The existing destinations or webhooks the Name row offers (the TUI's
    /// `E` list editors); empty until the listing answers.
    @State private var listedResourceNames: [String] = []
    @State private var modelCatalog = LLMModelCatalog()
    @State private var revealedSecrets: Set<String> = []
    @State private var phase: Phase = .form
    @State private var output = ""
    @State private var exitCode: Int32?
    @State private var confirmConnectorReplacement = false
    @State private var activeRunID: UUID?
    @State private var runningStep = "Applying…"

    private var displayedOutput: String {
        let live = activeRunID.flatMap { id in appState.activity.entries.first { $0.id == id }?.output } ?? ""
        return output + live
    }

    enum Phase { case form, review, running, done }

    /// The fields the installed runtime accepts (1.0.x additions hidden on
    /// older runtimes, legacy kinds there).
    private var effectiveFields: [WizardField] {
        TUIWizards.fields(of: wizard, runtimeMajor: TUIWizards.runtimeMajor(appState.installedRuntimeVersion))
    }

    /// setup_catalog.task_problems: the readiness checks this task owns that
    /// need attention, from config.yaml and gateway reachability.
    private var taskProblems: [SetupReadinessProblem] {
        let config = appState.config
        let single = config.activeConnector
        return SetupTaskCatalog.problems(for: wizard.id, .init(
            raw: config.raw,
            activeConnectors: config.connectors.isEmpty ? (single.isEmpty ? [] : [single]) : config.connectors,
            gatewayReachable: appState.gatewayReachable
        ))
    }

    /// The form's values plus the wizard's derived visibility drivers.
    private var resolvedValues: [String: String] {
        TUIWizards.resolvedValues(of: wizard, values: values)
    }

    private var visibleFields: [WizardField] {
        let resolved = resolvedValues
        return effectiveFields.filter { TUIWizards.isVisible($0, values: resolved) }
    }

    /// tui/panels/setup.py apply_sandbox_machine_check: read `sandbox doctor
    /// --json` (read-only) as the Sandbox form opens; Install OpenShell
    /// follows the check unless the operator already changed it. A missing
    /// OpenShell pre-checks the install; a working one leaves the in-place
    /// upgrade (which restarts the gateway) off until the operator turns it on.
    private func checkSandboxMachine() {
        Task {
            let result = await appState.runCommand(
                title: "Sandbox machine check", arguments: ["sandbox", "doctor", "--json"],
                mutation: false, category: "info", origin: "Setup"
            )
            guard phase == .form else { return }
            guard let check = TUIWizards.sandboxMachineCheck(from: result.output) else {
                sandboxMachineCheckFailed = true
                return
            }
            sandboxMachine = check
            if check.openshellNeeded, values["install-openshell"] == seededValues["install-openshell"] {
                values["install-openshell"] = "yes"
                seededValues["install-openshell"] = "yes"
            }
            // A gateway no Homebrew service runs keeps the telemetry setting
            // of the environment it was started with: not asked, never sent.
            values["openshell-unmanaged"] = check.unmanaged ? "yes" : "no"
            seededValues["openshell-unmanaged"] = values["openshell-unmanaged"]
            await loadSandboxBackends()
        }
    }

    /// tui/sandbox_panel.py probe_sandbox_machine: `sandbox backends --json`
    /// (the backends' own version commands only: no daemon, network or
    /// container) for the form's read-only Backends row. The command is new
    /// in runtime 1.0.12, so an older or unknown runtime is not asked.
    private func loadSandboxBackends() async {
        guard let version = appState.installedRuntimeVersion,
              SandboxConfigKeys.runtimeUsesSandboxNamespace(version) else { return }
        let result = await appState.runCommand(
            title: "Sandbox backends", arguments: ["sandbox", "backends", "--json"],
            mutation: false, category: "info", origin: "Setup"
        )
        guard phase == .form, result.succeeded else { return }
        sandboxBackendLines = SandboxBackend.setupLines(report: RuntimeFeatureJSON.object(result.output))
    }

    /// tui/screens/setup_resource_editor.py: enable / disable / remove / test
    /// act on a destination or webhook that exists, so the form lists them
    /// (`setup observability list --json` / `setup webhook list --json`,
    /// read-only) instead of asking for the name from memory.
    private func loadListedResources() {
        guard let arguments = TUIWizards.resourceListArguments(wizardID: wizard.id, values: values) else { return }
        Task {
            let result = await appState.runCommand(
                title: wizard.id == "webhooks" ? "List webhooks" : "List observability destinations",
                arguments: arguments, mutation: false, category: "info", origin: "Setup"
            )
            guard phase == .form else { return }
            listedResourceNames = result.succeeded
                ? TUIWizards.listedResourceNames(fromListJSON: result.output, pattern: TUIWizards.resourceNamePattern(wizardID: wizard.id))
                : []
        }
    }

    /// Whether the Name row picks from the listing: an action on an existing
    /// entry, with a listing to pick from.
    private func picksListedResource(_ field: WizardField) -> Bool {
        field.key == "name" && !listedResourceNames.isEmpty
            && TUIWizards.resourceListArguments(wizardID: wizard.id, values: values) != nil
            && (values["action"] ?? "add") != "add"
    }

    /// The read-only rows of the Sandbox form (setup.py sandbox_wizard_fields
    /// "Backends", "This machine" and, on a Mac, "Compute Driver").
    @ViewBuilder
    private var sandboxMachineRows: some View {
        if !sandboxBackendLines.isEmpty {
            LabeledContent("Backends") {
                Text(sandboxBackendLines.joined(separator: "\n"))
                    .font(.caption)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            Text("What defenseclaw sandbox backends lists (read-only).").font(.caption2).foregroundStyle(.secondary)
        }
        LabeledContent("This machine") {
            Text(TUIWizards.sandboxMachineLine(sandboxMachine, failed: sandboxMachineCheckFailed))
                .font(.caption)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        LabeledContent("Compute driver") {
            Text(TUIWizards.sandboxComputeDriverValue).font(.caption)
        }
        Text(TUIWizards.sandboxComputeDriverHint(
            microvmStarts: sandboxMachine?.microvmStarts ?? false, unmanaged: sandboxMachine?.unmanaged ?? false
        ))
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    /// The exact CLI invocation, shown verbatim in review (parity requirement);
    /// the rules live in TUIWizards.genericArguments so they are unit-tested.
    private func buildArguments(maskSecrets: Bool) -> [String] {
        TUIWizards.genericArguments(for: wizard, values: values, seeded: seededValues, visibleFields: visibleFields)
    }

    private func buildCommands(maskSecrets: Bool) -> [[String]] {
        if let baselineBuilder = wizard.baselineCommandBuilder {
            return baselineBuilder(values, seededValues)
        }
        if let commandBuilder = wizard.commandBuilder {
            return commandBuilder(values, maskSecrets)
        }
        return [buildArguments(maskSecrets: maskSecrets)]
    }

    private var cliCommands: [[String]] { buildCommands(maskSecrets: false) }

    private var commandEnvironment: [String: String] {
        let visibleKeys = Set(visibleFields.map(\.key))
        let scopedValues = values.filter { visibleKeys.contains($0.key) }
        return wizard.secretEnvironment?(scopedValues) ?? [:]
    }

    private var validationMessage: String? {
        if let message = wizard.validation?(values) { return message }
        return SetupSecretTransportPolicy.validationMessage(
            wizard: wizard,
            values: values,
            visibleFields: visibleFields
        )
    }

    private var replacesConnectorRoster: Bool {
        wizard.id == "connector"
            && (values["action"] == "batch"
                || (values["action"] == "setup" && values["replace"] == "yes"))
    }

    /// TUI setup.py: the connector wizard's Guardrail mode seeds from the
    /// chosen connector's effective mode (its override, else guardrail.mode),
    /// or the global mode for batch, so an untouched apply keeps the live
    /// posture rather than downgrading an action-mode connector to observe.
    private func seedConnectorGuardrailMode() {
        let connector = values["action"] == "batch" ? "" : (values["connector"] ?? "")
        let mode = appState.config.effectiveGuardrailMode(for: connector).lowercased()
        values["mode"] = ["observe", "action"].contains(mode) ? mode : "observe"
    }

    /// The current values of the wizard's dependent-field drivers ("" when
    /// it has none), observed so a change re-seeds the dependent fields.
    private var dependentDriverState: String {
        guard let drivers = wizard.dependentDefaults?.drivers else { return "" }
        return drivers.map { values[$0] ?? "" }.joined(separator: "\u{1F}")
    }

    /// tui/panels/setup.py recompute_dependent_fields: re-seed the fields
    /// that belong to the selected driver (a connector's mode, rule pack,
    /// block message and approval) from config.yaml. The re-seeded value is
    /// also the new baseline, so only a later edit emits a flag.
    private func reseedDependentFields() {
        guard let dependent = wizard.dependentDefaults else { return }
        for (key, value) in dependent.seed(appState.config.raw, values) {
            values[key] = value
            seededValues[key] = value
        }
    }

    private var displayCommand: String {
        let commands = buildCommands(maskSecrets: true)
        guard !commands.isEmpty else { return "(no changes selected — nothing to apply)" }
        return commands.enumerated()
            .map { index, command in
                let environment = index == 0
                    ? commandEnvironment.keys.sorted().map { "\($0)=••••••" }
                    : []
                return (environment + ["defenseclaw"] + command).joined(separator: " ")
            }
            .joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: wizard.icon).foregroundStyle(Cisco.blue)
                Text("Setup: \(wizard.title)").font(.headline)
                Spacer()
                DCInspectorCloseButton { dismiss() }
                    .help("Close")
                    .accessibilityLabel("Close")
            }
            if wizard.id == "ai-defense" {
                AIDefenseInspectionView()
            } else {
                Text(wizard.blurb).font(.caption).foregroundStyle(.secondary)
            }
            // The task's own readiness checks that need attention, with the
            // command that fixes each (the TUI task detail).
            if phase == .form {
                ForEach(taskProblems, id: \.title) { problem in
                    Label(problem.fix.isEmpty ? "\(problem.title): \(problem.detail)"
                          : "\(problem.title): \(problem.detail) Fix: \(problem.fix)",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(Cisco.orange)
                        .textSelection(.enabled)
                }
            }

            switch phase {
            case .form: formBody
            case .review: reviewBody
            case .running, .done: runBody
            }
        }
        .padding(18)
        // The longer forms (Sandbox, Guardrail, LLM) get a taller sheet.
        .frame(width: wizard.id == "sandbox" ? 640 : 560,
               height: wizard.id == "sandbox" ? 640 : (wizard.id == "ai-defense" || wizard.fields.count > 16 ? 600 : 480))
        .onAppear {
            for field in effectiveFields where values[field.key] == nil {
                values[field.key] = field.defaultValue
            }
            // Live-config prefill outranks static defaults (never downgrade
            // current posture on an untouched apply).
            if let liveDefaults = wizard.liveDefaults {
                for (key, value) in liveDefaults(appState.config.raw) where !value.isEmpty {
                    values[key] = value
                }
            }
            // TUI parity (1.0.7): the connector wizard preselects
            // config.active_connector() — guardrail.connector, else the
            // roster (claw.mode when listed, else its first name), else
            // claw.mode — and nothing when no connector is configured.
            if wizard.id == "connector" {
                let configured = appState.config.activeConnector
                if TUIWizards.connectors.contains(configured) { values["connector"] = configured }
                seedConnectorGuardrailMode()
            }
            seededValues = values
            if wizard.interactiveOnly { phase = .review } // nothing to fill in
            if wizard.id == "sandbox" { checkSandboxMachine() }
            loadListedResources()
            loadModelCatalog()
        }
        .onChange(of: dependentDriverState) { _, _ in reseedDependentFields() }
        // Per-connector webhooks are their own list.
        .onChange(of: wizard.id == "webhooks" ? (values["connector"] ?? "") : "") { old, new in
            if !old.isEmpty, old != new { loadListedResources() }
        }
        .onChange(of: wizard.id == "connector" ? "\(values["action"] ?? "")/\(values["connector"] ?? "")" : "") { _, driver in
            // TUI rebuilders: a new Connector/Action re-seeds the Guardrail
            // mode instead of carrying a prior connector's mode along.
            if !driver.isEmpty { seedConnectorGuardrailMode() }
        }
        .alert("Replace the connector roster?", isPresented: $confirmConnectorReplacement) {
            Button("Cancel", role: .cancel) {}
            Button("Replace Connectors", role: .destructive) { apply() }
        } message: {
            Text("This removes the other configured connectors from the active DefenseClaw roster. Their local agent files may remain installed until separately removed.")
        }
    }

    private var formBody: some View {
        VStack(alignment: .leading) {
            Form {
                ForEach(visibleFields) { field in
                    if wizard.id == "sandbox", field.key == "install-openshell" {
                        sandboxMachineRows
                    }
                    fieldRow(field)
                    if !field.help.isEmpty {
                        Text(field.help).font(.caption2).foregroundStyle(.secondary)
                    }
                    if wizard.id == "sandbox", field.key == "install-openshell" {
                        Text(TUIWizards.sandboxInstallHint(sandboxMachine, failed: sandboxMachineCheckFailed))
                            .font(.caption2).foregroundStyle(Cisco.orange)
                    }
                }
            }
            .formStyle(.grouped)
            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Cisco.red)
            }
            Spacer()
            HStack {
                // HIG: the sheet's help button sits in the lower corner
                // opposite its dismissal buttons.
                DocsHelpButton(DocsLinks.wizard(wizard.id, values: values))
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Review") { phase = .review }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Cisco.blue)
                    .disabled(validationMessage != nil)
            }
        }
    }

    /// The provider and instance fields that scope a model field carrying
    /// the TUI's `picker="llm"`: the LLM wizard's Model and the Guardrail
    /// wizard's judge Model (tui/panels/setup.py).
    private func modelPickerKeys(_ field: WizardField) -> (provider: String, instance: String)? {
        switch (wizard.id, field.key) {
        case ("llm", "model"): ("provider", "instance-name")
        case ("guardrail", "judge-model"): ("judge-provider", "judge-instance-name")
        default: nil
        }
    }

    /// llm_model_candidates: a custom instance's own models when it lists
    /// any, else the runtime catalog's ids for the provider.
    private func modelSuggestions(_ field: WizardField) -> [String] {
        guard let keys = modelPickerKeys(field) else { return [] }
        let custom = (appState.config.raw["llm_providers.custom"]?.sequence ?? []).compactMap { entry -> LLMModelCatalog.CustomInstance? in
            guard let name = entry["name"]?.string else { return nil }
            return LLMModelCatalog.CustomInstance(
                name: name, models: entry["available_models"]?.sequence?.compactMap(\.string) ?? []
            )
        }
        return modelCatalog.models(
            provider: values[keys.provider] ?? "anthropic", instance: values[keys.instance] ?? "", customInstances: custom
        )
    }

    /// Read-only: the catalog file inside the installed runtime's wheel.
    private func loadModelCatalog() {
        guard wizard.fields.contains(where: { modelPickerKeys($0) != nil }) else { return }
        let venv = appState.installationContext.venvURL
        Task {
            modelCatalog = await Task.detached(priority: .utility) { LLMModelCatalog.load(venv: venv) }.value
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: WizardField) -> some View {
        let binding = Binding(
            get: { values[field.key] ?? "" },
            set: { values[field.key] = $0 }
        )
        switch field.kind {
        case .text where picksListedResource(field):
            // The current value stays selectable even when the listing
            // does not name it (validation still applies).
            let current = values[field.key] ?? ""
            Picker(field.label, selection: binding) {
                Text("Choose…").tag("")
                if !current.isEmpty, !listedResourceNames.contains(current) { Text(current).tag(current) }
                ForEach(listedResourceNames, id: \.self) { Text($0).tag($0) }
            }
        case .text(let placeholder) where !modelSuggestions(field).isEmpty:
            // The TUI's model picker (screens/model_picker.py): the
            // runtime's curated ids for the chosen provider, with free text
            // still accepted.
            HStack {
                TextField(field.label, text: binding, prompt: Text(placeholder))
                Menu {
                    ForEach(modelSuggestions(field), id: \.self) { model in
                        Button(model) { values[field.key] = model }
                    }
                } label: {
                    Image(systemName: "list.bullet")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Models the installed runtime suggests for this provider. Any model id can be typed.")
                .accessibilityLabel("Suggested models")
            }
        case .text(let placeholder):
            TextField(field.label, text: binding, prompt: Text(placeholder))
        case .secure(let placeholder):
            HStack {
                if revealedSecrets.contains(field.key) {
                    TextField(field.label, text: binding, prompt: Text(placeholder))
                } else {
                    SecureField(field.label, text: binding, prompt: Text(placeholder))
                }
                Button {
                    if revealedSecrets.contains(field.key) { revealedSecrets.remove(field.key) }
                    else { revealedSecrets.insert(field.key) }
                } label: {
                    Image(systemName: revealedSecrets.contains(field.key) ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .help("Toggle secret visibility")
                .accessibilityLabel(revealedSecrets.contains(field.key) ? "Hide \(field.label)" : "Show \(field.label)")
            }
        case .choice(let options):
            // A configured value outside the catalog (a custom scanner
            // policy, a retired provider) stays selectable so an untouched
            // Run keeps it, as the TUI prepends it to the choices.
            // The entry comes from the value the form opened on (the TUI
            // builds its choices once), so it survives browsing the catalog.
            let opened = seededValues[field.key] ?? values[field.key] ?? ""
            let offered = TUIWizards.choiceOptions(wizardID: wizard.id, fieldKey: field.key, options: options, values: values)
            let choices = opened.isEmpty || offered.contains(opened) ? offered : [opened] + offered
            Picker(field.label, selection: binding) {
                ForEach(choices, id: \.self) { Text($0).tag($0) }
            }
        case .bool, .flagOnly:
            Toggle(field.label, isOn: Binding(
                get: { (values[field.key] ?? "") == "yes" },
                set: { values[field.key] = $0 ? "yes" : "no" }
            ))
        }
    }

    private var reviewBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Review").font(.subheadline.weight(.semibold))
            Text(wizard.interactiveOnly
                 ? "This subcommand is an interactive terminal wizard (it takes no flags). Copy it and run it in your terminal:"
                 : "These commands will run in order. Processing stops if a command fails:")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(displayCommand)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 8))
            if replacesConnectorRoster {
                Label(
                    "This command replaces the active connector roster. Use normal Setup to add a connector without removing its peers.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(Cisco.red)
            }
            KeyValueGrid(pairs: visibleFields.compactMap { field in
                let value = values[field.key] ?? ""
                guard !value.isEmpty else { return nil }
                if case .secure = field.kind { return (field.label, "••••••") }
                return (field.label, value)
            })
            Spacer()
            HStack {
                DocsHelpButton(DocsLinks.wizard(wizard.id, values: values))
                if !wizard.interactiveOnly {
                    Button("Back") { phase = .form }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                if wizard.interactiveOnly {
                    Button("Copy Command") {
                        let command = buildCommands(maskSecrets: false).first ?? wizard.baseArgs
                        copyToPasteboard((["defenseclaw"] + command).joined(separator: " "))
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Cisco.blue)
                } else {
                    if replacesConnectorRoster {
                        Button("Replace Connectors", role: .destructive) {
                            confirmConnectorReplacement = true
                        }
                        .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Apply") { apply() }
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                            .tint(Cisco.blue)
                    }
                }
            }
        }
    }

    private var runBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if phase == .running {
                    ProgressView().controlSize(.small)
                    Text(runningStep).font(.subheadline)
                } else if exitCode == 0 {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Cisco.green)
                    Text("Applied successfully").font(.subheadline.weight(.semibold))
                } else {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Cisco.red)
                    Text("Failed (exit \(exitCode ?? -1))").font(.subheadline.weight(.semibold))
                }
            }
            ScrollView {
                Text(displayedOutput.isEmpty ? "…" : displayedOutput)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 8))
            Spacer()
            HStack {
                DocsHelpButton(DocsLinks.wizard(wizard.id, values: values))
                Spacer()
                Button(phase == .done ? "Close" : "Dismiss") {
                    dismiss()
                    if exitCode == 0 { appState.reloadConfig() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func apply() {
        phase = .running
        output = ""
        if let validationMessage {
            output = "Setup blocked: \(validationMessage)"
            exitCode = 1
            phase = .done
            return
        }
        Task {
            let commands = cliCommands
            guard !commands.isEmpty else {
                output = "Nothing to apply."
                exitCode = 0
                phase = .done
                return
            }
            var finalCode: Int32 = 0
            for (index, arguments) in commands.enumerated() {
                if commands.count > 1 {
                    output += "$ defenseclaw \(arguments.joined(separator: " "))\n"
                }
                let secret = index == 0 ? wizard.secretInputField.flatMap { key in
                    visibleFields.contains(where: { $0.key == key }) ? values[key] : nil
                } : nil
                let runID = UUID()
                activeRunID = runID
                let stepTitle: String
                if wizard.id == "sandbox" {
                    if arguments == ["sandbox", "doctor"] {
                        stepTitle = "Check sandbox readiness"
                    } else if arguments.prefix(3) == ["sandbox", "image", "build"] {
                        stepTitle = "Build agent images"
                    } else {
                        stepTitle = "Set up OpenShell"
                    }
                } else {
                    stepTitle = wizard.title
                }
                runningStep = "Step \(index + 1) of \(commands.count): \(stepTitle)"
                let result = await appState.runCommand(
                    runID: runID,
                    title: stepTitle,
                    binary: "defenseclaw",
                    arguments: arguments,
                    standardInput: secret,
                    environment: index == 0 ? commandEnvironment : [:],
                    mutation: arguments != ["sandbox", "doctor"],
                    category: "setup",
                    origin: "Setup",
                    refreshOnSuccess: true
                )
                let recordedOutput = appState.activity.entries.first(where: { $0.id == runID })?.output
                output += recordedOutput ?? result.output
                if !output.hasSuffix("\n") { output += "\n" }
                activeRunID = nil
                finalCode = result.exitCode
                if !result.succeeded {
                    // Cancellation or truncated output cannot report success,
                    // even when the direct process happened to exit zero.
                    if finalCode == 0 { finalCode = 1 }
                    break
                }
            }
            exitCode = finalCode
            phase = .done
        }
    }

}

// MARK: - Config editor

/// Sectioned typed config editor (TUI Setup config sections parity): a
/// section list, kind-aware field controls with validation, a diff-review
/// save sheet with masked secrets, and a queued-gateway-restart banner.
/// Writes go through the installed runtime's apply_config_field (see applyScript).
struct ConfigEditorView: View {
    @Environment(AppState.self) private var appState
    @State private var selectedSection: String? = "General"
    @State private var original: [String: String] = [:]
    @State private var edited: [String: String] = [:]
    /// Draft keys another writer changed on disk while the draft was open
    /// (GAP-0342).
    @State private var diskChangedKeys: Set<String> = []
    @State private var showDiff = false
    @State private var status: String?
    @State private var statusOK = true
    @State private var dismissedRestart: UUID?
    @State private var saving = false
    /// Sections dumped from the installed runtime's own catalog — new
    /// runtime features appear here on upgrade with no Mac code changes.
    @State private var dynamicSections: [ConfigEditorSection]?
    @State private var uncatalogued: ConfigEditorSection?
    @State private var catalogSource = "loading…"
    @State private var fieldSearch = ""
    /// Password rows that hold a value on disk (never the value itself), and
    /// the ones the operator asked to clear on the next save.
    @State private var storedSecrets: Set<String> = []
    @State private var clearedSecrets: Set<String> = []

    private var sections: [ConfigEditorSection] {
        var all = dynamicSections
            ?? ConfigEditorCatalog.sections(
                activeConnectors: appState.activeConnectorNames, config: appState.config.raw,
                runtimeVersion: appState.installedRuntimeVersion
            )
        if let uncatalogued { all.append(uncatalogued) }
        return all
    }

    /// Fields matching the cross-section search, with their section names.
    private var searchMatches: [(section: String, field: ConfigEditorField)] {
        let query = fieldSearch.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        return sections.flatMap { section in
            section.fields.filter { field in
                field.interactive &&
                "\(field.label) \(field.key) \(field.hint)".localizedCaseInsensitiveContains(query)
            }.map { (section.name, $0) }
        }
    }

    private var currentSection: ConfigEditorSection? {
        sections.first { $0.name == selectedSection }
    }

    /// Every changed key across all sections, in catalog order.
    private var diffEntries: [ConfigDiffEntry] {
        sections.flatMap(\.fields).compactMap { field in
            // A stored inline secret cleared on purpose: saved as "" (the
            // TUI's ctrl+u on a password row).
            if field.kind == .password, (edited[field.key] ?? "").isEmpty, clearedSecrets.contains(field.key) {
                return ConfigDiffEntry(key: field.key, before: "", after: "", secret: true, clearsSecret: true)
            }
            guard field.interactive, let after = edited[field.key],
                  after != (original[field.key] ?? "") else { return nil }
            return ConfigDiffEntry(
                key: field.key,
                before: original[field.key] ?? "",
                after: after,
                secret: field.secret,
                diskChanged: diskChangedKeys.contains(field.key)
            )
        }
    }

    /// First validation error among the changed fields (blocks Review & Save).
    private var firstValidationError: String? {
        for field in sections.flatMap(\.fields) where field.interactive {
            guard let value = edited[field.key], value != (original[field.key] ?? "") else { continue }
            let result = ConfigFieldValidation.validate(field, value: value)
            if result.isError { return "\(field.label): \(result.message)" }
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let pending = appState.configRestartPending, pending != dismissedRestart {
                HStack(spacing: 8) {
                    Label("Config saved — restart queued. Changes take effect after the gateway restarts.",
                          systemImage: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(Cisco.orange)
                    Button("Restart Gateway Now") { restartGateway() }
                        .controlSize(.small)
                        .disabled(!appState.installationMutationsAllowed)
                    Button("Dismiss") { dismissedRestart = pending }
                        .controlSize(.small)
                        .buttonStyle(.borderless)
                    DocsLearnMoreLink(.restartRequired)
                        .font(.caption)
                    Spacer()
                }
                .padding(8)
                .background(Cisco.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search all settings (label, key, or hint)", text: $fieldSearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 380)
                if !fieldSearch.isEmpty {
                    Button("Clear") { fieldSearch = "" }
                        .controlSize(.small)
                }
                Spacer()
                Text(catalogSource)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Button {
                    loadCatalog()
                } label: {
                    Label("Reload Catalog", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("Re-dump the section catalog from the installed runtime")
            }
            if fieldSearch.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    List(sections, selection: $selectedSection) { section in
                        HStack {
                            Text(section.name)
                            Spacer()
                            if sectionHasEdits(section) {
                                Circle().fill(Cisco.orange).frame(width: 6, height: 6)
                            }
                        }
                        .tag(section.name)
                    }
                    .listStyle(.sidebar)
                    .frame(width: 190)
                    Divider()
                    sectionForm
                }
                // Embedded in the Setup tab's ScrollView, so the sidebar List
                // needs an explicit height or it collapses to zero.
                .frame(height: 520)
            } else {
                // Cross-section search results as a flat list.
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if searchMatches.isEmpty {
                            Text("No settings match “\(fieldSearch)”.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 12)
                        }
                        ForEach(Array(searchMatches.enumerated()), id: \.offset) { _, match in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(match.section)
                                    .font(.caption2)
                                    .foregroundStyle(Cisco.blue)
                                    .frame(width: 130, alignment: .leading)
                                    .lineLimit(1)
                                fieldRow(match.field)
                            }
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(height: 520)
            }
            HStack {
                if let error = firstValidationError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(Cisco.red)
                } else if let status {
                    Label(status, systemImage: statusOK ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(statusOK ? Cisco.green : Cisco.red)
                }
                if !diskChangedKeys.isEmpty {
                    Label("config.yaml changed on disk; Review marks the saved values this draft replaces",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(Cisco.orange)
                }
                Spacer()
                Button("Revert") { edited = [:]; clearedSecrets = []; diskChangedKeys = []; status = nil }
                    .disabled(diffEntries.isEmpty)
                Button("Review \(diffEntries.count) Change\(diffEntries.count == 1 ? "" : "s")…") {
                    showDiff = true
                }
                .buttonStyle(.borderedProminent)
                .tint(Cisco.blue)
                .disabled(
                    !appState.installationMutationsAllowed
                        || diffEntries.isEmpty
                        || firstValidationError != nil
                        || saving
                )
                .help("Review the pending config changes before saving (writes config.yaml via the DefenseClaw runtime)")
            }
        }
        .task { loadCatalog() }
        .onReceive(NotificationCenter.default.publisher(for: .dcRefreshPanel)) { _ in
            loadCatalog()
        }
        // The config changed on disk under the open editor (the pulse's
        // reload): rebase the draft onto the new generation.
        .onChange(of: appState.configDiskGeneration) { _, _ in loadCatalog() }
        .sheet(isPresented: $showDiff) {
            ConfigDiffSheet(entries: diffEntries, saving: saving, queuesRestart: saveQueuesRestart) { save in
                if save { applyChanges() } else { showDiff = false }
            }
        }
    }

    @ViewBuilder
    private var sectionForm: some View {
        if let section = currentSection {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(section.summary).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    // One section shows at a time; the panel's help button
                    // covers the editor, so a section gets an inline link.
                    DocsLearnMoreLink(DocsLinks.configSection(section.name))
                        .font(.caption)
                }
                if !section.help.isEmpty {
                    Text(section.help).font(.caption2).foregroundStyle(.tertiary)
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(section.fields.enumerated()), id: \.element.id) { index, field in
                            // A run of read-only rows with one reason says it once.
                            fieldRow(field, repeatsHint: index > 0 && section.fields[index - 1].kind == .header
                                     && section.fields[index - 1].hint == field.hint)
                        }
                    }
                    .padding(.trailing, 8)
                }
            }
            .padding(.leading, 12)
        } else {
            DCEmptyState(title: "Select a section", message: "", systemImage: "slider.horizontal.3")
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: ConfigEditorField, repeatsHint: Bool = false) -> some View {
        if field.kind == .header {
            HStack {
                Text(field.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Cisco.blue)
                if !headerDisplayValue(field).isEmpty {
                    Text(headerDisplayValue(field))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.top, 6)
            .help(field.hint)
            // A read-only row says why (an administrator's lock names the
            // policy; an unmodelled key says where to edit it) — the TUI's
            // focused-row hint.
            if !field.key.isEmpty, !field.hint.isEmpty, !repeatsHint {
                Text(field.hint)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(field.label)
                    .font(.callout)
                    .frame(width: 210, alignment: .leading)
                    .help(field.key)
                fieldControl(field)
                    .disabled(!appState.installationMutationsAllowed)
                Spacer(minLength: 0)
            }
            .help(field.hint)
            let value = currentValue(field.key)
            let validation = ConfigFieldValidation.validate(field, value: value)
            if !validation.severity.isEmpty, value != (original[field.key] ?? "") {
                Text(validation.message)
                    .font(.caption2)
                    .foregroundStyle(validation.isError ? Cisco.red : Cisco.orange)
                    .padding(.leading, 220)
            }
        }
    }

    @ViewBuilder
    private func fieldControl(_ field: ConfigEditorField) -> some View {
        switch field.kind {
        case .bool:
            Toggle("", isOn: Binding(
                get: { currentValue(field.key) == "true" },
                set: { edited[field.key] = $0 ? "true" : "false" }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        case .choice:
            Picker("", selection: Binding(
                get: { currentValue(field.key) },
                set: { edited[field.key] = $0 }
            )) {
                ForEach(field.options, id: \.self) { option in
                    Text(option.isEmpty ? "(inherit)" : option).tag(option)
                }
                // Keep an off-catalog current value selectable rather than
                // silently coercing it.
                if !field.options.contains(currentValue(field.key)) {
                    Text(currentValue(field.key).isEmpty ? "(unset)" : currentValue(field.key))
                        .tag(currentValue(field.key))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 260, alignment: .leading)
        case .password:
            let clearing = clearedSecrets.contains(field.key) && (edited[field.key] ?? "").isEmpty
            SecureField(clearing ? "(will be cleared)" : (storedSecrets.contains(field.key) ? "(stored — unchanged)" : "(not set)"),
                        text: Binding(
                            get: { edited[field.key] ?? "" },
                            set: { edited[field.key] = $0 }
                        ))
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 260)
            .help("Value is write-only here; the stored secret is never displayed.")
            // apply_config_field writes "" for a cleared row, which removes
            // the inline value; the env var named beside it then applies.
            if storedSecrets.contains(field.key) {
                Button(clearing ? "Keep" : "Clear") {
                    if clearing {
                        clearedSecrets.remove(field.key)
                    } else {
                        edited[field.key] = nil
                        clearedSecrets.insert(field.key)
                    }
                }
                .controlSize(.small)
                .help(clearing ? "Keep the stored value" : "Remove the stored inline value on the next save")
            }
        default:
            TextField("", text: Binding(
                get: { currentValue(field.key) },
                set: { edited[field.key] = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.callout.monospaced())
            .frame(maxWidth: 320)
        }
    }

    // MARK: Data plumbing

    private func currentValue(_ key: String) -> String {
        edited[key] ?? original[key] ?? ""
    }

    private func headerDisplayValue(_ field: ConfigEditorField) -> String {
        if !field.headerValue.isEmpty { return field.headerValue }
        guard !field.key.isEmpty else { return "" }
        let value = original[field.key] ?? ""
        return value.isEmpty ? "(unset)" : value
    }

    private func sectionHasEdits(_ section: ConfigEditorSection) -> Bool {
        section.fields.contains { field in
            if field.kind == .password, clearedSecrets.contains(field.key) { return true }
            guard field.interactive, let after = edited[field.key] else { return false }
            return after != (original[field.key] ?? "")
        }
    }

    /// Load the section catalog + on-disk values. Prefers the runtime's own
    /// catalog (self-updating on runtime upgrades); falls back to the static
    /// built-in port. Secrets stay out of `original` (write-only fields) so
    /// they can never echo into the UI. Keys in config.yaml that neither
    /// catalog describes land in the "Other (uncatalogued)" section.
    private func loadCatalog() {
        Task {
            let installationGeneration = appState.installationGeneration
            let context = appState.installationContext
            let cli = appState.cli
            let cfg = await appState.configStore.reload()
            guard installationGeneration == appState.installationGeneration else { return }
            var values: [String: String] = [:]
            var stored: Set<String> = []
            var active: [ConfigEditorSection]
            let freshDynamicSections: [ConfigEditorSection]?
            let freshCatalogSource: String
            if let dynamic = await DynamicConfigCatalog.load(
                using: cli,
                context: context
            ) {
                guard installationGeneration == appState.installationGeneration else { return }
                freshDynamicSections = dynamic.sections
                values = dynamic.values
                stored = dynamic.storedSecrets
                active = dynamic.sections
                let version = appState.installedRuntimeVersion.map { " \($0)" } ?? ""
                freshCatalogSource = "runtime catalog\(version) · \(dynamic.sections.count) sections"
            } else {
                guard installationGeneration == appState.installationGeneration else { return }
                freshDynamicSections = nil
                active = ConfigEditorCatalog.sections(
                    activeConnectors: appState.activeConnectorNames, config: appState.config.raw,
                    runtimeVersion: appState.installedRuntimeVersion
                )
                freshCatalogSource = "built-in catalog (runtime dump unavailable)"
                for field in active.flatMap(\.fields) where !field.key.isEmpty {
                    if field.kind == .password {
                        // Only whether a value is stored; never the value.
                        if cfg.raw.catalogValue(field.key)?.string != nil { stored.insert(field.key) }
                        continue
                    }
                    // A sandbox key is read from the block this file's
                    // config_version keeps it in, whichever name the
                    // catalog gives it.
                    values[field.key] = Self.displayValue(cfg.raw.catalogValue(field.key))
                }
            }
            let known = Set(active.flatMap(\.fields).map(\.key).filter { !$0.isEmpty })
            let freshUncatalogued: ConfigEditorSection?
            if let extra = DynamicConfigCatalog.uncataloguedSection(raw: cfg.raw, knownKeys: known) {
                freshUncatalogued = extra.section
                values.merge(extra.values) { current, _ in current }
            } else {
                freshUncatalogued = nil
            }
            guard installationGeneration == appState.installationGeneration else { return }
            dynamicSections = freshDynamicSections
            catalogSource = freshCatalogSource
            uncatalogued = freshUncatalogued
            // An open draft survives a reload (setup.py _rebase_config_draft):
            // edits still differing from disk are kept, with the fresh value
            // as their "before"; keys another writer changed are marked.
            let rebased = ConfigDraftRebase.rebase(
                original: original, edited: edited, diskChanged: diskChangedKeys, fresh: values
            )
            original = values
            edited = rebased.edited
            diskChangedKeys = rebased.diskChanged
            storedSecrets = stored
            clearedSecrets.formIntersection(stored)
            if !edited.isEmpty, status != nil { status = nil }
        }
    }

    /// config_diff.py save_label: a restart is offered only when a changed
    /// key is one the gateway reads once at start (Secure Client always).
    private var saveQueuesRestart: Bool {
        OperatorAssetLists.read(raw: appState.config.raw).secureClient
            || !ConfigRestartPolicy.restartRequired(diffEntries.map(\.key)).isEmpty
    }

    /// YAML node → editor display string (lists join with ", ", TUI _value()).
    private static func displayValue(_ node: YAMLNode?) -> String {
        switch node {
        case .scalar(let s): return s
        case .sequence(let items):
            return items.compactMap(\.string).joined(separator: ", ")
        default: return ""
        }
    }

    // The save itself is ConfigEditorSave.script (ConfigEditorDefinitions):
    // the TUI's _save_setup_config run in the runtime's interpreter.

    private var runtimePython: String {
        appState.installationContext.runtimePythonURL.path
    }

    private func applyChanges() {
        let entries = diffEntries
        guard !entries.isEmpty else { return }
        guard FileManager.default.isExecutableFile(atPath: runtimePython) else {
            showDiff = false
            status = "DefenseClaw runtime not found at \(appState.installationContext.venvURL.path) — cannot write config."
            statusOK = false
            return
        }
        saving = true
        let generation = appState.installationGeneration
        let queuesRestart = saveQueuesRestart
        let secureClient = OperatorAssetLists.read(raw: appState.config.raw).secureClient
        let payload = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0.after) })
        guard let stdin = ConfigEditorSave.payload(payload) else {
            saving = false
            showDiff = false
            status = "Could not encode the pending changes."
            statusOK = false
            return
        }
        Task {
            let result = await appState.runCommand(
                title: "Save \(entries.count) config change\(entries.count == 1 ? "" : "s")",
                binary: runtimePython,
                arguments: ["-c", ConfigEditorSave.script],
                standardInput: stdin,
                category: "setup",
                origin: "Config editor",
                successEffects: ["config.yaml updated through the runtime's config writer"],
                refreshOnSuccess: true
            )
            saving = false
            showDiff = false
            guard generation == appState.installationGeneration else { return }
            if result.succeeded {
                // The runtime names the saved keys the gateway reads only at
                // start (WriteResult.restart_required); the app's own list
                // decides only when it did not answer.
                let outcome = ConfigEditorSave.outcome(from: result.output)
                let restart = ConfigEditorSave.queuesRestart(
                    outcome: outcome, secureClient: secureClient, predicted: queuesRestart
                )
                status = "Saved \(entries.count) change\(entries.count == 1 ? "" : "s")"
                    + (restart || appState.configRestartPending != nil
                        ? ". Gateway restart pending." : ". The gateway applies them without a restart.")
                    + (outcome?.auditRecorded == false ? " The audit event was not recorded (is the gateway running?)." : "")
                statusOK = true
                if restart { appState.configRestartPending = UUID() }
                clearedSecrets = []
                appState.reloadConfig()
                loadCatalog()
            } else if let refusal = ConfigEditorSave.refusal(from: result.output) {
                // Refused before anything was applied: a key this runtime
                // does not model, or a config.yaml that no longer parses.
                status = "Config \(refusal). No changes were written."
                statusOK = false
            } else {
                // cfg.save() runs after all applies, so a failure means
                // nothing was written.
                status = "Save failed — no changes were written. \(result.output.suffix(160))"
                statusOK = false
            }
        }
    }

    private func restartGateway() {
        Task {
            _ = await appState.runCommand(
                title: "Restart gateway",
                binary: "defenseclaw-gateway",
                arguments: ["restart"],
                category: "daemon",
                origin: "Config editor",
                successEffects: ["Gateway restarted with the saved config"],
                refreshOnSuccess: true
            )
        }
    }
}

/// The TUI's "Review Config Changes" modal: every pending key with
/// before/after (secrets masked), Cancel / Save and queue restart.
private struct ConfigDiffSheet: View {
    let entries: [ConfigDiffEntry]
    let saving: Bool
    /// A changed key the gateway reads once at start (or a Secure Client
    /// host): the save queues a restart.
    var queuesRestart = true
    let onDecision: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review Config Changes").font(.headline)
            if entries.isEmpty {
                Text("No pending changes.").font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(entries) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text((entry.secret ? "\(entry.key) (masked)" : entry.key)
                                     + (entry.diskChanged ? "  (changed on disk; saving replaces it)" : ""))
                                    .font(.caption.weight(.semibold).monospaced())
                                    .foregroundStyle(entry.diskChanged ? Cisco.orange : .primary)
                                Text("before: \(entry.secret ? "••••••" : displayTruncated(entry.before))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                Text("after:  \(entry.clearsSecret ? "(cleared)" : (entry.secret ? "••••••" : displayTruncated(entry.after)))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(Cisco.green)
                            }
                        }
                    }
                }
                .frame(minHeight: 120, maxHeight: 320)
            }
            HStack {
                Spacer()
                Button("Cancel") { onDecision(false) }
                    .keyboardShortcut(.cancelAction)
                Button(saving ? "Saving…" : (queuesRestart ? "Save and queue restart" : "Save")) { onDecision(true) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Cisco.green)
                    .disabled(entries.isEmpty || saving)
            }
        }
        .padding(16)
        .frame(width: 560)
    }

    private func displayTruncated(_ value: String) -> String {
        let display = value.isEmpty ? "(empty)" : value
        return display.count <= 72 ? display : String(display.prefix(71)) + "…"
    }
}
