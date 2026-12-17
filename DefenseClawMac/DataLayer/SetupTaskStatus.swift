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

// The Setup centre's Status column: a port of tui/panels/setup_catalog.py
// task_status (✓ set up, ! needs attention, ○ not set up, – n/a, with a short
// state such as "on · observe" or "2 missing") and of the readiness checks a
// task owns (tui/services/setup_state.py build_readiness_checks). Pure: it
// rates config.yaml plus what three read-only probes report, so it is
// unit-tested without the app.
//
// The runtime rates its loaded Config; this file reads config.yaml, so each
// key applies the loader default the runtime would (config.py).

import Foundation

/// setup_catalog.TaskStatus: one task's Status cell.
struct SetupTaskStatus: Equatable {
    enum State: String {
        case ok, attention, off, notApplicable
    }

    var state: State
    /// A short state such as `on · observe`; empty takes the state's default.
    var text: String = ""

    /// setup_catalog.TASK_GLYPHS.
    var glyph: String {
        switch state {
        case .ok: "✓"
        case .attention: "!"
        case .off: "○"
        case .notApplicable: "–"
        }
    }

    /// "✓ on · observe", "○ not set up".
    var label: String {
        let fallback: String = switch state {
        case .ok: "set up"
        case .attention: "needs attention"
        case .off: "not set up"
        case .notApplicable: "n/a"
        }
        return "\(glyph) \(text.isEmpty ? fallback : text)"
    }
}

/// A readiness check that needs attention (setup_state.ReadinessCheck), with
/// the command that fixes it when there is one.
struct SetupReadinessProblem: Equatable {
    var title: String
    var detail: String
    var fix: String = ""
}

enum SetupTaskCatalog {
    /// `keys list --json`, reduced to what the Status column reads.
    struct Credential: Equatable {
        let name: String
        let requirement: String
        let configured: Bool
    }

    struct Credentials: Equatable {
        var rows = 0
        var missingRequired: [String] = []
        var entries: [Credential] = []
        var error = ""
    }

    /// One row of `setup observability list --json` (the canonical plan).
    struct Destination: Equatable {
        var name = ""
        var kind = ""
        var preset = ""
        var enabled = false
        /// Added by the compiler (the built-in local store), not the operator.
        var generated = false
        var redaction = ""
    }

    struct Inputs {
        var raw: YAMLNode
        /// The active connector set as the app resolves it (Config
        /// .active_connectors()); nil reads config.yaml's roster directly.
        var activeConnectors: [String]? = nil
        /// Whether the gateway's REST API answered; nil when not probed.
        var gatewayReachable: Bool? = nil
        /// nil until `keys list --json` has answered.
        var credentials: Credentials? = nil
        /// nil until `setup observability list --json` has answered: the
        /// tasks that depend on the plan then have no status.
        var destinations: [Destination]? = nil
        var failingExports: Set<String> = []
        var restartPending = false
    }

    // MARK: Config readers (setup_catalog._text / _flag / _items)

    private static func text(_ raw: YAMLNode, _ path: String) -> String {
        guard let node = raw[path] else { return "" }
        if case .sequence(let items) = node {
            return items.compactMap(\.string).joined(separator: ",")
        }
        return node.string?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    private static func flag(_ node: YAMLNode?, default fallback: Bool = false) -> Bool {
        guard let value = node?.string?.trimmingCharacters(in: .whitespaces).lowercased(), !value.isEmpty else { return fallback }
        return ["1", "true", "yes", "on"].contains(value)
    }

    private static func items(_ node: YAMLNode?) -> [YAMLNode] {
        switch node {
        case .sequence(let items)?: items
        case .mapping(let map)?: map.keys.sorted().compactMap { map[$0] }
        default: []
        }
    }

    private static func plural(_ count: Int, _ noun: String) -> String {
        count == 1 ? "\(count) \(noun)" : "\(count) \(noun)s"
    }

    private static func short(_ value: String, width: Int = 20) -> String {
        value.count <= width ? value : String(value.prefix(width - 1)) + "…"
    }

    private static func connectors(_ inputs: Inputs) -> [String] {
        inputs.activeConnectors?.map(TUIWizards.normalizedConnector).filter { !$0.isEmpty }
            ?? TUIWizards.activeConnectorNames(inputs.raw)
    }

    /// setup.py connector_turned_off: an explicit
    /// guardrail.connectors.<name>.enabled: false.
    private static func turnedOff(_ raw: YAMLNode, _ name: String) -> Bool {
        let roster = raw["guardrail.connectors"]?.mapping ?? [:]
        guard let entry = roster.first(where: { TUIWizards.normalizedConnector($0.key) == name })?.value,
              let enabled = entry["enabled"]?.bool else { return false }
        return !enabled
    }

    /// A restart in flight cannot acknowledge a later save or a different installation.
    static func clearsRestart(pending: UUID?, startedWith: UUID?, succeeded: Bool, binary: String, arguments: [String]) -> Bool {
        pending != nil && pending == startedWith && succeeded
            && binary == "defenseclaw-gateway" && arguments == ["restart"]
    }

    // MARK: Readiness (setup_state.build_readiness_checks)

    /// overview_state._HOOK_ENFORCED_CONNECTORS: every connector but the
    /// proxy-backed ones.
    private static let proxyConnectors: Set<String> = ["openclaw", "zeptoclaw"]
    /// setup_state._REGIONAL_BLOCK.
    private static let regionalBlocks = ["bedrock": "bedrock", "vertex_ai": "vertex", "azure": "azure"]

    /// The readiness checks that need attention, as far as config.yaml and
    /// the probes decide them: Connector, Gateway / API Health, Guardrail,
    /// Required Credentials, LLM Config, Regional Provider and Scanner
    /// Availability, plus live export failures, registry requirements and
    /// the app session's queued config restart.
    static func readinessProblems(_ inputs: Inputs) -> [SetupReadinessProblem] {
        let raw = inputs.raw
        var problems: [SetupReadinessProblem] = []
        let active = connectors(inputs)
        if active.isEmpty {
            problems.append(.init(
                title: "Connector",
                detail: "No agent is protected yet — Protect an agent, or run defenseclaw setup <connector>."
            ))
        }
        if inputs.gatewayReachable == false {
            problems.append(.init(title: "Gateway / API Health", detail: "Gateway health endpoint is offline.",
                                  fix: "defenseclaw-gateway start"))
        }
        if !flag(raw["guardrail.enabled"]) {
            problems.append(.init(title: "Guardrail", detail: "Guardrail is disabled or config is unavailable.",
                                  fix: "defenseclaw setup guardrail --non-interactive"))
        }
        if let missing = inputs.credentials?.missingRequired, !missing.isEmpty {
            problems.append(.init(title: "Required Credentials", detail: "\(plural(missing.count, "required credential")) missing. Expand Credential status to see which keys to set.",
                                  fix: "defenseclaw keys fill-missing"))
        }
        let provider = text(raw, "llm.provider")
        let model = text(raw, "llm.model")
        let instance = text(raw, "llm.instance_name")
        let judgeOn = flag(raw["guardrail.judge.enabled"])
        let hookOnly = !active.isEmpty && active.allSatisfy { !proxyConnectors.contains($0) }
        if !(provider.isEmpty || (model.isEmpty && instance.isEmpty)) || (!judgeOn && hookOnly) {
            // Complete, or a rules-only install: hook enforcement needs no
            // LLM while the judge is off.
        } else {
            problems.append(.init(title: "LLM Config", detail: "Unified llm.provider/model is incomplete.",
                                  fix: "defenseclaw setup llm"))
        }
        if let block = regionalBlocks[provider] {
            let region = text(raw, "llm.\(block).region").isEmpty ? text(raw, "llm.region") : text(raw, "llm.\(block).region")
            let endpoint = text(raw, "llm.azure.endpoint")
            if region.isEmpty, !(provider == "azure" && !endpoint.isEmpty) {
                problems.append(.init(
                    title: "Regional Provider",
                    detail: "\(provider) selected but no \(provider == "azure" ? "endpoint" : "region") configured.",
                    fix: "defenseclaw setup llm"
                ))
            }
        }
        // The loader defaults scanners.codeguard to <data_dir>/codeguard-rules,
        // so only a config.yaml that empties the key has no scanner config.
        if raw["scanners.codeguard"] != nil, text(raw, "scanners.codeguard").isEmpty {
            problems.append(.init(title: "Scanner Availability", detail: "Scanner binaries are not configured.",
                                  fix: "defenseclaw doctor --fix --dry-run"))
        }
        let failing = (inputs.destinations ?? []).filter {
            $0.enabled && !$0.generated && !$0.name.isEmpty && inputs.failingExports.contains($0.name)
        }
        if inputs.gatewayReachable == true, !failing.isEmpty {
            problems.append(.init(title: "Telemetry",
                detail: "\(plural(failing.count, "export")) failing. Test the affected destinations in Observability. The local audit log stays on."))
        }
        if flag(raw["asset_policy.enabled"]) {
            let missing = ["skill", "mcp", "plugin"].filter {
                flag(raw["asset_policy.\($0).registry_required"]) && items(raw["asset_policy.\($0).registry"]).isEmpty
            }
            if !missing.isEmpty {
                problems.append(.init(title: "Registry / Asset Policy",
                    detail: "Registry entries required for \(missing.joined(separator: ", ")). Sync the registries and review entries for promotion.",
                    fix: "defenseclaw registry sync --all"))
            }
        }
        if inputs.restartPending {
            problems.append(.init(title: "Restart Pending",
                detail: "Saved settings take effect after a gateway restart. Use Gateway → Restart Gateway when ready."))
        }
        return problems
    }

    /// setup_catalog._READINESS_OWNERS: which task owns each check.
    private static let readinessOwners: [String: [String]] = [
        "Telemetry": ["observability"],
        "Registry / Asset Policy": ["registries"],
        "Restart Pending": ["gateway"],
        "Connector": ["connector"],
        "Gateway / API Health": ["gateway"],
        "Guardrail": ["guardrail"],
        "Required Credentials": ["credentials"],
        "LLM Config": ["llm"],
        "Regional Provider": ["llm"],
        "Scanner Availability": ["skill-scanner", "mcp-scanner"],
    ]

    /// setup_catalog.task_problems (owned checks): what the task's own
    /// status reports, each with the command that fixes it.
    static func problems(for wizardID: String, _ inputs: Inputs) -> [SetupReadinessProblem] {
        readinessProblems(inputs).filter { readinessOwners[$0.title]?.contains(wizardID) == true }
    }

    // MARK: Status (setup_catalog.task_status)

    /// setup_state.guardrail_mode_overrides: the mode the active connectors
    /// run in, and how many differ from it ("action, 1 observe").
    static func guardrailModeText(_ inputs: Inputs) -> String {
        let raw = inputs.raw
        let globalMode = text(raw, "guardrail.mode").nonEmpty ?? "observe"
        var own: [String: String] = [:]
        var disabled: Set<String> = []
        for (name, entry) in raw["guardrail.connectors"]?.mapping ?? [:] {
            let key = TUIWizards.normalizedConnector(name)
            own[key] = entry["mode"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
            if entry["enabled"]?.bool == false { disabled.insert(key) }
        }
        let modes = connectors(inputs).sorted().filter { !disabled.contains($0) }.map { own[$0]?.nonEmpty ?? globalMode }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for mode in modes {
            if counts[mode] == nil { order.append(mode) }
            counts[mode, default: 0] += 1
        }
        guard counts.count > 1 else { return order.first ?? globalMode }
        // The global mode when some connector runs it, else the most common
        // (the first of equals, as Python's max).
        var headline = globalMode
        if counts[globalMode] == nil {
            headline = order.reduce(order[0]) { counts[$1]! > counts[$0]! ? $1 : $0 }
        }
        return headline + order.filter { $0 != headline }.map { ", \(counts[$0]!) \($0)" }.joined()
    }

    /// setup_catalog._fail_mode_text for a per-user install: what the active
    /// connectors' hooks do when the guardrail can't answer — the
    /// connector's saved hook_fail_mode, else the global one, else its rule
    /// pack's tier (strict closes, default and permissive open; config.py
    /// hook_fail_mode_resolution). nil where config.yaml alone cannot say:
    /// a managed deployment, or a custom pack whose manifest sets the tier.
    static func failModeText(_ inputs: Inputs) -> String? {
        let raw = inputs.raw
        let deployment = text(raw, "deployment_mode").lowercased()
        guard !deployment.hasPrefix("managed") else { return nil }
        func normalized(_ value: String) -> String { value.lowercased() == "open" ? "open" : "closed" }
        let globalSaved = text(raw, "guardrail.hook_fail_mode")
        let roster = raw["guardrail.connectors"]?.mapping ?? [:]
        var modes: [String] = []
        for name in connectors(inputs) where !turnedOff(raw, name) {
            let entry = roster.first { TUIWizards.normalizedConnector($0.key) == name }?.value
            if let own = entry?["hook_fail_mode"]?.string?.trimmingCharacters(in: .whitespaces), !own.isEmpty {
                modes.append(normalized(own))
            } else if !globalSaved.isEmpty {
                modes.append(normalized(globalSaved))
            } else {
                let pack = (entry?["rule_pack"]?.string?.trimmingCharacters(in: .whitespaces)).flatMap(\.nonEmpty)
                    ?? text(raw, "guardrail.rule_pack").nonEmpty ?? "default"
                guard ["default", "strict", "permissive"].contains(pack) else { return nil }
                modes.append(pack == "strict" ? "closed" : "open")
            }
        }
        guard !modes.isEmpty else { return "fail \(globalSaved.isEmpty ? "closed" : normalized(globalSaved))" }
        let open = modes.filter { $0 == "open" }.count
        let lead = open > modes.count - open ? "open" : "closed"
        let rest = lead == "open" ? modes.count - open : open
        return rest > 0 ? "fail \(lead), \(rest) \(lead == "open" ? "closed" : "open")" : "fail \(lead)"
    }

    /// Rate one Setup task, by the Mac wizard's id (the two TUI tasks the app
    /// offers outside the wizard grid are `redaction` and `semantic-routing`).
    /// nil when the task has no status to show: a Mac-only wizard, or a task
    /// rated from the observability plan before the plan has loaded.
    static func status(for wizardID: String, _ inputs: Inputs) -> SetupTaskStatus? {
        let raw = inputs.raw
        let owned = Set(problems(for: wizardID, inputs).map(\.title))
        let guardrailOn = flag(raw["guardrail.enabled"])
        // Enabled destinations the operator added (setup_catalog._destinations).
        let exports = inputs.destinations?.filter { $0.enabled && !$0.generated }
        func hasPreset(_ preset: String) -> Bool { exports?.contains { $0.preset == preset } == true }

        switch wizardID {
        case "connector":
            let names = connectors(inputs)
            if names.isEmpty { return .init(state: owned.isEmpty ? .off : .attention, text: "no agent yet") }
            // A connector turned off is not protected: count only the others.
            let on = names.filter { !turnedOff(raw, $0) }
            let off = names.count - on.count
            if on.isEmpty { return .init(state: .attention, text: "\(plural(off, "agent")) off") }
            let label = on.count == 1 ? on[0] : plural(on.count, "agent")
            return .init(state: .ok, text: off > 0 ? "\(label), \(off) off" : label)
        case "credentials":
            guard let credentials = inputs.credentials else { return .init(state: .off, text: "not checked yet") }
            if !credentials.error.isEmpty { return .init(state: .attention, text: "couldn't list keys") }
            if credentials.rows > 0, !credentials.missingRequired.isEmpty {
                return .init(state: .attention, text: "\(credentials.missingRequired.count) missing")
            }
            return credentials.rows > 0 ? .init(state: .ok, text: "none missing") : .init(state: .off, text: "not checked yet")
        case "llm":
            let provider = text(raw, "llm.provider")
            var model = text(raw, "llm.model")
            let instance = text(raw, "llm.instance_name")
            if !owned.isEmpty {
                return .init(state: .attention, text: !provider.isEmpty && !(model.isEmpty && instance.isEmpty) ? "no region" : "not set")
            }
            if provider.isEmpty, model.isEmpty {
                return .init(state: .off, text: flag(raw["guardrail.judge.enabled"]) ? "not set" : "not needed")
            }
            if !model.isEmpty, !model.contains("/"), !provider.isEmpty { model = "\(provider)/\(model)" }
            return .init(state: .ok, text: short(model.isEmpty ? "\(provider) via \(instance)" : model))
        case "guardrail":
            // The readiness check fails while the guardrail is off.
            guard guardrailOn else { return .init(state: owned.isEmpty ? .off : .attention, text: "off") }
            return .init(state: .ok, text: "on · \(guardrailModeText(inputs))")
        case "guardrail-actions":
            guard guardrailOn else { return .init(state: .off, text: "guardrail off") }
            return .init(state: .ok, text: failModeText(inputs) ?? "on")
        case "skill-scanner", "mcp-scanner":
            if !owned.isEmpty { return .init(state: .attention, text: "not configured") }
            if wizardID == "skill-scanner" {
                // An unset or empty policy is the recommended quiet preset;
                // the LLM judge is on unless config.yaml turns it off.
                let policy = text(raw, "scanners.skill_scanner.policy").nonEmpty ?? "quiet"
                return .init(state: .ok, text: flag(raw["scanners.skill_scanner.use_llm"], default: true) ? "\(policy) · LLM" : policy)
            }
            return .init(state: .ok, text: short("\(text(raw, "scanners.mcp_scanner.analyzers").nonEmpty ?? "auto") analyzers"))
        case "redaction":
            // The default profile is "none": prompts and tool data are
            // exported unredacted, so a green "on" would mislead.
            let profile = text(raw, "observability.defaults.redaction_profile").nonEmpty ?? "none"
            return profile == "none" ? .init(state: .off, text: "unredacted") : .init(state: .ok, text: short("on · \(profile)"))
        case "trusted-paths":
            let added = items(raw["ai_discovery.trusted_binary_prefixes"]).count
            return .init(state: .ok, text: added > 0 ? "defaults + \(added)" : "defaults")
        case "registries":
            if owned.contains("Registry / Asset Policy") { return .init(state: .attention, text: "entries required") }
            let sources = items(raw["registries.sources"]).filter { flag($0["enabled"], default: true) }
            return sources.isEmpty ? .init(state: .off, text: "none added") : .init(state: .ok, text: plural(sources.count, "catalog"))
        case "semantic-routing":
            guard flag(raw["routing.enabled"]) else { return .init(state: .off) }
            return .init(state: .ok, text: "on · \(text(raw, "routing.classifier").nonEmpty ?? "vllm_sr")")
        case "acp-guard":
            guard flag(raw["acp.enabled"]) else { return .init(state: .off) }
            return .init(state: .ok, text: "on · \(text(raw, "acp.mode").nonEmpty ?? "observe")")
        case "sandbox":
            // sandbox.enabled / sandbox.profile (`openshell.*` in a
            // config_version 9 file).
            guard flag(raw.sandboxValue("sandbox.enabled")) else { return .init(state: .off) }
            let profile = raw.sandboxValue("sandbox.profile")?.string?.trimmingCharacters(in: .whitespaces).nonEmpty
            return .init(state: .ok, text: short("on · \(profile ?? "pack default")"))
        case "notification-routing":
            // NotificationsConfig.enabled defaults to on for macOS.
            return flag(raw["notifications.enabled"], default: true) ? .init(state: .ok, text: "on") : .init(state: .off, text: "off")
        case "webhooks":
            let hooks = items(raw["webhooks"]).filter { flag($0["enabled"]) }
            return hooks.isEmpty ? .init(state: .off, text: "none") : .init(state: .ok, text: plural(hooks.count, "webhook"))
        case "observability":
            if owned.contains("Telemetry") { return .init(state: .attention, text: "export failure") }
            guard let exports else { return nil }
            if exports.isEmpty { return .init(state: .off, text: "local only") }
            // The list counts the built-in local store too, so say so.
            let localStore = inputs.destinations?.contains { $0.enabled && $0.generated && $0.kind == "sqlite" } == true
            return .init(state: .ok, text: localStore ? "\(plural(exports.count, "export")) + local" : plural(exports.count, "destination"))
        case "splunk":
            guard let exports else { return nil }
            let splunk = exports.filter { $0.kind == "splunk_hec" || $0.preset.hasPrefix("splunk") }
            return splunk.isEmpty ? .init(state: .off) : .init(state: .ok, text: plural(splunk.count, "destination"))
        case "splunk-dashboards":
            guard exports != nil else { return nil }
            return hasPreset("splunk-o11y") ? .init(state: .notApplicable, text: "on demand") : .init(state: .off, text: "needs Splunk O11y")
        case "local-observability":
            guard exports != nil else { return nil }
            return hasPreset("local-otlp") ? .init(state: .ok, text: "wired up") : .init(state: .off)
        case "gateway":
            if owned.contains("Gateway / API Health") { return .init(state: .attention, text: "not running") }
            if owned.contains("Restart Pending") { return .init(state: .attention, text: "restart pending") }
            // The sidecar API listener, not gateway.host/port (the OpenClaw
            // gateway uplink).
            let host = text(raw, "gateway.api_bind").nonEmpty ?? "127.0.0.1"
            let port = text(raw, "gateway.api_port").nonEmpty ?? TUIWizards.gatewayRuntimeDefaults.apiPort
            return .init(state: .ok, text: short("\(host):\(port)"))
        case "token-rotation":
            return .init(state: .notApplicable, text: "on demand")
        case "custom-providers":
            let instance = text(raw, "llm.instance_name")
            return instance.isEmpty ? .init(state: .off, text: "none") : .init(state: .ok, text: short("using \(instance)"))
        case "ai-discovery":
            guard flag(raw["ai_discovery.enabled"]) else { return .init(state: .off, text: "off") }
            return .init(state: .ok, text: "on · \(text(raw, "ai_discovery.mode").nonEmpty ?? "enhanced")")
        default:
            return nil
        }
    }

    // MARK: Probe output

    /// `keys list --json`: the rows and the required ones that are unset
    /// (setup_state.missing_credential_rows). Names only; the listing carries
    /// no values.
    static func credentials(fromKeysList output: String) -> Credentials? {
        guard let start = output.firstIndex(of: "["),
              let data = String(output[start...]).data(using: .utf8),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return nil }
        let entries = rows.compactMap { row -> Credential? in
            guard let name = (row["env_name"] ?? row["EnvName"]) as? String,
                  name.range(of: #"^[A-Za-z_][A-Za-z0-9_]{0,127}$"#, options: .regularExpression) != nil else { return nil }
            let raw = ((row["requirement"] ?? row["Requirement"]) as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let requirement = ["required", "optional", "not_used"].contains(raw) ? raw : "unknown"
            return Credential(name: name, requirement: requirement,
                              configured: (row["set"] ?? row["Set"]) as? Bool == true)
        }
        guard entries.count == rows.count else { return nil }
        let missing = entries.filter { $0.requirement == "required" && !$0.configured }.map(\.name)
        return Credentials(rows: rows.count, missingRequired: missing, entries: entries)
    }

    /// `setup observability list --json`: the canonical plan's destinations.
    static func destinations(fromObservabilityList output: String) -> [Destination]? {
        guard let start = output.firstIndex(of: "["),
              let data = String(output[start...]).data(using: .utf8),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return nil }
        return rows.map { row in
            Destination(
                name: (row["name"] as? String) ?? "",
                kind: (row["kind"] as? String) ?? "",
                preset: (row["preset"] as? String) ?? "",
                enabled: (row["enabled"] as? Bool) == true,
                generated: (row["generated"] as? Bool) == true,
                redaction: (row["redaction"] as? String) ?? ""
            )
        }
    }
}
