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

// DefenseClaw for macOS — data models mirroring the TUI's service-layer dataclasses.
// Apache-2.0; companion to cisco-ai-defense/defenseclaw.

import CoreFoundation
import Foundation

// MARK: - Severity / state

enum Severity: String, CaseIterable, Codable, Comparable, Identifiable {
    case critical = "CRITICAL"
    case high = "HIGH"
    case medium = "MEDIUM"
    case low = "LOW"
    case info = "INFO"

    var id: String { rawValue }

    private var rank: Int {
        switch self {
        case .critical: 4
        case .high: 3
        case .medium: 2
        case .low: 1
        case .info: 0
        }
    }

    static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rank < rhs.rank }

    /// Mirrors the TUI's _severity_bucket: WARNING folds into MEDIUM;
    /// anything unrecognized (ERROR, ACK, …) is INFO and never alert-counted.
    static func parse(_ raw: String?) -> Severity {
        guard let raw else { return .info }
        let upper = raw.uppercased()
        if upper == "WARNING" { return .medium }
        return Severity(rawValue: upper) ?? .info
    }

    /// The 1.0.x display bucket (tui/panels/alerts.py::_severity_bucket,
    /// tui/services/gateway_log_views.py::_v8_event_type): WARNING folds into
    /// MEDIUM and ERROR is HIGH, so a failed health check never reads INFO.
    /// `parse` keeps the pre-1.x rule for the legacy alert queue, where an
    /// ERROR row was never alert-counted.
    static func parseBucket(_ raw: String?) -> Severity {
        let upper = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return upper == "ERROR" ? .high : parse(upper)
    }
}

/// Runtime state buckets matching the TUI's STATE_STYLES groups.
enum EntityState: String {
    case active, blocked, warn, quarantined, disabled

    static func classify(_ raw: String) -> EntityState {
        switch raw.lowercased() {
        case "active", "running", "enabled", "clean", "pass", "ok", "healthy", "allow", "allowed", "connected":
            return .active
        case "blocked", "error", "rejected", "stopped", "fail", "failed", "failing", "block", "offline":
            return .blocked
        case "warn", "warning", "reconnecting", "starting", "stale", "degraded", "observe", "not configured", "unconfigured", "unavailable":
            return .warn
        case "quarantined":
            return .quarantined
        default:
            return .disabled
        }
    }
}

// MARK: - Gateway /health

struct HealthSnapshot: Sendable {
    var state: String = "offline"
    var uptimeMs: Int = 0
    var lastError: String?
    var subsystems: [Subsystem] = []
    var connectors: [ConnectorHealth] = []
    var version: String?
    var fetchedAt: Date = .distantPast
    /// Runtime-loaded OTel destinations + audit sinks (Overview
    /// OBSERVABILITY DESTINATIONS · RUNTIME box), otel rows first.
    var observabilityRows: [ObservabilityDestinationRow] = []
    /// The SERVICES Telemetry row detail (TUI telemetry_detail()), e.g.
    /// "1 destination: splunk-o11y (99.9% delivered)".
    var telemetryDetail: String = ""
    /// telemetry.details.retention_state / retention_failure — the bounded
    /// audit-store retention controller state the Overview storage line shows
    /// as "controller=…" (v8_status.retention_health_from_gateway). Empty when
    /// the gateway publishes no known state.
    var retentionState: String = ""
    var retentionFailure: String = ""
    /// Enabled export destinations the gateway reports failing or degraded
    /// (overview_state.py::failing_export_destinations).
    var failingExportDestinations: [String] = []
    /// The singular primary "connector" object from /health — drives the
    /// connector-drift and zero-requests notices (distinct from connectors[]).
    var primaryConnector: PrimaryConnectorHealth?

    struct PrimaryConnectorHealth: Sendable {
        var name: String
        var state: String
        var requests: Int
        var toolInspectionMode: String = ""
        var toolBlocks: Int = 0
        var subprocessBlocks: Int = 0
        var since: Date?
        var toolInspections: Int = 0
        /// connectors[claudecode].surfaces.cowork.requests (0 when absent).
        var coworkRequests: Int = 0
        /// /health last_activity_at (gateways that publish it).
        var lastActivityAt: Date?

        /// overview_state.py::_connector_saw_traffic — any guarded traffic
        /// since the gateway started. OpenClaw's exec checks count as tool
        /// inspections, not requests, and a Cowork hook call is a Claude
        /// Code hook call.
        var sawTraffic: Bool {
            requests > 0 || toolInspections > 0 || toolBlocks > 0 || subprocessBlocks > 0 || coworkRequests > 0
        }
    }

    struct Subsystem: Identifiable, Sendable {
        var name: String
        var state: String
        var detail: String?
        /// Stringified scalar values from the /health subsystem's nested
        /// "details" object (e.g. skill_dirs, active_signals, addr, summary).
        var details: [String: String] = [:]
        var since: Date?
        var id: String { name }
    }

    /// Look up a parsed subsystem by its /health key.
    func subsystem(_ key: String) -> Subsystem? {
        subsystems.first { $0.name == key }
    }
}

/// One row of the Overview SERVICES card — mirrors the TUI's ServiceCard
/// (gateway, agent, watchdog, guardrail, api, sinks, telemetry, ai_discovery,
/// sandbox), each with a runtime state and a one-line detail.
struct ServiceStatus: Identifiable, Sendable {
    var key: String
    var name: String
    var state: String
    var detail: String
    var id: String { key }
}

/// One row of the Overview OBSERVABILITY DESTINATIONS · RUNTIME table —
/// mirrors the TUI's ObservabilityDestinationRow (overview_state.py).
struct ObservabilityDestinationRow: Identifiable, Sendable {
    var name: String
    var target: String      // "otel" | "audit_sinks"
    var scope: String
    var kind: String        // preset or sink kind
    var state: String       // "enabled" | "disabled"
    var signals: String
    var routing: String     // "" renders as "—"
    var endpoint: String    // pre-redacted for display
    var policyState: String = ""
    var queue: String = ""
    var healthReason: String = ""
    var circuit: String = ""
    var id: String { "\(target)/\(name)" }

    var detail: String {
        ["Policy: \(policyState)", "Health: \(state)", healthReason,
         "Signals: \(signals)", routing, queue.isEmpty ? "" : "Queue: \(queue)",
         circuit.isEmpty ? "" : "Circuit: \(circuit)", "Endpoint: \(endpoint)"]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct ConnectorHealth: Identifiable, Sendable {
    var name: String
    var mode: String          // from config guardrail.connectors.<name>.mode
    var rulePack: String      // from config …rule_pack (v8: rule_pack_dir basename)
    var lastActivity: Date?   // derived from audit events (connector= kv)
    var calls: Int            // /health requests, audit fallback for hook connectors
    var blocks: Int           // tool_blocks + subprocess_blocks, audit fallback
    var alerts: Int           // severity-bearing audit rows for this connector
    var inspections: Int = 0  // /health tool_inspections
    var errors: Int = 0
    var state: String
    /// Gateway-session start for this connector (/health connectors[].since) —
    /// drives the TUI's live-window test and session-scoped counts.
    var since: Date?
    /// Raw restart-scoped /health counters. `calls` and `blocks` are replaced
    /// by the persisted audit totals when those exist, so the traffic test
    /// and the Agent detail read these.
    var requests: Int = 0
    var toolBlocks: Int = 0
    var subprocessBlocks: Int = 0
    /// /health connectors[].last_activity_at (gateways that publish it).
    var liveLastActivity: Date?
    /// connectors[claudecode].surfaces.cowork — Claude Cowork runs Claude
    /// Code's hooks, so its events are counted under the claudecode connector.
    var coworkRequests: Int = 0
    var coworkLastActivity: Date?
    var id: String { name }

    /// overview_state.py::_connector_saw_traffic.
    var sawTraffic: Bool {
        requests > 0 || inspections > 0 || toolBlocks > 0 || subprocessBlocks > 0 || coworkRequests > 0
    }
}

/// A locally detected DefenseClaw-capable agent that is not registered in the
/// active gateway roster. Detection is informational; registration always
/// requires an explicit user action.
struct ConnectorRegistrationCandidate: Identifiable, Sendable, Hashable {
    var name: String
    var confidence: Double
    var lastSeen: Date?
    var canConfigureInline: Bool
    var id: String { name }
}

struct OverviewEnforcementMetrics: Sendable, Equatable {
    var hookCalls: Int = 0
    var blocks: Int = 0
    var findings: Int = 0
    var updatedAt: Date = .distantPast
    /// The hook decisions behind `hookCalls`, as the TUI's Hook Calls tile
    /// words them ("allowed N · warned N · blocked N"); `blocks` is the
    /// blocked count.
    var allowed: Int = 0
    var warned: Int = 0
    /// True when the counters are the persisted all-time totals
    /// (db.py::connector_hook_event_stats); false for the newest-rows window
    /// older audit schemas fall back to.
    var allTime = false

    /// The Hook Calls tile caption (tui/app.py::_overview_metric_data).
    var hookCallsCaption: String {
        guard allTime else { return "Latest 500 audit events" }
        guard hookCalls > 0 else { return "no calls yet" }
        return "allowed \(allowed) · warned \(warned) · blocked \(blocks)"
    }

    var blocksCaption: String {
        guard allTime else { return "Latest 500 decisions" }
        return blocks > 0 ? "\(blocks) recorded" : "no blocks yet"
    }
}

/// One "What needs attention" line (TUI OverviewNotice): level info|warn|error.
struct OverviewNotice: Identifiable, Sendable, Equatable {
    enum Level: String, Sendable { case info, warn, error }
    /// The one-click remedy the Overview offers beside a notice. Presentation
    /// only: which notices exist, their order and wording follow the TUI.
    enum Action: Sendable, Equatable { case startGateway, openSetup, runHealthCheck, openAlerts }
    var level: Level
    var message: String
    var action: Action? = nil
    var id: String { "\(level.rawValue)-\(message)" }
}

/// One label/value row of the Overview CONFIGURATION box (parity with the
/// TUI's global configuration lines).
struct ConfigurationRow: Identifiable, Sendable {
    var label: String
    var value: String
    var id: String { label }
}

/// Per-connector aibom coverage shown in the filtered ENFORCEMENT/SCANNERS
/// boxes — computed from `aibom scan --json --connector <name>` exactly like
/// the TUI's `_connector_scan_metrics`.
struct ConnectorScanMetrics: Sendable, Equatable {
    var skills = 0
    var skillsBlocked = 0
    var skillsAllowed = 0
    var mcps = 0
    var scanned = 0
    var scannable = 0
}

/// Display name for a connector wire name, mirroring the TUI's
/// `friendly_connector_name` (overview_state.py).
func friendlyConnectorName(_ connector: String) -> String {
    switch connector.trimmingCharacters(in: .whitespaces).lowercased() {
    case "openclaw": return "OpenClaw"
    case "zeptoclaw": return "ZeptoClaw"
    case "claudecode": return "Claude Code"
    case "codex": return "Codex"
    case "hermes": return "Hermes"
    case "cursor": return "Cursor"
    case "devin": return "Devin"
    case "geminicli": return "Gemini CLI (deprecated; use Antigravity)"
    case "copilot": return "GitHub Copilot CLI"
    case "openhands": return "OpenHands"
    case "antigravity": return "Antigravity"
    case "opencode": return "OpenCode"
    case "amp": return "Amp"
    case "omnigent": return "OmniGent"
    case let value where !value.isEmpty:
        return value.prefix(1).uppercased() + value.dropFirst()
    default: return "No connector"
    }
}

extension String {
    /// self when non-empty, otherwise nil — for `?? fallback` chains.
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Catalog items (skills / MCPs / plugins / tools)

struct CatalogScanState: Sendable {
    var clean: Bool = true
    var maxSeverity: String = ""
    var totalFindings: Int = 0
    var target: String = ""
    /// `scan.severity_counts` (catalog_state.CatalogScanSummary) and, for
    /// plugins, `scan.scanned_at` (PluginScanSummary); the row detail shows them.
    var severityCounts: [String: Int] = [:]
    var scannedAt: String = ""

    var summary: String {
        guard totalFindings > 0 else {
            if clean { return "Clean" }
            // `mcp list --json` carries the latest scan's severity without a
            // finding count (cmd_mcp._mcp_list_json_items).
            return maxSeverity.isEmpty ? "Not scanned" : maxSeverity.uppercased()
        }
        let severity = maxSeverity.isEmpty ? "finding" : maxSeverity.uppercased()
        return "\(totalFindings) \(severity) finding\(totalFindings == 1 ? "" : "s")"
    }
}

struct SkillItem: Identifiable, Sendable {
    var key: String
    var name: String
    var version: String
    var source: String
    var enabled: Bool                 // gateway rows: enabled; filesystem rows: eligible/ready
    var skillDescription: String = ""
    var connector: String = ""
    var fromFilesystem: Bool = false  // listed by SkillScanner, read-only
    var bundled: Bool = false         // vendor-managed; discovery/info only
    var status: String = "inactive"
    var verdict: String = "-"
    var scan: CatalogScanState?
    /// `actions.install` / `.file` / `.runtime` of `skill list --json`. The
    /// menu needs install on its own: a watcher block reads "disabled"
    /// (catalog_state.skill_actions).
    var installAction: String = ""
    var fileAction: String = ""
    var runtimeAction: String = ""
    /// An unscoped block, quarantine or disable (`global_decision`): Unblock
    /// runs without `--connector` (catalog_state.skill_action_intent).
    var globalDecision: Bool = false
    var id: String { key }
}

struct MCPItem: Identifiable, Sendable {
    var name: String
    var transport: String
    var endpoint: String
    var version: String
    var enabled: Bool
    var source: String = ""           // registry file the entry came from (filesystem rows)
    var connector: String = ""
    var fromFilesystem: Bool = false  // discovered by MCPScanner, read-only
    var bundled: Bool = false         // vendor-managed; discovery/info only
    var status: String = "active"
    var verdict: String = "-"
    var scan: CatalogScanState?
    /// Why the agent skips this entry and how to repair it
    /// (`not_loaded_repair`, else `not_loaded`; catalog_state.mcp_list_to_row).
    var notLoaded: String = ""
    /// `last_scan_error` / `last_good_severity`: the newest scan failed, so an
    /// older result is only the last good one (cmd_mcp._mcp_list_severity).
    var lastScanError: String = ""
    var lastGoodSeverity: String = ""
    var installAction: String = ""
    var fileAction: String = ""
    var runtimeAction: String = ""
    var id: String { connector.isEmpty ? name : "\(connector)/\(name)" }
}

struct PluginItem: Identifiable, Sendable {
    var name: String
    var version: String
    var category: String              // gateway rows: kind; filesystem rows: manifest file or "no manifest"
    var enabled: Bool
    var source: String = ""           // plugin dir the entry came from (filesystem rows)
    var connector: String = ""
    var fromFilesystem: Bool = false  // discovered by PluginScanner, read-only
    var hasManifest: Bool = true
    var commandID: String = ""
    var status: String = ""
    var verdict: String = "-"
    var scan: CatalogScanState?
    /// `description` of `plugin list --json` (catalog_state.PluginRow).
    var pluginDescription: String = ""
    var id: String { connector.isEmpty ? (commandID.nonEmpty ?? name) : "\(connector)/\(commandID.nonEmpty ?? name)" }
}

enum ToolState: String, CaseIterable, Identifiable {
    case allow, observe, block
    var id: String { rawValue }
}

struct ToolItem: Identifiable, Sendable {
    var name: String
    var summary: String
    var signature: String
    var state: ToolState
    var usageCount: Int
    var connector: String = ""
    var scope: String = ""
    var commandTarget: String = ""
    var status: String {
        switch state {
        case .allow: "allowed"
        case .observe: "active"
        case .block: "blocked"
        }
    }
    var id: String { connector.isEmpty ? name : "\(connector)/\(name)" }
}

// MARK: - Audit / alerts

struct AuditEvent: Identifiable, Sendable, Hashable {
    var id: String
    var timestamp: Date
    var action: String
    var eventType: String
    var connector: String
    var target: String
    var actor: String
    var details: String
    var structuredJSON: String
    var severity: Severity
    var runID: String
    var runtimeFacts: [InventoryField] = []
    /// Correlation columns of the audit row (empty on older schemas).
    var traceID: String = ""
    var requestID: String = ""
    var sessionID: String = ""
    /// audit_events.enforced: true only for a decision the gateway enforced.
    var enforced: Bool = false
    /// The target as the audit row stores it, when `target` is a display
    /// spelling (a Cowork or Copilot hook point). History lookups use this.
    var storedTarget: String = ""
    /// The semantic event id of a hook row's projected record: a decision's
    /// connector-hook and hook_decision rows share it.
    var semanticEventID: String = ""

    /// The value of a labelled runtime fact, or "".
    func fact(_ label: String) -> String {
        runtimeFacts.first { $0.label == label }?.value ?? ""
    }

    var isBlockClass: Bool {
        let a = action.lowercased()
        let decision = runtimeFacts.first { $0.label == "Decision" }?.value.lowercased() ?? ""
        return a.contains("block") || a.contains("reject") || a.contains("enforce") || a.contains("quarantine")
            || ["blocked", "rejected", "quarantined", "denied"].contains { decision.hasPrefix($0) }
    }
}

struct ScanFindingEvent: Identifiable, Sendable, Hashable {
    var id: String
    var timestamp: Date
    var scanner: String
    var target: String
    var title: String
    var detail: String
    var location: String
    var remediation: String
    var severity: Severity
    var runID: String
    var connector: String = ""
}

struct EgressEvent: Identifiable, Sendable, Hashable {
    var id: String
    var timestamp: Date
    var target: String        // egress.target_host
    var decision: String
    var reason: String
    var looksLikeLLM: Bool
    var branch: String
    var severity: Severity
    var connector: String = ""
    var targetPath: String = ""   // egress.target_path
    var bodyShape: String = ""    // egress.body_shape
    var source: String = ""       // egress.source
    /// False when the row's ts failed to parse (timestamp is ingest time) —
    /// such rows are excluded from the silent-bypass window like the TUI.
    var timestampParsed = true

    /// The TUI's synthetic egress detail line (alerts.synthetic_egress_event).
    var detailLine: String {
        var parts = [
            "host=\(target.isEmpty ? "(unknown)" : target)",
            "path=\(targetPath)",
            "branch=\(branch)",
            "decision=\(decision)",
            "shape=\(bodyShape)",
            "looks_like_llm=\(looksLikeLLM)",
            "source=\(source)",
        ]
        if !reason.isEmpty { parts.append("reason=\(reason)") }
        return parts.joined(separator: " ")
    }
}

/// A scan summary block grouped by scan_id from gateway.jsonl — the unit the
/// TUI's Alerts panel counts (one row per scan; nested findings expand).
struct ScanBlockEvent: Identifiable, Sendable, Hashable {
    var scanID: String
    var timestamp: Date
    var scanner: String
    var target: String
    var severity: Severity   // scan.severity_max
    var verdict: String
    var findingCount: Int
    var findingTitles: [String]
    var connector: String = ""
    var id: String { "scan-\(scanID)" }
}

/// Unified alert row (audit ∪ scan blocks ∪ findings ∪ egress) — parity with AlertRowKind.
enum AlertRow: Identifiable, Hashable {
    case audit(AuditEvent)
    case scan(ScanBlockEvent)
    case finding(ScanFindingEvent)
    case egress(EgressEvent)

    var id: String {
        switch self {
        case .audit(let e): "audit-\(e.id)"
        case .scan(let e): e.id
        case .finding(let e): "finding-\(e.id)"
        case .egress(let e): "egress-\(e.id)"
        }
    }
    var kind: String {
        switch self {
        case .audit(let event):
            if event.eventType == "runtime-alert", event.action.lowercased().hasPrefix("scan") { "scan" }
            else if event.eventType == "runtime-alert", event.action.lowercased().contains("egress") { "egress" }
            else { "audit" }
        case .scan: "scan"
        case .finding: "scan finding"
        case .egress: "egress"
        }
    }
    /// Attributed connector for the connector filter ("" = unattributed).
    var connectorName: String {
        switch self {
        case .audit(let e): e.connector
        case .scan(let e): e.connector
        case .finding(let e): e.connector
        case .egress(let e): e.connector
        }
    }
    var timestamp: Date {
        switch self {
        case .audit(let e): e.timestamp
        case .scan(let e): e.timestamp
        case .finding(let e): e.timestamp
        case .egress(let e): e.timestamp
        }
    }
    var severity: Severity {
        switch self {
        case .audit(let e): e.severity
        case .scan(let e): e.severity
        case .finding(let e): e.severity
        case .egress(let e): e.severity
        }
    }
    var action: String {
        switch self {
        case .audit(let e): e.action
        case .scan(let e): e.verdict.isEmpty ? "scan" : e.verdict
        case .finding: "finding"
        case .egress(let e): e.decision
        }
    }
    var target: String {
        switch self {
        case .audit(let e): e.target
        case .scan(let e): e.target
        case .finding(let e): e.target
        case .egress(let e): e.target
        }
    }
    var details: String {
        switch self {
        case .audit(let e): e.details
        case .scan(let e):
            ([e.scanner, "\(e.findingCount) finding(s)"] + e.findingTitles.prefix(2))
                .filter { !$0.isEmpty }.joined(separator: " · ")
        case .finding(let e): [e.title, e.detail].filter { !$0.isEmpty }.joined(separator: " — ")
        case .egress(let e): e.detailLine
        }
    }
    var runID: String {
        switch self {
        case .audit(let e): e.runID
        case .scan: ""
        case .finding(let e): e.runID
        case .egress: ""
        }
    }

    /// The runtime's alert ID — the value `defenseclaw alerts acknowledge
    /// --id` takes. nil for the synthetic scan and egress rows of pre-1.x
    /// runtimes, which have no protected audit disposition.
    var alertID: String? {
        if case .audit(let event) = self { return event.id }
        return nil
    }

    /// The Details cell (tui/panels/alerts.py::_alert_details_label): a
    /// finding shows its rule and decision, a hook row its decision, elevated
    /// severity and elapsed time; anything else the humanized detail string.
    var displayDetails: String {
        guard case .audit(let event) = self else { return details }
        let rule = event.fact("Rule")
        if !rule.isEmpty {
            return [rule, event.fact("Decision")].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if event.action == "connector-hook" {
            let tokens = AlertRow.detailTokens(event.details)
            var parts: [String] = []
            if let decision = (tokens["action"] ?? tokens["decision"]), !decision.isEmpty { parts.append(decision) }
            if let severity = tokens["severity"], !severity.isEmpty, severity.uppercased() != "NONE" {
                parts.append(severity.uppercased())
            }
            if let elapsed = (tokens["elapsed"] ?? tokens["duration_ms"]), !elapsed.isEmpty { parts.append(elapsed) }
            if !parts.isEmpty { return parts.joined(separator: " · ") }
        }
        let description = event.fact("Description")
        if !description.isEmpty, event.details.isEmpty || event.details == "finding.observed" {
            return description
        }
        let humanized = AlertRow.humanizeDetails(event.details)
        return humanized.isEmpty ? event.details : humanized
    }

    /// What Alerts search matches (tui/panels/alerts.py::
    /// _row_matches_context_filters and _matches_shown_text): severity,
    /// action, target, raw details, the labelled facts and the Details cell.
    var searchText: String {
        var parts = [kind, severity.rawValue, action, target, details, displayDetails, connectorName]
        if case .audit(let event) = self { parts.append(contentsOf: event.runtimeFacts.map(\.value)) }
        return parts.joined(separator: " ").lowercased()
    }

    /// tui/panels/alerts.py::_is_low_signal_alert, inverted: CRITICAL, HIGH
    /// and ERROR are always actionable; a lower severity only when the row
    /// says something was blocked, denied or failed.
    var isActionable: Bool {
        if severity >= .high { return true }
        let haystack = "\(action) \(target) \(details)".lowercased()
        return AlertRow.actionableTokens.contains { haystack.contains($0) }
    }

    static let actionableTokens = [
        "block", "blocked", "deny", "denied", "reject", "rejected", "quarantine",
        "fail", "failed", "failure", "error", "fatal", "panic",
    ]

    /// audit.py::split_connector_token — pull a `connector:<name>` token out
    /// of a lowercased query; the rest stays one free-text needle.
    static func splitConnectorToken(_ query: String) -> (connector: String, remaining: String) {
        var connector = ""
        var rest: [Substring] = []
        for token in query.lowercased().split(whereSeparator: \.isWhitespace) {
            if token.hasPrefix("connector:") {
                connector = String(token.dropFirst("connector:".count))
            } else {
                rest.append(token)
            }
        }
        return (connector, rest.joined(separator: " "))
    }

    /// Whether the row matches an Alerts search query, with the same
    /// `connector:<name>` token the Audit and Logs panels accept.
    func matchesSearch(_ query: String) -> Bool {
        let parsed = AlertRow.splitConnectorToken(query)
        if !parsed.connector.isEmpty, !connectorName.lowercased().contains(parsed.connector) { return false }
        return parsed.remaining.isEmpty || searchText.contains(parsed.remaining)
    }

    /// Whitespace-separated `key=value` tokens, first occurrence winning
    /// (what the alert humanizer and the hook summary read).
    static func detailTokens(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        for token in raw.split(whereSeparator: \.isWhitespace) {
            guard let equals = token.firstIndex(of: "=") else { continue }
            let key = String(token[..<equals])
            if !key.isEmpty, out[key] == nil { out[key] = String(token[token.index(after: equals)...]) }
        }
        return out
    }

    /// tui/panels/alerts.py::humanize_alert_details — host:port first, then
    /// mode / environment / status / protocol / scanner_mode, the model's
    /// short name, and the remaining tokens; max_severity, scanner and
    /// findings are dropped because the row already shows them.
    static func humanizeDetails(_ raw: String) -> String {
        let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.contains(where: { $0.contains("=") }) else { return raw }
        var ordered: [(key: String, value: String)] = []
        var plain: [String] = []
        var seen = Set<String>()
        for token in tokens {
            guard let equals = token.firstIndex(of: "=") else {
                plain.append(token)
                continue
            }
            let key = String(token[..<equals])
            if seen.insert(key).inserted {
                ordered.append((key, String(token[token.index(after: equals)...])))
            }
        }
        func take(_ key: String) -> String? {
            guard let index = ordered.firstIndex(where: { $0.key == key }) else { return nil }
            return ordered.remove(at: index).value
        }
        var parts: [String] = []
        let host = take("host") ?? ""
        let port = take("port") ?? ""
        if !host.isEmpty, !port.isEmpty {
            parts.append("\(host):\(port)")
        } else if !port.isEmpty {
            parts.append(":\(port)")
        } else if !host.isEmpty {
            parts.append(host)
        }
        for key in ["mode", "environment", "status", "protocol", "scanner_mode"] {
            if let value = take(key), !value.isEmpty { parts.append(value) }
        }
        if var model = take("model"), !model.isEmpty {
            if let slash = model.lastIndex(of: "/"), model.index(after: slash) < model.endIndex {
                model = String(model[model.index(after: slash)...])
            }
            parts.append(model)
        }
        for key in ["max_severity", "scanner", "findings"] { _ = take(key) }
        parts.append(contentsOf: ordered.map { "\($0.key)=\($0.value)" })
        parts.append(contentsOf: plain)
        return parts.joined(separator: " ")
    }
}

// MARK: - Activity (config mutations)

struct ActivityMutation: Identifiable, Sendable, Hashable {
    var id: String
    var timestamp: Date
    var actor: String
    var action: String
    var targetType: String
    var targetID: String
    var reason: String
    var versionFrom: String
    var versionTo: String
    var beforeJSON: String
    var afterJSON: String
    var connector: String = ""
    /// Field changes the record carries (`defenseclaw.admin.diff`, else its
    /// before / after state), one "path: before -> after" line each.
    var changes: [String] = []

    /// tui/services/event_models.py::ActivityMutation.target_label.
    var targetLabel: String {
        if targetType.isEmpty { return targetID }
        return targetID.isEmpty ? targetType : "\(targetType)/\(targetID)"
    }

    /// tui/panels/activity.py::_diff_line — "/.env/NAME: unset -> set" for
    /// one diff entry. `before` / `after` are nil when the entry omits them.
    static func diffLine(op: String, path: String, before: String?, after: String?) -> String {
        var change = ""
        if before != nil || after != nil {
            change = "\(before ?? "") -> \(after ?? "")".trimmingCharacters(in: .whitespaces)
        }
        let label = path.isEmpty ? op : path
        if !change.isEmpty, !label.isEmpty { return "\(label): \(change)" }
        return change.isEmpty ? "\(op) \(path)".trimmingCharacters(in: .whitespaces) : change
    }

    /// tui/panels/activity.py::_mutation_diff — the field changes of a
    /// canonical record body: the `defenseclaw.admin.diff` list (a JSON list,
    /// or its text), else the before / after state.
    static func changeLines(payload: [String: Any]) -> [String] {
        var raw: Any? = payload["defenseclaw.admin.diff"]
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            raw = trimmed.isEmpty ? nil : (trimmed.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) })
        }
        func scalar(_ value: Any?) -> String? {
            switch value {
            case nil, is NSNull: return nil
            case let text as String: return text
            case let number as NSNumber: return number.stringValue
            default: return value.map { String(describing: $0) }
            }
        }
        if let items = raw as? [Any] {
            let lines = items.prefix(64).compactMap { item -> String? in
                guard let entry = item as? [String: Any] else { return nil }
                let line = diffLine(
                    op: scalar(entry["op"]) ?? "", path: scalar(entry["path"]) ?? "",
                    before: scalar(entry["before"]), after: scalar(entry["after"])
                )
                return line.isEmpty ? nil : String(line.prefix(1024))
            }
            if !lines.isEmpty { return lines }
        }
        let before = (scalar(payload["defenseclaw.admin.before_state"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let after = (scalar(payload["defenseclaw.admin.after_state"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !before.isEmpty || !after.isEmpty {
            return [String(diffLine(op: "replace", path: "", before: before, after: after).prefix(1024))]
        }
        return []
    }

    /// The record body fields the mutation projection reads.
    static let payloadKeys = [
        "defenseclaw.operator.id", "enduser.id", "defenseclaw.admin.actor_ref", "actor",
        "defenseclaw.admin.target_ref", "defenseclaw.config.path", "defenseclaw.policy.id",
        "defenseclaw.approval.id", "defenseclaw.enforcement.id", "defenseclaw.finding.target_ref", "target",
        "defenseclaw.config.generation.previous", "defenseclaw.policy.version.previous",
        "defenseclaw.config.generation", "defenseclaw.policy.version",
        "defenseclaw.guardrail.reason", "defenseclaw.enforcement.failure_class", "defenseclaw.error.summary",
        "details", "defenseclaw.admin.operation", "defenseclaw.admin.diff",
        "defenseclaw.admin.before_state", "defenseclaw.admin.after_state",
    ]

    /// tui/panels/activity.py::activity_mutations_from_v8_history — one
    /// Activity mutation from a canonical `compliance.activity` or
    /// `enforcement.action` row. Rows name what changed (`config:dotenv:NAME`,
    /// the policy, the webhook) and carry the field diff, instead of
    /// "compliance.activity/config.change.applied" and no diff.
    static func canonical(
        id: String, timestamp: Date?, bucket: String, eventName: String, action: String,
        actor: String, source: String, details: String, connector: String, payload: [String: Any]
    ) -> ActivityMutation {
        let payloadActor = CanonicalPayload.text(
            payload, "defenseclaw.operator.id", "enduser.id", "defenseclaw.admin.actor_ref", "actor"
        )
        let resolvedActor = [payloadActor, actor, source].first { !$0.isEmpty } ?? ""
        let target = CanonicalPayload.text(
            payload, "defenseclaw.admin.target_ref", "defenseclaw.config.path", "defenseclaw.policy.id",
            "defenseclaw.approval.id", "defenseclaw.enforcement.id", "defenseclaw.finding.target_ref", "target"
        )
        return ActivityMutation(
            id: "v8:\(id)", timestamp: timestamp ?? .distantPast,
            actor: DisplayRedaction.text(resolvedActor, limit: 512),
            action: DisplayRedaction.text(action.isEmpty ? eventName : action, limit: 512),
            targetType: "", targetID: DisplayRedaction.text(target, limit: 1024),
            reason: reason(payload: payload, details: details, eventName: eventName, action: action),
            versionFrom: CanonicalPayload.text(
                payload, "defenseclaw.config.generation.previous", "defenseclaw.policy.version.previous"
            ),
            versionTo: CanonicalPayload.text(payload, "defenseclaw.config.generation", "defenseclaw.policy.version"),
            beforeJSON: "", afterJSON: "", connector: DisplayRedaction.text(connector, limit: 128),
            changes: changeLines(payload: payload).map { DisplayRedaction.text($0, limit: 1024) }
        )
    }

    /// tui/panels/activity.py::_mutation_reason — the record's own reason;
    /// when that only repeats the event name or action, the admin operation
    /// ("reload applied") instead.
    static func reason(payload: [String: Any], details: String, eventName: String, action: String) -> String {
        func text(_ key: String) -> String {
            if let value = payload[key] as? String { return value.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let value = payload[key] as? NSNumber { return value.stringValue }
            return ""
        }
        let reason = ["defenseclaw.guardrail.reason", "defenseclaw.enforcement.failure_class",
                      "defenseclaw.error.summary", "details"]
            .lazy.map(text).first { !$0.isEmpty } ?? details
        // Free text from the record is masked like every displayed
        // projection; the operation is a fixed token ("secret_set") and is
        // shown as written.
        guard reason == eventName || reason == action else { return DisplayRedaction.text(reason) }
        let operation = text("defenseclaw.admin.operation")
        guard !operation.isEmpty, operation != action else { return "" }
        return String(operation.replacingOccurrences(of: "_", with: " ").prefix(256))
    }
}

// MARK: - Logs

/// Defense in depth for displayable runtime projections, not a substitute for
/// producer-side redaction. Mask credentials before truncation so a quoted
/// value crossing the display limit cannot become a partially visible secret.
enum DisplayRedaction {
    static func text(_ value: String, limit: Int = 4096) -> String {
        let headers = value.replacingOccurrences(
            of: #"(?i)(\bauthorization\s*[=:]\s*)[^\r\n]+"#,
            with: "$1[redacted]", options: .regularExpression
        )
        let assignments = headers.replacingOccurrences(
            of: #"(?i)(\b(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|password|secret)(?:\s*[=:]\s*|\s+)|\bbearer\s+)("[^"]*(?:"|$)|'[^']*(?:'|$)|[^\s,;]+)"#,
            with: "$1[redacted]", options: .regularExpression
        )
        return String(assignments.prefix(max(0, limit)))
    }

    static func isSensitiveKey(_ key: String) -> Bool {
        let normalized = key.lowercased().filter { $0.isLetter || $0.isNumber }
        return normalized.hasSuffix("token") || [
            "password", "secret", "authorization", "apikey", "accesstoken", "refreshtoken",
            "prompt", "requestbody", "responsebody", "content",
        ].contains { normalized.contains($0) }
    }
}

/// Immutable, bounded local v8 projections. Never reads raw evidence tables.
enum CanonicalEventHistory: Sendable {
    case unsupported
    case unavailable
    case available([CanonicalEvent])
}

struct CanonicalEvent: Sendable {
    var id: String
    var timestamp: Date?
    var bucket: String
    var eventName: String
    var source: String
    var severity: Severity
    var action: String
    var actor: String
    var details: String
    var connector: String
    var payloadJSON: String
    var projectionJSON: String
    var payloadOmitted: Bool
    /// The severity column as stored ("ERROR", "WARNING", …); `severity` is
    /// its display bucket.
    var rawSeverity: String = ""
    /// Correlation and context columns (empty on schemas without them).
    var runID: String = ""
    var traceID: String = ""
    var requestID: String = ""
    var sessionID: String = ""
    var redactionProfile: String = ""
    var target: String = ""
}

/// tui/services/judge_history.py::_HISTORY_COLUMNS — the judge_responses
/// columns the history view reads (`raw` is `raw_response` in the audit
/// database of an older install).
enum JudgeHistoryColumns {
    static let all = [
        "id", "timestamp", "kind", "direction", "action", "severity", "latency_ms", "inspected_model",
        "model", "request_id", "trace_id", "run_id", "input_hash", "confidence", "fail_closed_applied",
        "prompt_template_id", "parse_error", "raw",
    ]
}

/// Reads of a canonical record body (`payload_json`, or the projected
/// record's `body`), as the TUI's services/v8_event_history.py does.
enum CanonicalPayload {
    /// Gateway v8 normally carries the normalized action. Also recognize
    /// Agent Inspect enum spellings in forwarded records. Never infer an
    /// enforced block from a raw action or a profile result alone.
    static func inspectionAction(_ value: String) -> String {
        let action = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch action {
        case "action_block": return "block"
        case "action_allow": return "allow"
        case "action_redact", "redact": return "alert"
        default: return action
        }
    }

    static func inspectionFacts(_ body: [String: Any]) -> [(String, String)] {
        var pairs: [(String, String)] = []
        // The v2 surface URN includes the device CMID. Show only the product.
        // Resolution describes the identity, not proof a request used v2.
        let surface = body["defenseclaw.agent.surface_id"] as? String ?? body["agent_surface_id"] as? String
        if let surface, surface.hasPrefix("urn:cisco:defenseclaw:v1:cmid:"),
           let marker = surface.range(of: ":product:") {
            let product = String(surface[marker.upperBound...])
            if product.range(of: #"^[a-z0-9-]+\.[a-z0-9.-]{1,60}$"#, options: .regularExpression) != nil {
                pairs.append(("Agent product", product))
            }
        }
        if let resolution = body["defenseclaw.agent.avc.resolution"] as? String,
           ["resolved", "ambiguous", "unresolved"].contains(resolution) {
            pairs.append(("Surface identity", resolution))
        }
        if let summary = profileSummary(body["defenseclaw.guardrail.ssp_profile_results"]) {
            pairs.append(("Agent Inspect profiles", summary))
        }
        return pairs
    }

    /// Keep only the action totals. Names, detected entities and profile IDs
    /// do not belong in the summary, and a profile is not the final verdict.
    static func profileSummary(_ value: Any?) -> String? {
        guard let text = value as? String, text.utf8.count <= 32 * 1024,
              let rows = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]],
              (1...256).contains(rows.count) else { return nil }
        let actions = ["BLOCK", "ALLOW", "SKIPPED"]
        var counts: [String: Int] = [:]
        for row in rows {
            guard row["agent_control.profile_type"] as? String == "SSP_PROFILE",
                  let ids = row["agent_control.profile_ids"] as? [String], !ids.isEmpty,
                  let action = row["agent_control.profile.action"] as? String, actions.contains(action)
            else { return nil }
            counts[action, default: 0] += 1
        }
        return actions.compactMap { action in
            counts[action].map { "\(action.lowercased()) \($0)" }
        }.joined(separator: " · ")
    }

    /// payload_text: the first key holding a non-empty string or a number
    /// (a boolean reads "true" / "false"), trimmed; "" when none does.
    static func text(_ payload: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            guard let value = payload[key] else { continue }
            if let number = value as? NSNumber, !(value is String) {
                if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
                let text = number.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            } else if let string = value as? String {
                let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
        }
        return ""
    }

    static func text(_ payload: [String: Any], _ keys: String...) -> String {
        text(payload, keys)
    }

    /// A JSON object, or [:] for anything else (including oversized or
    /// malformed text).
    static func object(_ text: String) -> [String: Any] {
        guard !text.isEmpty, let data = text.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [:] }
        return object
    }

    /// The record body of an audit row: `payload_json`, else `$.body` of the
    /// projected record — a `legacy.audit.*` compatibility row keeps no
    /// payload_json since runtime 1.0.10 (hook_metrics.hook_decision_body_sql,
    /// v8_event_history._decode_v8_event_history_rows).
    static func body(payloadJSON: String, projectionJSON: String) -> [String: Any] {
        let payload = object(payloadJSON)
        if !payload.isEmpty { return payload }
        return (object(projectionJSON)["body"] as? [String: Any]) ?? [:]
    }
}

enum LogStream: String, CaseIterable, Identifiable {
    case gateway, verdicts, otel, watchdog
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct LogRow: Identifiable, Sendable {
    var id: String
    var timestamp: Date
    var stream: LogStream
    var severity: Severity
    var action: String
    var eventType: String
    var message: String
    var rawJSON: String
    var connector: String = ""
    /// The severity as the record states it ("ERROR", "WARNING", …) for the
    /// exact-severity chips; "" on plain log lines.
    var rawSeverity: String = ""
    /// Labelled detail rows of a canonical event
    /// (tui/services/gateway_log_views.py::detail_pairs).
    var fields: [InventoryField] = []

    /// The text the preset filters read, lowercased. A structured row has no
    /// rendered line of its own, so its severity, type and action stand in
    /// for the words the TUI prints ("V8 INFO …", "VERDICT BLOCK HIGH …");
    /// a plain log line is matched as written.
    var filterText: String {
        switch stream {
        case .gateway, .watchdog:
            return " \(message) ".lowercased()
        case .verdicts, .otel:
            let severityWord = rawSeverity.isEmpty ? severity.rawValue : rawSeverity
            return " \(severityWord) \(eventType) \(action) \(connector.isEmpty ? "" : "connector=\(connector) ")\(message) ".lowercased()
        }
    }
}

/// Filter presets ported from the TUI's FILTER_PRESETS.
enum LogPreset: String, CaseIterable, Identifiable {
    case all, noNoise = "no-noise", important, errors, warningsPlus = "warnings+",
         scan, drift, guardrail, hooks
    var id: String { rawValue }

    private static let noisePatterns = [
        "event tick seq=", "event health seq=", "payload_len=20",
        "mallocstacklogging", "event sessions.changed", "content-length=0",
    ]
    private static let importantKeywords = [
        "error", "fatal", "panic", "warn", "block", "allow", "reject", "quarantine",
        "scan", "drift", "verdict", "guardrail", "connected", "disconnected",
        "started", "stopped",
    ]

    /// tui/panels/logs.py ACTIONABLE_LOG_PATTERNS / LOW_SIGNAL_LOG_PATTERNS.
    private static let actionablePatterns = [
        "critical", " high ", "severity=high", "severity:high", "error", "fatal", "panic", "warn",
        "block", "blocked", "deny", "denied", "reject", "rejected", "quarantine", "fail", "failed", "failure",
    ]
    private static let lowSignalPatterns = [
        " info ", "severity=info", "severity:info", " low ", "severity=low", "severity:low",
        " medium ", "severity=medium", "severity:medium",
    ]

    /// tui/panels/logs.py::_line_has_actionable_signal — a line that names a
    /// failure or a block is kept; one marked INFO / LOW / MEDIUM without
    /// such a word is not; a line with no severity marker at all is kept.
    static func hasActionableSignal(_ lowercasedLine: String) -> Bool {
        if actionablePatterns.contains(where: { lowercasedLine.contains($0) }) { return true }
        return !lowSignalPatterns.contains { lowercasedLine.contains($0) }
    }

    func matches(_ row: LogRow) -> Bool {
        matches(lowercasedLine: row.filterText)
    }

    /// tui/panels/logs.py::line_matches_current_filter, preset half.
    func matches(lowercasedLine line: String) -> Bool {
        switch self {
        case .all: return true
        case .noNoise:
            return !Self.noisePatterns.contains { line.contains($0) } && Self.hasActionableSignal(line)
        case .important: return Self.importantKeywords.contains { line.contains($0) }
        case .errors: return ["error", "fatal", "panic"].contains { line.contains($0) }
        case .warningsPlus: return ["error", "fatal", "panic", "warn"].contains { line.contains($0) }
        case .scan: return line.contains("scan") || line.contains("finding")
        case .drift: return line.contains("drift") || line.contains("rescan")
        case .guardrail: return line.contains("guardrail") || line.contains("guard")
        case .hooks: return line.contains("hook")
        }
    }
}

/// The Logs severity chips (tui/services/gateway_log_views.py
/// SEVERITY_FILTERS): an exact severity, or HIGH+ for HIGH and CRITICAL.
enum LogSeverityFilter: String, CaseIterable, Identifiable, Sendable {
    case all = ""
    case critical = "CRITICAL"
    case high = "HIGH"
    case highPlus = "HIGH+"
    case medium = "MEDIUM"
    case low = "LOW"
    case info = "INFO"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "Any severity"
        case .critical: "Critical"
        case .high: "High"
        case .highPlus: "High+"
        case .medium: "Medium"
        case .low: "Low"
        case .info: "Info"
        }
    }

    /// gateway_log_views.py::_matches_structured_filters, severity half.
    /// `rawSeverity` is the record's own word; plain lines fall back to the
    /// parsed bucket.
    func matches(rawSeverity: String, bucket: Severity) -> Bool {
        let stated = rawSeverity.isEmpty ? bucket.rawValue : rawSeverity.uppercased()
        switch self {
        case .all: return true
        case .highPlus: return stated == "HIGH" || stated == "CRITICAL"
        default: return stated == rawValue
        }
    }
}

// MARK: - AI discovery

enum DCSafeNumbers {
    /// Swift traps when converting a non-finite or out-of-range floating-point
    /// value to Int. Return nil instead while preserving normal truncation.
    static func intTruncating(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        return Int(exactly: value.rounded(.towardZero))
    }
}

/// Normalizes gateway confidence values and keeps display conversions safe.
/// Gateway payloads may use either a 0...1 fraction or a 0...100 percent.
enum AIConfidence {
    static func normalize(_ raw: Any?) -> Double {
        let value = (raw as? Double) ?? (raw as? Int).map(Double.init) ?? 0
        guard value.isFinite else { return 0 }
        return clampedUnit(value > 1 ? value / 100 : value)
    }

    static func clampedUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    static func percent(
        _ value: Double,
        roundingRule: FloatingPointRoundingRule = .towardZero
    ) -> Int {
        DCSafeNumbers.intTruncating((clampedUnit(value) * 100).rounded(roundingRule)) ?? 0
    }

    /// Decode a confidence value while preserving the distinction between an
    /// omitted field and an explicitly reported zero. The distinction matters
    /// for compatibility: model rows from older gateways can fall back to the
    /// signal confidence, while a new gateway's explicit zero remains low.
    static func optionalNormalized(_ raw: Any?) -> Double? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let number = raw as? NSNumber {
            // Swift bridges both JSON booleans and numeric 0/1 through
            // NSNumber. Runtime type IDs preserve that distinction.
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let value = number.doubleValue
            guard value.isFinite else { return nil }
            return clampedUnit(value > 1 ? value / 100 : value)
        }
        guard !(raw is Bool) else { return nil }
        let value: Double?
        switch raw {
        case let number as Double:
            value = number
        case let number as Int:
            value = Double(number)
        case let text as String:
            value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            value = nil
        }
        guard let value, value.isFinite else { return nil }
        return clampedUnit(value > 1 ? value / 100 : value)
    }
}

enum AIPresenceAxis {
    /// Current gateways omit an exact numeric zero but still send its
    /// non-empty confidence band. Compatible gateways may send the zero
    /// explicitly. Only a missing/null score with no band means the axis was
    /// unavailable on an older payload.
    static func wasReported(rawScore: Any?, band: String) -> Bool {
        if !band.isEmpty { return true }
        guard let rawScore else { return false }
        return !(rawScore is NSNull)
    }
}

struct AIUsageSnapshot: Sendable {
    var totalDetected: Int = 0
    var activeSignals: Int = 0
    var filesScanned: Int = 0
    var averageConfidence: Double = 0
    var lastScan: Date?
    var components: [AIComponent] = []
    var signals: [AISignal] = []
    // Overview box inputs (TUI ai_discovery_box)
    var enabled: Bool = true
    /// Runtime opt-in reported by the currently running gateway generation.
    var lookupModelProvenanceOnline: Bool = false
    var newSignals: Int = 0
    var changedSignals: Int = 0
    var goneSignals: Int = 0
    var privacyMode: String = ""
    /// Completion state for the most recent scan (`ok`, `partial`, or
    /// `disabled`). Empty means an older gateway did not report it.
    var result: String = ""
    var errors: Int = 0
    var detectorErrors: [String: String] = [:]
    /// What config.yaml says (`ai_discovery.enabled`). The gateway does not
    /// report it; the reader adds it from the config it already holds, as the
    /// TUI does (app._fetch_ai_usage_snapshot "configured_enabled").
    var configuredEnabled: Bool?

    var isPartial: Bool {
        result.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("partial") == .orderedSame
            || errors > 0
            || !detectorErrors.isEmpty
    }

    var reportedDiscoveryErrorCount: Int {
        max(errors, detectorErrors.count)
    }

    var discoveryIssueLabel: String {
        let count = reportedDiscoveryErrorCount
        if count > 0 { return "\(count) error\(count == 1 ? "" : "s")" }
        return isPartial ? "Scan did not complete" : "0 errors"
    }

    var partialDiscoveryDescription: String {
        let count = reportedDiscoveryErrorCount
        if count > 0 {
            return "\(count) error\(count == 1 ? "" : "s") occurred during discovery."
        }
        return "The scan did not complete, so results may be incomplete."
    }

    /// Grouped one-row-per-product view, exactly as the TUI presents it.
    var rows: [AIDiscoveryRow] { AIDiscoveryGrouping.rows(from: signals) }
    var productRows: [AIDiscoveryRow] {
        AIDiscoveryGrouping.rows(from: signals.filter {
            $0.category != "local_model" || ($0.model?.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        })
    }
    var modelRows: [AIModelDiscoveryRow] { AIDiscoveryGrouping.modelRows(from: signals) }

    /// TUI `header_parts`: a reported zero remains `active=0`; churn counters
    /// only appear when non-zero.
    var discoveryHeaderParts: [String] {
        var parts = ["active=\(activeSignals)"]
        if newSignals != 0 { parts.append("new=\(newSignals)") }
        if changedSignals != 0 { parts.append("changed=\(changedSignals)") }
        if goneSignals != 0 { parts.append("gone=\(goneSignals)") }
        // The daemon's stored summary has no file count until a scan runs in
        // this session; "files=0" would contradict the CLI.
        if filesScanned != 0 { parts.append("files=\(filesScanned)") }
        // A scan that did not complete, and what failed, are part of the
        // header (ai_discovery_state.header_parts).
        let scanResult = result.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !scanResult.isEmpty, !["ok", "success", "complete"].contains(scanResult) {
            parts.append("scan=\(scanResult)")
        }
        if errors != 0 {
            parts.append("errors=\(errors)")
        } else if !detectorErrors.isEmpty {
            parts.append("errors=\(detectorErrors.count)")
        }
        parts.append("model-lookup=\(lookupModelProvenanceOnline ? "online" : "offline")")
        return parts
    }

    /// Config turns discovery on, but the running gateway has not started it
    /// (ai_discovery_state.AIUsageSnapshot.restart_pending): the Enable
    /// command then only has to restart the gateway.
    var restartPending: Bool { !enabled && configuredEnabled == true }
}

/// The diagnostic subset of an AI-discovery summary. Keeping coercion in the
/// model layer makes the REST client and focused Swift harnesses share the same
/// compatibility behavior.
struct AIDiscoveryDiagnostics: Sendable, Hashable {
    var result: String = ""
    var errors: Int = 0
    var detectorErrors: [String: String] = [:]

    static func fromMapping(_ raw: [String: Any]) -> AIDiscoveryDiagnostics {
        let errors = Int(clamping: AIUsageValueDecoding.nonnegativeInt64(raw["errors"]))
        let detectorErrors: [String: String]
        if let values = raw["detector_errors"] as? [String: String] {
            detectorErrors = values.filter {
                !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        } else if let values = raw["detector_errors"] as? [String: Any] {
            detectorErrors = values.reduce(into: [:]) { decoded, entry in
                guard let message = entry.value as? String,
                      !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return }
                decoded[entry.key] = message
            }
        } else {
            detectorErrors = [:]
        }
        return AIDiscoveryDiagnostics(
            result: (raw["result"] as? String) ?? "",
            errors: errors,
            detectorErrors: detectorErrors
        )
    }
}

struct AIComponent: Identifiable, Sendable, Hashable {
    var ecosystem: String
    var name: String
    var version: String
    var confidence: Double // 0...1
    var state: String      // detected / uncertain / trusted
    var lastSeen: Date?
    var locations: [String]
    var id: String { "\(ecosystem)/\(name)@\(version)" }
}

struct ConfidencePoint: Identifiable, Sendable {
    var timestamp: Date
    var confidence: Double
    var id: Date { timestamp }
}

/// Curated lineage for one locally observed model. Flags are intentionally
/// derived by clients from the ISO country code instead of crossing the wire.
struct AIModelProvenance: Sendable, Hashable {
    var publisher: String = ""
    var countryCode: String = ""
    var rootModel: String = ""
    var baseModels: [String] = []
    /// nil means the catalog could not establish whether this is quantized.
    var quantized: Bool? = nil
    var quantization: String = ""
    /// nil means the catalog could not establish whether this is distilled.
    var distilled: Bool? = nil
    var derivation: String = ""
    var source: String = ""
    var confidence: String = ""

    static func fromMapping(_ raw: [String: Any]?) -> AIModelProvenance? {
        guard let raw, !raw.isEmpty else { return nil }
        let bases: [String]
        if let values = raw["base_models"] as? [String] {
            bases = values.filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        } else if let values = raw["base_models"] as? [Any] {
            bases = values.compactMap { $0 as? String }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        } else if let value = raw["base_models"] as? String,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            bases = [value]
        } else {
            bases = []
        }
        return AIModelProvenance(
            publisher: (raw["publisher"] as? String) ?? "",
            countryCode: normalizedCountryCode((raw["country_code"] as? String) ?? ""),
            rootModel: (raw["root_model"] as? String) ?? "",
            baseModels: bases,
            quantized: optionalBool(raw["quantized"]),
            quantization: (raw["quantization"] as? String) ?? "",
            distilled: optionalBool(raw["distilled"]),
            derivation: (raw["derivation"] as? String) ?? "",
            source: (raw["source"] as? String) ?? "",
            confidence: (raw["confidence"] as? String) ?? ""
        )
    }

    /// Text remains useful when the platform cannot render the flag glyph.
    var countryDisplay: String {
        guard !countryCode.isEmpty else { return "" }
        let flag = countryFlag
        return flag.isEmpty ? countryCode : "\(countryCode) \(flag)"
    }

    var countryFlag: String {
        guard countryCode.unicodeScalars.count == 2 else { return "" }
        let regionalIndicatorOffset: UInt32 = 127_397
        return countryCode.unicodeScalars.compactMap { scalar in
            UnicodeScalar(regionalIndicatorOffset + scalar.value)
        }.map { String($0) }.joined()
    }

    var rootDisplay: String {
        if !rootModel.isEmpty { return rootModel }
        if !baseModels.isEmpty { return "ambiguous (\(baseModels.count))" }
        return ""
    }

    var derivationDisplay: String {
        var parts: [String] = []
        if !derivation.isEmpty {
            parts.append(derivation)
        } else if quantized == true, distilled == true {
            parts.append("distilled+quantized")
        } else if quantized == true {
            parts.append("quantized")
        } else if distilled == true {
            parts.append("distilled")
        } else if quantized == false, distilled == false {
            parts.append("base")
        }
        if !quantization.isEmpty,
           !parts.contains(where: { $0.caseInsensitiveCompare(quantization) == .orderedSame }) {
            parts.append(quantization)
        }
        return parts.joined(separator: " · ")
    }

    private static func normalizedCountryCode(_ raw: String) -> String {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.unicodeScalars.count == 2,
              code.unicodeScalars.allSatisfy({ (65...90).contains(Int($0.value)) })
        else { return "" }
        return code
    }

    private static func optionalBool(_ raw: Any?) -> Bool? {
        if let value = raw as? Bool { return value }
        if let value = raw as? NSNumber, value.doubleValue == 0 || value.doubleValue == 1 {
            return value.boolValue
        }
        if let value = raw as? String {
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes", "on": return true
            case "false", "0", "no", "off": return false
            default: return nil
            }
        }
        return nil
    }
}

/// Local-model metadata carried by `/api/v1/ai-usage` signals.
///
/// Model IDs deliberately remain separate from product/component identity:
/// they are user-controlled, high-cardinality values that are useful in the
/// local UI but unsuitable as telemetry labels.
struct AIUsageModel: Sendable, Hashable {
    var id: String = ""
    var status: String = ""
    var format: String = ""
    var provider: String = ""
    var recipe: String = ""
    var modality: String = ""
    var device: String = ""
    var sizeBytes: Int64 = 0
    var pinned: Bool = false
    var provenance: AIModelProvenance? = nil
    /// Owning desktop application when the scanner can safely attribute it.
    var ownerApplication: String = ""
    /// Scanner classification: primary, supporting, embedded, or unknown.
    var relevance: String = ""
    /// nil means an older gateway did not report model-specific confidence.
    var discoveryConfidence: Double? = nil

    static func fromMapping(_ raw: [String: Any]?) -> AIUsageModel? {
        guard let raw, !raw.isEmpty else { return nil }
        return AIUsageModel(
            id: (raw["id"] as? String) ?? "",
            status: (raw["status"] as? String) ?? "",
            format: (raw["format"] as? String) ?? "",
            provider: (raw["provider"] as? String) ?? "",
            recipe: (raw["recipe"] as? String) ?? "",
            modality: (raw["modality"] as? String) ?? "",
            device: (raw["device"] as? String) ?? "",
            sizeBytes: AIUsageValueDecoding.nonnegativeInt64(raw["size_bytes"]),
            pinned: AIUsageValueDecoding.boolean(raw["pinned"]),
            provenance: AIModelProvenance.fromMapping(raw["provenance"] as? [String: Any]),
            ownerApplication: (raw["owner_application"] as? String) ?? "",
            relevance: (raw["relevance"] as? String) ?? "",
            discoveryConfidence: AIConfidence.optionalNormalized(raw["discovery_confidence"])
        )
    }
}

private enum AIUsageValueDecoding {
    static func nonnegativeInt64(_ raw: Any?) -> Int64 {
        // JSON booleans bridge through NSNumber, so reject Bool first.
        if raw is Bool { return 0 }
        let value: Int64?
        switch raw {
        case let number as Int:
            value = Int64(exactly: number)
        case let number as Int64:
            value = number
        case let number as NSNumber:
            let double = number.doubleValue
            guard double.isFinite, let exact = Int64(exactly: double) else { return 0 }
            value = exact
        case let text as String:
            value = Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            value = nil
        }
        guard let value, value >= 0 else { return 0 }
        return value
    }

    static func boolean(_ raw: Any?) -> Bool {
        if let value = raw as? Bool { return value }
        if let value = raw as? NSNumber {
            if value == 0 { return false }
            if value == 1 { return true }
            return false
        }
        guard let text = raw as? String else { return false }
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1", "yes", "on": return true
        default: return false
        }
    }
}

/// Sanitized process metadata for a discovered AI runtime. The gateway never
/// includes argv, prompts, or workspace paths in this block.
struct AIUsageRuntime: Sendable, Hashable {
    var pid: Int = 0
    var ppid: Int = 0
    var startedAt: Date?
    var uptimeSeconds: Int64 = 0
    var user: String = ""
    var command: String = ""
}

/// One raw detection signal from /api/v1/ai-usage (ai_discovery_state.AIUsageSignal).
struct AISignal: Sendable, Hashable {
    var state: String
    var product: String
    var vendor: String
    var category: String
    var detector: String
    var version: String
    var ecosystem: String       // component.ecosystem when present
    var componentName: String   // component.name when present
    var source: String
    var confidence: Double
    var identityScore: Double
    var identityBand: String
    var presenceScore: Double
    var presenceBand: String
    /// True when the gateway supplied the presence axis. Older gateways omit
    /// both presence fields; a reported score of zero must remain distinct
    /// because it means the signal is confidently no longer present.
    var presenceAxisReported: Bool = false
    var firstSeen: Date?
    var lastSeen: Date?
    var lastActive: Date?
    // Overview-box row inputs (TUI display/dedup keys)
    var name: String = ""
    var supportedConnector: String = ""
    var signalID: String = ""
    var signatureID: String = ""
    var model: AIUsageModel? = nil
    var runtime: AIUsageRuntime? = nil
    var evidenceTypes: [String] = []
    var skillEvidence: [DiscoveredSkillEvidence] = []
    var partial = false
    var coverageReason = ""
    /// The OpenShell sandbox a sandbox scan found the signal in (source
    /// "sandbox"); "" for a signal on this machine.
    var sandboxName: String = ""
    var claudeDesktopSummary: String = ""

    func hasEligiblePresence(minimum: Double) -> Bool {
        !presenceAxisReported || presenceScore >= minimum
    }

    /// The product, tagged with the sandbox it was found in (the TUI's
    /// AIUsageSignal.display_product).
    var displayProduct: String {
        guard !sandboxName.isEmpty else { return product }
        return product.isEmpty ? "(sandbox \(sandboxName))" : "\(product) (sandbox \(sandboxName))"
    }
}

/// Pure decoding shared by the gateway client and focused Swift harnesses.
/// Keeping JSON coercion here prevents view code from reinterpreting the wire
/// format and mirrors the TUI's `AIUsageSignal.from_mapping` boundary.
enum AISignalDecoding {
    /// Decode array members independently. A single malformed compatible-
    /// gateway row must not erase every valid discovery signal in the batch.
    static func signalMappings(from raw: Any?) -> [[String: Any]] {
        (raw as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    static func decode(_ raw: [String: Any]) -> AISignal {
        let component = nonemptyDictionary(raw["component"])
        let model = decodeModel(nonemptyDictionary(raw["model"]))
        let runtime = decodeRuntime(nonemptyDictionary(raw["runtime"]))
        let presenceBand = string(raw["presence_band"])
        let presenceAxisReported = AIPresenceAxis.wasReported(
            rawScore: raw["presence_score"],
            band: presenceBand
        )

        return AISignal(
            state: string(raw["state"]),
            product: string(raw["product"]),
            vendor: string(raw["vendor"]),
            category: string(raw["category"]),
            detector: string(raw["detector"]),
            version: string(component?["version"]).nonEmpty ?? string(raw["version"]),
            ecosystem: string(component?["ecosystem"]),
            componentName: string(component?["name"]),
            source: string(raw["source"]),
            confidence: AIConfidence.normalize(raw["confidence"]),
            identityScore: AIConfidence.normalize(raw["identity_score"]),
            identityBand: string(raw["identity_band"]),
            presenceScore: AIConfidence.normalize(raw["presence_score"]),
            presenceBand: presenceBand,
            presenceAxisReported: presenceAxisReported,
            firstSeen: DCDates.parse(raw["first_seen"]),
            lastSeen: DCDates.parse(raw["last_seen"]),
            lastActive: DCDates.parse(raw["last_active_at"]),
            name: string(raw["name"]),
            supportedConnector: string(raw["supported_connector"]),
            signalID: string(raw["signal_id"]).nonEmpty ?? string(raw["id"]),
            signatureID: string(raw["signature_id"]),
            model: model,
            runtime: runtime,
            evidenceTypes: stringList(raw["evidence_types"]),
            skillEvidence: DiscoveredSkillInventory.decodeEvidence(raw["evidence"]),
            partial: (raw["partial"] as? Bool) == true,
            coverageReason: string(raw["coverage_reason"]),
            sandboxName: string(raw["sandbox_name"]),
            claudeDesktopSummary: desktopSummary(nonemptyDictionary(raw["claude_desktop"]))
        )
    }

    /// ClaudeDesktopInfo.summary. A detector that cannot verify Cowork must
    /// not be read as evidence that it is off (including JSON 0 or 1).
    private static func desktopSummary(_ raw: [String: Any]?) -> String {
        guard let raw else { return "" }
        func flag(_ key: String) -> Bool? {
            guard let number = raw[key] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
            return number.boolValue
        }
        let version = string(raw["version"]).nonEmpty ?? "installed"
        var parts = [flag("installed") == true ? "App \(version)" : "App not found"]
        if let deployment = ["1p": "Claude account", "3p": "Third-party inference"][string(raw["deployment"])] {
            parts.append(deployment)
        }
        if let engine = string(raw["engine_version"]).nonEmpty { parts.append("Engine \(engine)") }
        if let enabled = flag("cowork_enabled") {
            let source = string(raw["cowork_enabled_source"])
            parts.append("Cowork \(enabled ? "on" : "off")" + (source.isEmpty ? "" : " (\(source))"))
        } else {
            parts.append("Cowork unknown")
        }
        if flag("vm_bundle_present") == true {
            let bytes = (raw["vm_bundle_bytes"] as? NSNumber)?.int64Value ?? 0
            parts.append(bytes > 0 ? "VM bundle \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))" : "VM bundle present")
        } else {
            parts.append("No VM bundle")
        }
        let plugins = (raw["cowork_plugins"] as? [String] ?? []).filter { !$0.isEmpty }
        if !plugins.isEmpty { parts.append("Plugins " + plugins.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private static func decodeModel(_ raw: [String: Any]?) -> AIUsageModel? {
        AIUsageModel.fromMapping(raw)
    }

    private static func decodeRuntime(_ raw: [String: Any]?) -> AIUsageRuntime? {
        guard let raw else { return nil }
        return AIUsageRuntime(
            pid: Int(clamping: AIUsageValueDecoding.nonnegativeInt64(raw["pid"])),
            ppid: Int(clamping: AIUsageValueDecoding.nonnegativeInt64(raw["ppid"])),
            startedAt: DCDates.parse(raw["started_at"]),
            uptimeSeconds: AIUsageValueDecoding.nonnegativeInt64(raw["uptime_sec"]),
            user: string(raw["user"]),
            command: string(raw["comm"])
        )
    }

    private static func nonemptyDictionary(_ raw: Any?) -> [String: Any]? {
        guard let value = raw as? [String: Any], !value.isEmpty else { return nil }
        return value
    }

    private static func string(_ raw: Any?) -> String {
        raw as? String ?? ""
    }

    private static func stringList(_ raw: Any?) -> [String] {
        if let value = raw as? String { return value.isEmpty ? [] : [value] }
        return (raw as? [Any])?.compactMap { $0 as? String } ?? []
    }
}

/// Grouped product row — exact port of the TUI's AIDiscoveryRow (_rebuild()).
struct AIDiscoveryRow: Identifiable, Sendable, Hashable {
    var state: String
    var product: String
    var vendor: String
    var ecosystem: String
    var component: String
    var version: String
    var model: String
    var modelStatuses: [String]
    var modelFormats: [String]
    var categories: [String]
    var detectors: [String]
    var count: Int
    var identityScore: Double
    var identityBand: String
    var presenceScore: Double
    var presenceBand: String
    var lastActive: Date?
    var signals: [AISignal]

    /// Length-prefix every user-controlled field so embedded separators cannot
    /// make two different rows share a SwiftUI selection identity.
    var id: String {
        [state, product, vendor, ecosystem, component, version, model]
            .map { "\($0.utf8.count):\($0)" }
            .joined()
    }

    var maxConfidence: Double { signals.map(\.confidence).max() ?? 0 }

    var componentLabel: String {
        if !ecosystem.isEmpty, !component.isEmpty { return "\(component) (\(ecosystem))" }
        return component
    }
}

struct AIModelDiscoveryRowID: Sendable, Hashable {
    var normalizedModelID: String
}

enum AIModelModality: String, CaseIterable, Identifiable, Sendable {
    case generative
    case speech
    case vision
    case embedding
    case audio
    case unknown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .generative: "Generative"
        case .speech: "Speech"
        case .vision: "Vision"
        case .embedding: "Embedding"
        case .audio: "Audio"
        case .unknown: "Unknown"
        }
    }

    static func classify(_ raw: String) -> AIModelModality {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "generative", "text", "chat", "language", "llm": .generative
        case "speech", "speech_to_text", "speech-to-text", "stt", "transcription": .speech
        case "vision", "image", "computer_vision", "computer-vision": .vision
        case "embedding", "embeddings": .embedding
        case "audio": .audio
        default: .unknown
        }
    }
}

enum AIModelRelevance: String, CaseIterable, Identifiable, Sendable {
    case primary
    case supporting
    case embedded
    case unknown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .primary: "Primary"
        case .supporting: "Supporting"
        case .embedded: "Embedded"
        case .unknown: "Unknown"
        }
    }

    static func classify(_ raw: String) -> AIModelRelevance {
        AIModelRelevance(
            rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        ) ?? .unknown
    }
}

enum AIModelModalityFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case generative
    case speech
    case vision
    case embedding
    case audio
    case unknown

    var id: String { rawValue }

    var displayName: String {
        self == .all
            ? "All Modalities"
            : (AIModelModality(rawValue: rawValue)?.displayName ?? AIModelModality.unknown.displayName)
    }

    var modality: AIModelModality? { AIModelModality(rawValue: rawValue) }
}

enum AIModelRelevanceFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case primary
    case supporting
    case embedded
    case unknown

    var id: String { rawValue }

    var displayName: String {
        self == .all
            ? "All Relevance"
            : (AIModelRelevance(rawValue: rawValue)?.displayName ?? AIModelRelevance.unknown.displayName)
    }

    var relevance: AIModelRelevance? { AIModelRelevance(rawValue: rawValue) }
}

/// A model-centric row aggregated across artifact, API, and runtime sources.
struct AIModelDiscoveryRow: Identifiable, Sendable, Hashable {
    var state: String
    var modelID: String
    var statuses: [String]
    var formats: [String]
    var providers: [String]
    var products: [String]
    var vendors: [String]
    var detectors: [String]
    var count: Int
    var provenance: AIModelProvenance?
    var lastActive: Date?
    var signals: [AISignal]

    var id: AIModelDiscoveryRowID {
        AIModelDiscoveryRowID(
            normalizedModelID: AIDiscoveryGrouping.normalizedModelID(modelID)
        )
    }

    var maxSizeBytes: Int64 { signals.compactMap(\.model).map(\.sizeBytes).max() ?? 0 }
    var isPinned: Bool { signals.compactMap(\.model).contains { $0.pinned } }
    var maxConfidence: Double { signals.map(\.confidence).max() ?? 0 }

    var ownerApplications: [String] {
        uniqueModelValues { $0.ownerApplication }
    }

    var modalities: [AIModelModality] {
        let values = signals.compactMap(\.model).map { AIModelModality.classify($0.modality) }
        let known = unique(values.filter { $0 != .unknown })
        return known.isEmpty ? [.unknown] : known
    }

    var relevances: [AIModelRelevance] {
        let values = signals.compactMap(\.model).map { AIModelRelevance.classify($0.relevance) }
        let known = unique(values.filter { $0 != .unknown })
        return known.isEmpty ? [.unknown] : known
    }

    /// Prefer the most actionable classification when artifact and runtime
    /// sources report the same model with different levels of context.
    var effectiveModality: AIModelModality {
        let preference: [AIModelModality] = [.generative, .speech, .vision, .embedding, .audio, .unknown]
        let available = modalities
        return preference.first(where: { available.contains($0) }) ?? .unknown
    }

    var effectiveRelevance: AIModelRelevance {
        let preference: [AIModelRelevance] = [.primary, .supporting, .embedded, .unknown]
        let available = relevances
        return preference.first(where: { available.contains($0) }) ?? .unknown
    }

    var reportedDiscoveryConfidence: Double? {
        signals.compactMap(\.model).compactMap(\.discoveryConfidence).max()
    }

    var hasLocalModelAPISignal: Bool {
        detectors.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare("model_api") == .orderedSame
        }
    }

    var hasLocalModelAPISignalWithoutDiscoveryConfidence: Bool {
        signals.contains { signal in
            signal.detector.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare("model_api") == .orderedSame
                && signal.model?.discoveryConfidence == nil
        }
    }

    var hasModelClassificationMetadata: Bool {
        signals.contains { signal in
            guard let model = signal.model else { return false }
            return model.discoveryConfidence != nil
                || !model.ownerApplication.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !model.relevance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// New gateways report model-specific confidence. For display and older
    /// gateway compatibility, fall back to the strongest signal score.
    var effectiveDiscoveryConfidence: Double {
        reportedDiscoveryConfidence ?? maxConfidence
    }

    var confidenceDisplayLabel: String {
        if reportedDiscoveryConfidence == nil, hasLocalModelAPISignal {
            return "API"
        }
        let percent = AIConfidence.percent(
            effectiveDiscoveryConfidence,
            roundingRule: .toNearestOrAwayFromZero
        )
        return reportedDiscoveryConfidence == nil ? "\(percent)% signal" : "\(percent)%"
    }

    var confidenceAccessibilityLabel: String {
        if reportedDiscoveryConfidence == nil, hasLocalModelAPISignal {
            return "Local model API; discovery confidence not reported"
        }
        let percent = AIConfidence.percent(
            effectiveDiscoveryConfidence,
            roundingRule: .toNearestOrAwayFromZero
        )
        let source = reportedDiscoveryConfidence == nil ? "Signal" : "Discovery"
        return "\(source) confidence \(percent) percent"
    }

    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let provenanceParts = provenance.map {
            [$0.publisher, $0.countryCode, $0.countryDisplay, $0.rootModel, $0.quantization,
             $0.derivation, $0.source, $0.confidence] + $0.baseModels
        } ?? []
        var parts = [state, modelID]
        parts.append(contentsOf: statuses)
        parts.append(contentsOf: formats)
        parts.append(contentsOf: providers)
        parts.append(contentsOf: products)
        parts.append(contentsOf: vendors)
        parts.append(contentsOf: detectors)
        parts.append(contentsOf: ownerApplications)
        let modelModalities = modalities
        let modelRelevances = relevances
        parts.append(contentsOf: modelModalities.map(\.rawValue))
        parts.append(contentsOf: modelRelevances.map(\.rawValue))
        parts.append(contentsOf: provenanceParts)
        return parts.joined(separator: " ").localizedCaseInsensitiveContains(query)
    }

    private func uniqueModelValues(_ value: (AIUsageModel) -> String) -> [String] {
        var seen = Set<String>()
        return signals.compactMap(\.model).compactMap { model in
            let candidate = value(model).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.isEmpty else { return nil }
            let key = candidate.folding(
                options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX")
            ).lowercased()
            guard seen.insert(key).inserted else { return nil }
            return candidate
        }
    }

    private func unique<Value: Hashable>(_ values: [Value]) -> [Value] {
        var seen = Set<Value>()
        return values.filter { seen.insert($0).inserted }
    }
}

/// Durable UI filtering semantics kept independent of SwiftUI so focused
/// tests can pin the default safety/noise policy.
struct AIModelDiscoveryFilter: Sendable, Hashable {
    static let focusedMinimumConfidence = 0.8

    var showAllModels: Bool = false
    var modality: AIModelModalityFilter = .all
    var relevance: AIModelRelevanceFilter = .all

    /// Older gateways do not provide enough metadata to separate primary
    /// models from embedded artifacts. Match the TUI by preserving the
    /// historical all-model scope only when the entire snapshot is legacy.
    /// Explicit modality/relevance choices remain active because `includes`
    /// applies them even when `showAllModels` is true.
    func preservingLegacySnapshot(_ rows: [AIModelDiscoveryRow]) -> Self {
        guard !rows.isEmpty,
              !rows.contains(where: \.hasModelClassificationMetadata)
        else { return self }
        var compatible = self
        compatible.showAllModels = true
        return compatible
    }

    func includes(_ row: AIModelDiscoveryRow) -> Bool {
        if !showAllModels {
            let unqualifiedLocalAPI = row.hasLocalModelAPISignalWithoutDiscoveryConfidence
            if !unqualifiedLocalAPI {
                if let reportedConfidence = row.reportedDiscoveryConfidence {
                    guard reportedConfidence >= Self.focusedMinimumConfidence else { return false }
                } else if !row.hasLocalModelAPISignal {
                    guard row.maxConfidence >= Self.focusedMinimumConfidence else { return false }
                }

                // The recommended classification scope applies only while neither
                // picker expresses user intent. Once either picker is explicit,
                // its `.all` peer means unrestricted, so choosing Speech alone can
                // reveal supporting speech models such as Superwhisper.
                if modality == .all, relevance == .all {
                    switch row.effectiveRelevance {
                    case .primary:
                        break
                    case .supporting:
                        let ownerAttributed = !row.ownerApplications.isEmpty
                        let supportingModalities: Set<AIModelModality> = [
                            .speech, .audio, .vision, .embedding,
                        ]
                        guard ownerAttributed,
                              supportingModalities.contains(row.effectiveModality)
                        else { return false }
                    case .embedded, .unknown:
                        return false
                    }
                }
            }
        }
        if let requestedModality = modality.modality,
           !row.modalities.contains(requestedModality) {
            return false
        }
        if let requestedRelevance = relevance.relevance,
           !row.relevances.contains(requestedRelevance) {
            return false
        }
        return true
    }
}

enum AIDiscoveryGrouping {
    static let detailSignalLimit = 50

    private struct GroupKey: Hashable {
        var state: String
        var product: String
        var vendor: String
        var ecosystem: String
        var component: String
        var version: String
        var model: String
        /// What a sandbox holds is its own row, never folded into the same
        /// product on this machine.
        var sandbox: String
    }

    /// TUI state_weight(): new < changed < active < seen < gone < other.
    static func stateWeight(_ state: String) -> Int {
        switch state.trimmingCharacters(in: .whitespaces).lowercased() {
        case "new": 0
        case "changed": 1
        case "active": 2
        case "seen": 3
        case "gone": 4
        default: 9
        }
    }

    /// TUI format_csv_truncated(items, 2) → "a, b (+3)".
    static func csvTruncated(_ items: [String], limit: Int = 2) -> String {
        guard !items.isEmpty else { return "" }
        guard limit > 0, limit < items.count else { return items.joined(separator: ", ") }
        return items.prefix(limit).joined(separator: ", ") + " (+\(items.count - limit))"
    }

    /// TUI format_confidence(): "band (NN%)".
    static func formatConfidence(score: Double, band: String) -> String {
        let band = band.trimmingCharacters(in: .whitespaces)
        let normalizedScore = AIConfidence.clampedUnit(score)
        if band.isEmpty && normalizedScore == 0 { return "" }
        let pct = AIConfidence.percent(normalizedScore, roundingRule: .toNearestOrAwayFromZero)
        return band.isEmpty ? "\(pct)%" : "\(band) (\(pct)%)"
    }

    static func hasModels(in rows: [AIDiscoveryRow]) -> Bool {
        rows.contains { !$0.model.isEmpty }
    }

    /// TUI `_apply_filter`: model identity participates in search, while
    /// status/format remain presentation-only aggregate columns.
    static func matches(_ row: AIDiscoveryRow, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        let haystack = ([
            row.state, row.product, row.vendor, row.ecosystem, row.component,
            row.version, row.model, row.identityBand, row.presenceBand,
        ] + row.categories + row.detectors).joined(separator: " ").lowercased()
        return haystack.contains(query.lowercased())
    }

    static func signalIdentifier(_ signal: AISignal) -> String {
        for candidate in [signal.signatureID, signal.name, signal.signalID] {
            let value = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return "(unknown)"
    }

    static func modelDetail(_ model: AIUsageModel) -> String {
        let modelID = model.id.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "(unknown)"
        var parts = ["model: id=\(modelID)"]
        for (label, value) in [
            ("status", model.status), ("format", model.format),
            ("provider", model.provider),
            ("recipe", model.recipe), ("modality", model.modality),
            ("relevance", model.relevance), ("owner", model.ownerApplication),
            ("device", model.device),
        ] {
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { parts.append("\(label)=\(value)") }
        }
        if let confidence = model.discoveryConfidence {
            let percentage = AIConfidence.percent(
                confidence,
                roundingRule: .toNearestOrAwayFromZero
            )
            parts.append("discovery_confidence=\(percentage)%")
        }
        if model.sizeBytes > 0 { parts.append("size_bytes=\(model.sizeBytes)") }
        if model.pinned { parts.append("pinned=true") }
        return parts.joined(separator: " ")
    }

    static func runtimeDetail(_ runtime: AIUsageRuntime) -> String {
        runtimeDetail(runtime, sandboxName: "", now: Date())
    }

    static func runtimeDetail(_ runtime: AIUsageRuntime, sandboxName: String, now: Date = Date()) -> String {
        guard runtime.pid > 0 else { return "" }
        var parts = ["runtime: pid=\(runtime.pid)"]
        let user = runtime.user.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty { parts.append("user=\(user)") }
        var uptime = runtime.uptimeSeconds
        if !sandboxName.isEmpty, let startedAt = runtime.startedAt,
           let elapsed = safeElapsedSeconds(from: startedAt, to: now) {
            // A sandbox's uptime_sec is as of the sandbox's last read, and
            // the process was running then: count from its start (GAP-0392).
            uptime = now >= startedAt ? elapsed : 0
        }
        if uptime > 0 {
            parts.append("up=\(humanizeDuration(seconds: uptime))")
        }
        let command = runtime.command.trimmingCharacters(in: .whitespacesAndNewlines)
        if !command.isEmpty { parts.append("comm=\(command)") }
        return parts.joined(separator: " ")
    }

    static func activityDetail(_ signal: AISignal, now: Date = Date()) -> String {
        if let lastActive = signal.lastActive,
           let seconds = safeElapsedSeconds(from: lastActive, to: now) {
            return "last active: \(humanizeDuration(seconds: seconds)) ago"
        }
        if let lastSeen = signal.lastSeen,
           let seconds = safeElapsedSeconds(from: lastSeen, to: now) {
            return "last seen: \(humanizeDuration(seconds: seconds)) ago"
        }
        return ""
    }

    static func humanizeDuration(seconds rawSeconds: Int64) -> String {
        let seconds = max(rawSeconds, 0)
        if seconds < 1 { return "0s" }
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 {
            let remainder = minutes - hours * 60
            return remainder == 0 ? "\(hours)h" : "\(hours)h\(remainder)m"
        }
        let days = hours / 24
        let remainder = hours % 24
        return remainder == 0 ? "\(days)d" : "\(days)d\(remainder)h"
    }

    private static func safeElapsedSeconds(from date: Date, to now: Date) -> Int64? {
        let delta = abs(now.timeIntervalSince(date))
        guard let seconds = DCSafeNumbers.intTruncating(delta) else { return nil }
        return Int64(exactly: seconds)
    }

    /// Port of AIDiscoveryPanelModel._rebuild(): group by
    /// (state, product, vendor, ecosystem, component, version, model ID);
    /// aggregate unique values in first-seen order; sort by state weight,
    /// count descending, product, then model ID.
    static func rows(from signals: [AISignal]) -> [AIDiscoveryRow] {
        var groups: [GroupKey: AIDiscoveryRow] = [:]
        var order: [GroupKey] = []
        for signal in signals {
            let modelID = signal.model?.id ?? ""
            let key = GroupKey(
                state: signal.state,
                product: signal.product,
                vendor: signal.vendor,
                ecosystem: signal.ecosystem.lowercased(),
                component: signal.componentName.lowercased(),
                version: signal.version,
                model: modelID,
                sandbox: signal.sandboxName
            )
            var row = groups[key] ?? AIDiscoveryRow(
                state: signal.state, product: signal.displayProduct, vendor: signal.vendor,
                ecosystem: signal.ecosystem, component: signal.componentName,
                version: signal.version, model: modelID, modelStatuses: [], modelFormats: [],
                categories: [], detectors: [], count: 0,
                identityScore: 0, identityBand: "", presenceScore: 0, presenceBand: "",
                lastActive: nil, signals: []
            )
            if groups[key] == nil { order.append(key) }
            row.count += 1
            row.signals.append(signal)
            if !signal.category.isEmpty, !row.categories.contains(signal.category) {
                row.categories.append(signal.category)
            }
            if !signal.detector.isEmpty, !row.detectors.contains(signal.detector) {
                row.detectors.append(signal.detector)
            }
            if let model = signal.model {
                if !model.status.isEmpty, !row.modelStatuses.contains(model.status) {
                    row.modelStatuses.append(model.status)
                }
                if !model.format.isEmpty, !row.modelFormats.contains(model.format) {
                    row.modelFormats.append(model.format)
                }
            }
            if row.identityBand.isEmpty, !signal.identityBand.isEmpty {
                row.identityBand = signal.identityBand
                row.identityScore = signal.identityScore
            }
            if row.presenceBand.isEmpty, !signal.presenceBand.isEmpty {
                row.presenceBand = signal.presenceBand
                row.presenceScore = signal.presenceScore
            }
            if let active = signal.lastActive, row.lastActive.map({ active > $0 }) ?? true {
                row.lastActive = active
            }
            groups[key] = row
        }
        return order.enumerated().compactMap { offset, key in
            groups[key].map { (offset, $0) }
        }.sorted { lhs, rhs in
            let lhsKey = (stateWeight(lhs.1.state), -lhs.1.count, lhs.1.product, lhs.1.model)
            let rhsKey = (stateWeight(rhs.1.state), -rhs.1.count, rhs.1.product, rhs.1.model)
            return lhsKey == rhsKey ? lhs.0 < rhs.0 : lhsKey < rhsKey
        }.map(\.1)
    }
}

extension AIDiscoveryGrouping {

    /// Collapse case variants of the same local-model ID across file, API, and
    /// runtime detectors, surfacing the most actionable lifecycle state.
    static func modelRows(from signals: [AISignal]) -> [AIModelDiscoveryRow] {
        var groups: [AIModelDiscoveryRowID: AIModelDiscoveryRow] = [:]
        var order: [AIModelDiscoveryRowID] = []
        for signal in signals {
            guard signal.category == "local_model",
                  let model = signal.model
            else { continue }
            let modelID = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !modelID.isEmpty else { continue }
            let key = AIModelDiscoveryRowID(
                normalizedModelID: normalizedModelID(modelID)
            )
            var row = groups[key] ?? AIModelDiscoveryRow(
                state: signal.state,
                modelID: modelID,
                statuses: [], formats: [], providers: [], products: [], vendors: [], detectors: [],
                count: 0, provenance: nil, lastActive: nil, signals: []
            )
            if groups[key] == nil { order.append(key) }
            if stateWeight(signal.state) < stateWeight(row.state) {
                row.state = signal.state
            }
            row.count += 1
            row.signals.append(signal)
            appendUnique(model.status, to: &row.statuses)
            appendUnique(model.format, to: &row.formats)
            appendUnique(model.provider, to: &row.providers)
            appendUnique(signal.product, to: &row.products)
            appendUnique(signal.vendor, to: &row.vendors)
            appendUnique(signal.detector, to: &row.detectors)
            if prefersModelProvenance(model.provenance, over: row.provenance) {
                let provenance = model.provenance
                row.provenance = provenance
            }
            if let active = signal.lastActive, row.lastActive.map({ active > $0 }) ?? true {
                row.lastActive = active
            }
            groups[key] = row
        }
        return order.compactMap { groups[$0] }.sorted {
            (stateWeight($0.state), normalizedModelID($0.modelID))
                < (stateWeight($1.state), normalizedModelID($1.modelID))
        }
    }

    static func normalizedModelID(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).lowercased()
    }

    private static func appendUnique(_ value: String, to values: inout [String]) {
        guard !value.isEmpty, !values.contains(value) else { return }
        values.append(value)
    }

    private static func prefersModelProvenance(
        _ candidate: AIModelProvenance?,
        over current: AIModelProvenance?
    ) -> Bool {
        guard let candidate else { return false }
        guard let current else { return true }
        let confidenceRank = ["low": 1, "medium": 2, "high": 3]
        func score(_ provenance: AIModelProvenance) -> (Int, Int) {
            let populated = [
                !provenance.publisher.isEmpty,
                !provenance.countryCode.isEmpty,
                !provenance.rootModel.isEmpty,
                !provenance.baseModels.isEmpty,
                !provenance.quantization.isEmpty,
                !provenance.derivation.isEmpty,
                !provenance.source.isEmpty,
            ].filter { $0 }.count
            return (confidenceRank[provenance.confidence.lowercased(), default: 0], populated)
        }
        return score(candidate) > score(current)
    }
}


/// TUI-equivalent ordering and evidence deduplication for the Overview card.
/// The card is explicitly agent-only; local models stay visible in the full
/// AI Discovery table and never consume its eight-row agent cap.
enum AIOverviewGrouping {
    private struct OverviewKey: Hashable {
        var kind: String
        var value: String
    }

    static func agentSignals(from signals: [AISignal]) -> [AISignal] {
        signals.filter { $0.category != "local_model" }
    }

    static func summaryParts(
        from signals: [AISignal],
        lastScan: Date?,
        privacyMode: String,
        now: Date = Date()
    ) -> [String] {
        let agents = agentSignals(from: signals)
        let states = agents.map {
            $0.state.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        var parts = ["\(states.filter { $0 != "gone" }.count) active"]
        let newCount = states.filter { $0 == "new" }.count
        let changedCount = states.filter { $0 == "changed" }.count
        let goneCount = states.filter { $0 == "gone" }.count
        if newCount != 0 { parts.append("\(newCount) new") }
        if changedCount != 0 { parts.append("\(changedCount) changed") }
        if goneCount != 0 { parts.append("\(goneCount) gone") }
        if let lastScan { parts.append("scanned \(formatScanAge(lastScan, now: now))") }
        if let mode = trimmed(privacyMode).nonEmpty { parts.append("mode \(mode)") }
        return parts
    }

    static func sortedSignals(_ signals: [AISignal]) -> [AISignal] {
        signals.enumerated().sorted { lhsEntry, rhsEntry in
            let lhs = lhsEntry.element
            let rhs = rhsEntry.element
            let lhsState = stateRank(lhs.state)
            let rhsState = stateRank(rhs.state)
            if lhsState != rhsState { return lhsState < rhsState }

            let lhsModel = lhs.model?.status == "loaded" ? 0 : 1
            let rhsModel = rhs.model?.status == "loaded" ? 0 : 1
            if lhsModel != rhsModel { return lhsModel < rhsModel }
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }

            let lhsSeen = lhs.lastSeen?.timeIntervalSince1970 ?? 0
            let rhsSeen = rhs.lastSeen?.timeIntervalSince1970 ?? 0
            if lhsSeen != rhsSeen { return lhsSeen > rhsSeen }
            let lhsName = displayName(lhs).lowercased()
            let rhsName = displayName(rhs).lowercased()
            return lhsName == rhsName ? lhsEntry.offset < rhsEntry.offset : lhsName < rhsName
        }.map(\.element)
    }

    static func uniqueSignals(_ signals: [AISignal]) -> [AISignal] {
        var seen = Set<OverviewKey>()
        var rows: [AISignal] = []
        for signal in signals {
            guard seen.insert(key(for: signal)).inserted else { continue }
            rows.append(signal)
        }
        return rows
    }

    static func displayName(_ signal: AISignal) -> String {
        for candidate in [
            signal.model?.id ?? "", signal.name, signal.product,
            signal.signatureID, signal.signalID,
        ] {
            let value = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return value }
        }
        return "(unknown)"
    }

    static func displayVendor(_ signal: AISignal) -> String {
        let vendor = trimmed(signal.vendor).nonEmpty ?? trimmed(signal.category).nonEmpty ?? "-"
        var label = signal.version.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            .map { "\(vendor) \($0)" } ?? vendor
        if let connector = trimmed(signal.supportedConnector).nonEmpty {
            label += " (\(connector))"
        }
        if let model = signal.model {
            let details = [trimmed(model.status), trimmed(model.format)].filter { !$0.isEmpty }
            if !details.isEmpty { label += " (\(details.joined(separator: ", ")))" }
        }
        return label
    }

    static func rowID(_ signal: AISignal) -> String {
        let identity = key(for: signal)
        return [identity.kind, identity.value]
            .map { "\($0.utf8.count):\($0)" }
            .joined()
    }

    private static func stateRank(_ state: String) -> Int {
        switch trimmed(state).lowercased() {
        case "new": 0
        case "changed": 1
        case "active", "": 2
        case "gone": 3
        default: 4
        }
    }

    private static func formatScanAge(_ date: Date, now: Date) -> String {
        let delta = now.timeIntervalSince(date)
        guard delta.isFinite else { return "-" }
        if delta < 0 { return "now" }
        guard let seconds = DCSafeNumbers.intTruncating(delta) else { return "-" }
        if seconds < 60 { return "\(seconds)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h ago" }
        return "\(hours / 24)d ago"
    }

    private static func key(for signal: AISignal) -> OverviewKey {
        if let connector = trimmed(signal.supportedConnector).nonEmpty {
            return OverviewKey(kind: "connector", value: connector.lowercased())
        }
        let ecosystem = trimmed(signal.ecosystem).lowercased()
        let component = trimmed(signal.componentName).lowercased()
        if !ecosystem.isEmpty || !component.isEmpty {
            return OverviewKey(kind: "component", value: identityValue([ecosystem, component]))
        }
        if let model = signal.model, let modelID = trimmed(model.id).nonEmpty {
            let provider = trimmed(model.provider).nonEmpty ?? trimmed(signal.vendor)
            return OverviewKey(
                kind: "model",
                value: identityValue([provider.lowercased(), modelID.lowercased()])
            )
        }
        return OverviewKey(
            kind: "display",
            value: identityValue([
                displayVendor(signal).lowercased(),
                displayName(signal).lowercased(),
            ])
        )
    }

    private static func identityValue(_ fields: [String]) -> String {
        fields.map { "\($0.utf8.count):\($0)" }.joined()
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Inventory

enum InventoryCategory: String, CaseIterable, Identifiable {
    case agents = "Agents", mcps = "MCPs", plugins = "Plugins",
         skills = "Skills", tools = "Tools", memories = "Memories", providers = "Models", idePlugins = "IDE Plugins"
    var id: String { rawValue }
}

struct InventoryField: Identifiable, Sendable, Hashable {
    var label: String
    var value: String
    var id: String { label }
}

struct InventoryItem: Identifiable, Sendable {
    var category: InventoryCategory
    var name: String
    var version: String
    var path: String
    var detail: String
    var connector: String = ""
    var verdict: String = ""   // aibom policy_verdict (rejected/approved/unscanned/…)
    var status: String = ""
    var fields: [InventoryField] = []
    var id: String { "\(category.rawValue)/\(connector)/\(name)/\(path)" }
}

struct InventoryConnectorSummary: Identifiable, Sendable {
    var connector: String
    var version: String
    var generatedAt: String
    var home: String
    var config: String
    var live: Bool
    var errors: Int
    var counts: [InventoryCategory: Int]
    /// The TUI's Summary rows for this connector's snapshot
    /// (inventory_state.summary_table_rows), shown in the inspector.
    var details: [InventoryField] = []
    var id: String { connector.isEmpty ? "default" : connector }

    var total: Int { counts.values.reduce(0, +) }
}

// MARK: - Registries

struct RegistrySource: Identifiable, Sendable, Hashable {
    var id: String
    var kind: String
    var content: String
    var url: String
    var authEnv: String
    var enabled: Bool
    var lastSync: String
    var lastStatus: String
    var fetchedAt: String = ""
    var publisher: String = ""
    var entryCount: Int = 0
    var cleanCount: Int = 0
    var warningCount: Int = 0
    var blockedCount: Int = 0
    var errorCount: Int = 0
    /// Entries an operator rejected (registry_cache.SourceIndex.rejected_count).
    var rejectedCount: Int = 0
    var indexError: String?
}

struct RegistryEntry: Identifiable, Sendable, Hashable {
    var sourceID: String
    var type: String
    var name: String
    var status: String
    var severity: String
    var findings: Int
    var approved: Bool
    var rejected: Bool
    var transport: String
    var command: String
    var arguments: [String]
    var url: String
    var sourceURL: String
    /// Why the entry's scan failed (`error` of a verdict row, runtime 1.0.13
    /// registry_cache.RegistryEntryRow.error); shown display-safe.
    var error: String = ""

    var id: String { "\(sourceID)/\(type)/\(name)/\(location)" }

    var approvalMarker: String {
        if approved { return "Approved" }
        if rejected { return "Rejected" }
        return "Unreviewed"
    }

    var location: String {
        if !url.isEmpty { return url }
        if !command.isEmpty { return command }
        return sourceURL
    }
}

struct RegistrySnapshot: Sendable {
    var sources: [RegistrySource] = []
    var entries: [RegistryEntry] = []
}

// MARK: - Doctor

struct DoctorCheck: Identifiable, Sendable {
    enum Result: String { case pass, warn, fail }
    var name: String
    var result: Result
    var detail: String
    var id: String { name }
}

// MARK: - Gateway errors

enum GatewayError: LocalizedError {
    case offline
    case unauthorized
    case degraded(status: Int, body: String)
    case timeout
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .offline: "Gateway unreachable — is the DefenseClaw gateway running?"
        case .unauthorized: "Gateway token rejected. The token in config.yaml may have been rotated."
        case .degraded(let status, let body):
            if let message = GatewayErrorBody.userFacingMessage(status: status, body: body) {
                message
            } else if status == 502 {
                "The gateway could not reach the connector agent (HTTP 502). Skill and tool catalogs need a running OpenClaw agent."
            } else {
                "Gateway error (HTTP \(status))."
            }
        case .timeout: "Gateway request timed out."
        case .badResponse(let why): "Unexpected gateway response: \(why)"
        }
    }
}

enum GatewayErrorBody {
    static func userFacingMessage(status: Int, body: String) -> String? {
        if let sandbox = sandboxMessage(body: body) { return sandbox }
        guard status == 503,
              let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["error"] as? String,
              message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == "ai discovery disabled"
        else {
            return nil
        }
        return "AI Discovery is disabled. Enable it before starting a scan."
    }
    /// The sandbox API's {"code","error"} refusal sentence; admin refusals
    /// start with the organization-policy sentence (sandboxapi.AdminMessage).
    static func sandboxMessage(body: String) -> String? {
        // sandboxapi/errors.go Code*: every code a daemon answers with.
        // backend_unsupported and rule_unenforceable came with the sandbox
        // backends (runtime 1.0.12); unsynced and needs_copy are the stop
        // and run refusals of a MicroVM gateway.
        let codes: Set<String> = [
            "disabled", "unavailable", "invalid_request", "not_found", "conflict", "unsynced", "needs_copy",
            "admin_violation", "policy_violation", "pack_invalid", "backend_unsupported", "rule_unenforceable",
            "image_unavailable", "policy_rejected", "upstream_error", "internal",
        ]
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = object["code"] as? String, codes.contains(code),
              let message = object["error"] as? String, !message.isEmpty
        else { return nil }
        let violation = object["violation"] as? [String: Any]
        let admin = code == "admin_violation" || (violation?["admin"] as? Bool) == true
        let prefix = "blocked by your organization's DefenseClaw policy"
        return admin && !message.contains(prefix) ? "\(prefix): \(message)" : message
    }
}

// MARK: - Shared helpers

enum ConnectorAttribution {
    /// Extract the `connector=<name>` value from an audit event's kv details
    /// (matches the TUI's parse_kv_details(...).get("connector")).
    static func fromDetails(_ details: String) -> String {
        guard let range = details.range(of: "connector=") else { return "" }
        return String(details[range.upperBound...].prefix { !$0.isWhitespace && $0 != "," })
    }

    /// Hook scan targets are "<connector>:<event>" (e.g. "claudecode:PostToolUse"),
    /// so the connector is the prefix before the first colon. Filesystem-path
    /// targets ("/Users/…") and URLs are connector-agnostic and return "".
    static func fromTarget(_ target: String) -> String {
        guard !target.contains("/"), let colon = target.firstIndex(of: ":") else { return "" }
        let prefix = String(target[..<colon])
        // A bare connector token: letters/digits/_/- only (rules out schemes
        // and hosts, which carry dots or aren't followed by an event name).
        guard !prefix.isEmpty,
              prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
        else { return "" }
        return prefix
    }
}

enum ActiveConnectorRoster {
    /// Configured names lead, then live list entries, then the singular health
    /// primary connector. Matching is case-insensitive while preserving the
    /// spelling and order of the first occurrence.
    static func names(
        configured: [String],
        legacy: String?,
        live: [String],
        primary: String?
    ) -> [String] {
        var names = configured
        if names.isEmpty, let legacy = legacy?.nonEmpty {
            names.append(legacy)
        }

        var seen = Set(names.map { $0.lowercased() })
        for candidate in live + [primary].compactMap({ $0 }) {
            guard !candidate.isEmpty,
                  seen.insert(candidate.lowercased()).inserted else { continue }
            names.append(candidate)
        }
        return names
    }
}

enum DCDates {
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let isoNoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ raw: Any?) -> Date? {
        if let s = raw as? String {
            return iso.date(from: s) ?? isoNoFrac.date(from: s)
        }
        if let n = raw as? Double {
            guard n.isFinite else { return nil }
            // Heuristic: epoch seconds vs milliseconds.
            return Date(timeIntervalSince1970: n > 1e12 ? n / 1000 : n)
        }
        if let n = raw as? Int {
            return parse(Double(n))
        }
        return nil
    }

    /// `parse` for the timestamp shape the gateway writes on every audit
    /// row — `YYYY-MM-DDTHH:MM:SS[.fraction](Z|±HH:MM)` — without the
    /// formatter, which costs about 50 µs a call (a pulse reads a thousand
    /// rows). The result is the formatter's own: the fraction is cut to
    /// milliseconds. Any other text, and any out-of-range field, goes to
    /// `parse`, so the two never disagree.
    static func fastParse(_ raw: Any?) -> Date? {
        guard let text = raw as? String else { return parse(raw) }
        let bytes = Array(text.utf8)
        func digits(_ start: Int, _ count: Int) -> Int? {
            guard start + count <= bytes.count else { return nil }
            var out = 0
            for index in start..<(start + count) {
                guard bytes[index] >= 48, bytes[index] <= 57 else { return nil }
                out = out * 10 + Int(bytes[index] - 48)
            }
            return out
        }
        guard bytes.count >= 20,
              let year = digits(0, 4), bytes[4] == 45, let month = digits(5, 2), bytes[7] == 45,
              let day = digits(8, 2), bytes[10] == 84,
              let hour = digits(11, 2), bytes[13] == 58, let minute = digits(14, 2), bytes[16] == 58,
              let second = digits(17, 2),
              year >= 1970, year <= 9999, (1...12).contains(month), hour < 24, minute < 60, second < 60
        else { return parse(text) }
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day >= 1, day <= monthDays[month - 1] else { return parse(text) }
        var index = 19
        var milliseconds = 0
        if bytes[index] == 46 {
            index += 1
            var count = 0
            while index < bytes.count, bytes[index] >= 48, bytes[index] <= 57 {
                if count < 3 { milliseconds = milliseconds * 10 + Int(bytes[index] - 48) }
                count += 1
                index += 1
            }
            guard count > 0, count <= 9 else { return parse(text) }
            for _ in min(count, 3)..<3 { milliseconds *= 10 }
        }
        var offsetSeconds = 0
        guard index < bytes.count else { return parse(text) }
        if bytes[index] == 90 {
            guard index + 1 == bytes.count else { return parse(text) }
        } else if bytes[index] == 43 || bytes[index] == 45 {
            guard index + 6 == bytes.count, bytes[index + 3] == 58,
                  let hours = digits(index + 1, 2), let minutes = digits(index + 4, 2),
                  hours < 24, minutes < 60 else { return parse(text) }
            offsetSeconds = (hours * 3600 + minutes * 60) * (bytes[index] == 45 ? -1 : 1)
        } else {
            return parse(text)
        }
        // Days from the civil date (proleptic Gregorian).
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = shiftedYear / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        let seconds = days * 86_400 + hour * 3600 + minute * 60 + second - offsetSeconds
        return Date(timeIntervalSince1970: Double(seconds) + Double(milliseconds) / 1000)
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "never" }
        if abs(date.timeIntervalSinceNow) < 2 { return "just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f.localizedString(for: date, relativeTo: Date())
    }
}

extension Date {
    /// TUI STALENESS_WINDOW = 15 minutes.
    var isStale: Bool { Date().timeIntervalSince(self) > 15 * 60 }
}

// MARK: - Runtime 1.0.11 skill evidence

/// Allowlisted metadata from ai-usage evidence, never raw paths or manifest text.
struct DiscoveredSkillEvidence: Hashable, Sendable {
    var name: String
    var pathHash: String
    var origin: String
    var scope: String
    var location: String
    var contentHash: String
    var contentStatus: String
    var author: String
    var description: String
    var version: String
    var pluginID: String
    var pluginVersion: String
    var pluginAuthor: String
    var pluginEnabled: Bool?
    var manifestHash: String
    var manifestSize: Int?
}

struct DiscoveredSkillRow: Identifiable, Hashable {
    var id: String
    var product: String
    var connector: String
    var state: String
    var sandbox: String
    var partial: Bool
    var coverageReason: String
    var facts: DiscoveredSkillEvidence
    var searchText: String {
        [product, connector, sandbox, state, facts.name, facts.scope, facts.location,
         facts.contentStatus, facts.author, facts.description, facts.version,
         facts.pluginID, facts.pluginAuthor, facts.contentHash].joined(separator: " ")
    }
}

enum DiscoveredSkillInventory {
    static func decodeEvidence(_ value: Any?) -> [DiscoveredSkillEvidence] {
        guard let rows = value as? [Any] else { return [] }
        return rows.prefix(1024).compactMap { item in
            guard let row = item as? [String: Any], row["type"] as? String == "skill_entry" else { return nil }
            let facts = row["skill"] as? [String: Any] ?? [:]
            let plugin = facts["plugin"] as? [String: Any] ?? [:]
            let name = text(row["basename"])
            guard !name.isEmpty else { return nil }
            let scope = text(facts["scope"])
            let location = text(facts["location"])
            // Project paths are deliberately omitted by runtime. Never recover
            // an absolute path from raw_path or another evidence field.
            let safeLocation = scope != "project" && location.hasPrefix("~/")
                && !location.split(separator: "/").contains("..") ? location : ""
            return DiscoveredSkillEvidence(
                name: name, pathHash: text(row["path_hash"]),
                origin: (row["bundled"] as? Bool) == true ? "bundled" : text(row["origin"]),
                scope: scope, location: safeLocation,
                contentHash: hash(facts["content_hash"]), contentStatus: text(facts["content_status"]),
                author: text(facts["author"]), description: text(facts["description"]), version: text(facts["version"]),
                pluginID: text(plugin["id"]), pluginVersion: text(plugin["version"]),
                pluginAuthor: text(plugin["author"]), pluginEnabled: plugin["enabled"] as? Bool,
                manifestHash: hash(facts["manifest_hash"]), manifestSize: (facts["manifest_size"] as? Int).map { max(0, $0) }
            )
        }
    }

    static func rows(from signals: [AISignal]) -> [DiscoveredSkillRow] {
        var result: [DiscoveredSkillRow] = []
        var seen = Set<String>()
        for (signalIndex, signal) in signals.enumerated() {
            for facts in signal.skillEvidence {
                // Retain separate observations for products, sandbox and paths;
                // content hashes identify content, not individual installations.
                let identity = [signal.signalID.isEmpty ? "row-\(signalIndex)" : signal.signalID,
                                signal.product, signal.sandboxName, facts.pathHash, facts.name, facts.pluginID]
                let id = identity.map { "\($0.utf8.count):\($0)" }.joined()
                guard seen.insert(id).inserted else { continue }
                result.append(DiscoveredSkillRow(id: id, product: signal.product,
                    connector: signal.supportedConnector, state: signal.state, sandbox: signal.sandboxName,
                    partial: signal.partial, coverageReason: signal.coverageReason, facts: facts))
            }
        }
        return result.sorted { ($0.facts.name, $0.product, $0.id) < ($1.facts.name, $1.product, $1.id) }
    }

    static func coverageNote(_ signals: [AISignal]) -> String? {
        let partial = signals.filter { $0.partial && ($0.detector == "skill" || !$0.skillEvidence.isEmpty) }
        guard !partial.isEmpty else { return nil }
        let reasons = Set(partial.map(\.coverageReason).filter { !$0.isEmpty }).sorted().joined(separator: ", ")
        return "Skill inventory is incomplete for \(partial.count) discovery signal\(partial.count == 1 ? "" : "s")"
            + (reasons.isEmpty ? "." : ": \(reasons).")
    }

    private static func text(_ value: Any?) -> String {
        guard let value = value as? String else { return "" }
        return String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init).joined().prefix(512))
    }
    private static func hash(_ value: Any?) -> String {
        let value = text(value).lowercased()
        return value.count == 64 && value.allSatisfy { "0123456789abcdef".contains($0) } ? value : ""
    }
}
