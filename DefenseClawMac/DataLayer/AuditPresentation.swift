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

// What the Audit panel shows for a row — a port of the pure helpers in the
// runtime's cli/defenseclaw/tui/panels/audit.py. A native v8 audit row keeps
// its outcome in the record body (payload_json), not in the flat columns:
// its details are only the event name ("guardrail.evaluation.completed") and
// its target is empty. These helpers read the body the store selected for the
// row (AuditEvent.structuredJSON) so the table and the inspector name the
// call, the decision and the rule the way `defenseclaw tui` does.

import Foundation

/// The Audit view chips (audit.py AUDIT_COMMON_FILTER_LABELS), plus the
/// default view that hides routine rows.
enum AuditPreset: String, CaseIterable, Identifiable, Sendable {
    case actionable, all, risk, blocks, scans, credentials, emergencyStop = "emergency-stop"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .actionable: "Actionable"
        case .all: "All"
        case .risk: "Risk"
        case .blocks: "Blocks"
        case .scans: "Scans"
        case .credentials: "Credentials"
        case .emergencyStop: "Emergency Stop"
        }
    }

    /// The Overview deep links and stored selections name presets as text.
    static func named(_ raw: String) -> AuditPreset {
        AuditPreset(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .all
    }
}

/// One page of audit rows. `available` is false when the store could not be
/// read (missing, locked, mid-migration) — a failed read is not "no events".
struct AuditPage: Sendable {
    var events: [AuditEvent] = []
    var available = true
    /// Rows the query returned before the exact Swift filter; the next page
    /// starts after them, and a full page means there may be more.
    var fetched = 0
}

enum AuditPresentation {
    /// db.py::_SUMMARY_STRUCTURED_KEYS — the few structured fields a list
    /// row shows; the full body stays out of the list query.
    static let summaryKeys = [
        "defenseclaw.guardrail.effective_action", "defenseclaw.guardrail.decision",
        "defenseclaw.guardrail.mode", "defenseclaw.guardrail.would_block",
        "defenseclaw.guardrail.raw_action", "defenseclaw.guardrail.enforced",
        "defenseclaw.security.severity", "defenseclaw.guardrail.rule_ids",
        "defenseclaw.finding.rule_id", "defenseclaw.judge.action", "defenseclaw.judge.kind",
        "defenseclaw.acp.method", "defenseclaw.hook.event",
        "defenseclaw.admin.target_ref", "defenseclaw.admin.diff",
    ]
    /// audit.py::_target_type_from_action — the TYPE cell.
    static func targetType(action: String) -> String {
        let lower = action.lowercased()
        if lower.contains("skill") { return "skill" }
        if lower.contains("mcp") { return "mcp" }
        if lower.contains("plugin") { return "plugin" }
        if lower.contains("tool") { return "tool" }
        if lower.contains("scan") || lower.contains("finding") { return "scan" }
        if ["credential", "key", "token", "secret"].contains(where: lower.contains) { return "credential" }
        if lower.contains("alert") { return "alert" }
        if ["config", "setup", "init"].contains(where: lower.contains) { return "config" }
        return ""
    }

    static func body(_ event: AuditEvent) -> [String: Any] {
        CanonicalPayload.object(event.structuredJSON)
    }

    /// audit.py::_structured_text.
    static func structuredText(_ body: [String: Any], _ key: String) -> String {
        guard let value = body[key], !(value is NSNull) else {
            return (key.hasSuffix("decision") || key.hasSuffix("effective_action")) ? "none" : ""
        }
        if key == "defenseclaw.guardrail.effective_action" || key == "defenseclaw.guardrail.decision" {
            return CanonicalPayload.inspectionAction(CanonicalPayload.text(body, key))
        }
        if let list = value as? [Any] {
            return list.map { String(describing: $0) }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: ", ")
        }
        if let number = value as? NSNumber, !(value is String), CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? "yes" : ""
        }
        let text = ((value as? String) ?? (value as? NSNumber)?.stringValue ?? String(describing: value))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (key.hasSuffix("decision") || key.hasSuffix("effective_action")) ? text.lowercased() : text
    }

    /// audit.py::_STRUCTURED_FACTS — labelled outcome fields of a record.
    private static let structuredFacts: [(label: String, keys: [String])] = [
        ("Decision", ["defenseclaw.guardrail.effective_action", "defenseclaw.guardrail.decision", "defenseclaw.judge.action"]),
        ("Mode", ["defenseclaw.guardrail.mode"]),
        ("Would block", ["defenseclaw.guardrail.would_block"]),
        ("Rules", ["defenseclaw.guardrail.rule_ids", "defenseclaw.finding.rule_id"]),
        ("Reason", ["defenseclaw.guardrail.reason", "defenseclaw.judge.error_summary"]),
        ("Judge", ["defenseclaw.judge.kind"]),
        ("ACP method", ["defenseclaw.acp.method"]),
        ("ACP client", ["defenseclaw.acp.client"]),
        ("Hook", ["defenseclaw.hook.event"]),
        ("Emergency action", ["defenseclaw.emergency_stop.action"]),
        ("Emergency mode", ["defenseclaw.emergency_stop.mode"]),
        ("Layer", ["defenseclaw.emergency_stop.layer"]),
        ("Layer state", ["defenseclaw.emergency_stop.layer_state"]),
        ("Count", ["defenseclaw.emergency_stop.count"]),
    ]

    /// audit.py::_structured_fact_pairs. "none" is a placeholder (no verdict
    /// from that stage), not a decision; the enforcing mode reads "action"
    /// as it does in the CLI and the status bar.
    static func structuredFactPairs(_ body: [String: Any]) -> [(String, String)] {
        var pairs: [(String, String)] = []
        for (label, keys) in structuredFacts {
            var value = keys.lazy.map { structuredText(body, $0) }.first { !$0.isEmpty && $0.lowercased() != "none" } ?? ""
            if label == "Mode", value.lowercased() == "enforce" { value = "action" }
            if !value.isEmpty { pairs.append((label, value)) }
        }
        pairs += CanonicalPayload.inspectionFacts(body)
        return pairs
    }

    /// audit.py::_admin_change_summary — "model: haiku -> sonnet" from an
    /// operator change's `defenseclaw.admin.diff`.
    static func adminChangeSummary(_ body: [String: Any]) -> String {
        var raw: Any? = body["defenseclaw.admin.diff"]
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            raw = trimmed.isEmpty ? nil : (trimmed.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) })
        }
        guard let items = raw as? [Any] else { return "" }
        func text(_ value: Any?) -> String {
            guard let value, !(value is NSNull) else { return "" }
            return ((value as? String) ?? (value as? NSNumber)?.stringValue ?? String(describing: value))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var parts: [String] = []
        for item in items.prefix(64) {
            guard let entry = item as? [String: Any] else { continue }
            let path = text(entry["path"]), before = text(entry["before"]), after = text(entry["after"])
            let change = before.isEmpty ? after : "\(before) -> \(after)"
            if !change.isEmpty { parts.append(path.isEmpty ? change : "\(path): \(change)") }
        }
        return parts.joined(separator: "; ")
    }

    /// audit.py::_structured_target_label — what a row with no target of its
    /// own names: the changed setting, the ACP method, the hook point or the
    /// judge.
    static func structuredTargetLabel(_ body: [String: Any]) -> String {
        let ref = structuredText(body, "defenseclaw.admin.target_ref")
        if !ref.isEmpty { return ref }
        let method = structuredText(body, "defenseclaw.acp.method")
        if !method.isEmpty { return "ACP \(method)" }
        let hook = structuredText(body, "defenseclaw.hook.event")
        if !hook.isEmpty { return hook }
        let kind = structuredText(body, "defenseclaw.judge.kind")
        return kind.isEmpty ? "" : "\(kind) judge"
    }

    /// audit.py::_event_target — the row's own target, else the call it names.
    static func eventTarget(_ event: AuditEvent, body: [String: Any]) -> String {
        event.target.isEmpty ? structuredTargetLabel(body) : event.target
    }

    /// audit.py::_row_target_label — a connector-hook row reads
    /// "claudecode · PreToolUse" so identical hook phases stay tellable apart.
    static func rowTargetLabel(_ event: AuditEvent, body: [String: Any]) -> String {
        if event.action == HookDecision.connectorHookAction {
            let connector = HookDecision.detailTokens(event.details)["connector"] ?? ""
            if !connector.isEmpty { return event.target.isEmpty ? connector : "\(connector) · \(event.target)" }
        }
        return eventTarget(event, body: body)
    }

    /// audit.py::hook_row_decision over the row's summary fields.
    static func hookRowDecision(_ event: AuditEvent, body: [String: Any]) -> HookDecision? {
        HookDecision.row(action: event.action, details: event.details, body: body, enforced: event.enforced ? true : nil)
    }

    /// audit.py::_structured_outcome_label — "block · SEC-AWS-KEY", or
    /// "judge: block" for a judge row.
    static func structuredOutcomeLabel(_ event: AuditEvent, body: [String: Any]) -> String {
        let facts = Dictionary(structuredFactPairs(body), uniquingKeysWith: { first, _ in first })
        let decision = facts["Decision"] ?? ""
        if event.action.lowercased() == "llm-judge-response" { return decision.isEmpty ? "" : "judge: \(decision)" }
        return [decision, facts["Rules"] ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// audit.py::_row_details_label — the DETAILS cell. A hook row shows
    /// "allow · 320ms"; a v8 row whose details are only its event name shows
    /// what changed or the decision and rule.
    static func rowDetailsLabel(_ event: AuditEvent, body: [String: Any]) -> String {
        guard event.action == HookDecision.connectorHookAction else {
            if !event.details.contains("=") {
                let change = adminChangeSummary(body)
                if !change.isEmpty { return change }
                let outcome = structuredOutcomeLabel(event, body: body)
                if !outcome.isEmpty { return outcome }
            }
            return event.details
        }
        let tokens = HookDecision.detailTokens(event.details)
        var parts: [String] = []
        let decision = tokens["action"].flatMap { $0.isEmpty ? nil : $0 } ?? tokens["decision"] ?? ""
        if !decision.isEmpty { parts.append(decision) }
        if let severity = tokens["severity"], !severity.isEmpty, severity.uppercased() != "NONE" {
            parts.append(severity.uppercased())
        }
        let elapsed = tokens["elapsed"].flatMap { $0.isEmpty ? nil : $0 } ?? tokens["duration_ms"] ?? ""
        if !elapsed.isEmpty { parts.append(elapsed) }
        return parts.isEmpty ? event.details : parts.joined(separator: " · ")
    }

    /// audit.py::_display_severity — a hook row stored as INFO shows its
    /// decision's severity ("block · CRITICAL" must not sit beside INFO).
    static func displaySeverity(_ event: AuditEvent) -> Severity {
        guard event.severity == .info, event.action.lowercased() == HookDecision.connectorHookAction,
              let decided = HookDecision.detailTokens(event.details)["severity"],
              !decided.isEmpty, decided.uppercased() != "NONE" else { return event.severity }
        return Severity.parseBucket(decided)
    }

    /// audit.py::_event_haystack.
    static func haystack(_ event: AuditEvent, body: [String: Any]) -> String {
        [
            event.id, event.action, eventTarget(event, body: body), event.actor, event.severity.rawValue,
            displaySeverity(event).rawValue, event.connector, event.details, adminChangeSummary(body),
            event.runID, targetType(action: event.action),
        ].joined(separator: " ").lowercased()
    }

    /// audit.py::_is_low_signal_event — what the default view hides: rows
    /// below HIGH that an operator did not make and that name no failure.
    static func isLowSignal(_ event: AuditEvent, body: [String: Any]) -> Bool {
        if event.severity >= .high { return false }
        if event.actor.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("cli:") { return false }
        let text = haystack(event, body: body)
        return !AlertRow.actionableTokens.contains { text.contains($0) }
    }

    /// audit.py::_matches_common_filter — the exact chip predicate, applied
    /// to the rows the SQL pre-filter returned.
    static func matches(_ event: AuditEvent, body: [String: Any], preset: AuditPreset) -> Bool {
        let action = event.action.lowercased()
        switch preset {
        case .all:
            return true
        case .emergencyStop:
            return action.hasPrefix("emergency-stop-") || action.hasPrefix("emergency_stop.")
                || event.details.contains("EMERGENCY-STOP") || event.details.contains("EMERGENCY_STOP")
        case .actionable:
            return !isLowSignal(event, body: body)
        case .risk:
            // Rows at or above the alert level, blocks and would-blocks, and
            // failures. Matching "block" anywhere in the text would keep
            // every INFO allow row, whose details carry would_block=false.
            if displaySeverity(event) >= .high || matches(event, body: body, preset: .blocks) { return true }
            if (HookDecision.detailTokens(event.details)["would_block"] ?? "").trimmingCharacters(in: .whitespaces).lowercased() == "true" {
                return true
            }
            if ["block", "deny", "quarantine"].contains(where: action.contains) { return true }
            let text = haystack(event, body: body)
            return ["fail", "error", "panic", "timeout"].contains { action.contains($0) || text.contains($0) }
        case .blocks:
            // The judge's verdict is an input to the hook decision; the
            // call's own hook or guardrail row says whether it was blocked.
            if action == "llm-judge-response" { return false }
            if event.enforced { return true }
            if let decision = hookRowDecision(event, body: body) { return decision == .block }
            if structuredText(body, "defenseclaw.guardrail.effective_action") == "block" { return true }
            // "config.reload.rejected" is a refused config change, not a block.
            if action.contains("config"), !["block", "deny", "quarantine"].contains(where: action.contains) { return false }
            return ["block", "deny", "quarantine", "reject"].contains(where: action.contains)
        case .scans:
            return ["scan", "finding", "analyze"].contains(where: action.contains)
        case .credentials:
            let text = haystack(event, body: body)
            return ["credential", "api key", "apikey", "token", "secret", "key"].contains(where: text.contains)
        }
    }

    /// audit.py::_without_duplicate_hook_decisions — every hook block is
    /// recorded twice (the connector-hook row and its canonical
    /// hook_decision); Blocks lists the decision once. Rows of one decision
    /// share a semantic event id; a row read without one falls back to the
    /// connector and a 2-second window.
    static func withoutDuplicateHookDecisions(_ events: [AuditEvent]) -> [AuditEvent] {
        func semanticID(_ event: AuditEvent) -> String { event.semanticEventID }
        let pairActions: Set<String> = [HookDecision.connectorHookAction, "connector-hook-synthetic"]
        let paired = Set(events.filter { pairActions.contains($0.action.lowercased()) }.map(semanticID).filter { !$0.isEmpty })
        let hookRows = events.filter { $0.action.lowercased() == HookDecision.connectorHookAction }
            .map { ($0.connector.lowercased(), $0.timestamp) }
        return events.filter { event in
            guard event.action.lowercased() == HookDecision.hookDecisionAction else { return true }
            let semantic = semanticID(event)
            if !semantic.isEmpty { return !paired.contains(semantic) }
            return !hookRows.contains { name, at in
                name == event.connector.lowercased() && abs(event.timestamp.timeIntervalSince(at)) <= 2.0
            }
        }
    }

    /// audit.py::detail_pairs, the structured half: what changed, then the
    /// record's outcome fields. A fact the row's own key=value details
    /// already state under the same label is left out, so the pane never
    /// shows "Decision: none" from a guardrail record beside the hook's own
    /// decision.
    static func factPairs(_ event: AuditEvent, body: [String: Any], detailLabels: Set<String>) -> [(String, String)] {
        var labels = detailLabels
        if labels.contains("Enforcement mode") { labels.insert("Mode") }
        if labels.contains("Hook event") { labels.insert("Hook") }
        var pairs: [(String, String)] = []
        let change = adminChangeSummary(body)
        if !change.isEmpty { pairs.append(("Change", change)) }
        for (label, value) in structuredFactPairs(body) where !labels.contains(label) {
            pairs.append((label, value))
        }
        return pairs
    }

    /// audit.py::_list_related_events, the ranking half: same-run rows within
    /// 120 seconds, nearest first (a run id is the whole gateway session, so
    /// its newest rows are not related to this event), then rows of the same
    /// target; no row twice, the event itself left out.
    static let relatedWindow: TimeInterval = 120

    static func rankRelated(event: AuditEvent, sameRun: [AuditEvent], sameTarget: [AuditEvent], limit: Int) -> [AuditEvent] {
        let near = sameRun
            .filter { abs($0.timestamp.timeIntervalSince(event.timestamp)) <= relatedWindow }
            .sorted { abs($0.timestamp.timeIntervalSince(event.timestamp)) < abs($1.timestamp.timeIntervalSince(event.timestamp)) }
        var seen: Set<String> = [event.id]
        var out: [AuditEvent] = []
        for candidate in Array(near.prefix(limit)) + sameTarget.prefix(limit) where seen.insert(candidate.id).inserted {
            out.append(candidate)
            if out.count >= limit { break }
        }
        return out
    }
}

/// An Audit search query (audit.py::_matches_search_query): whitespace
/// separated terms that must all match; `field:value` narrows one column.
struct AuditSearchQuery: Sendable, Equatable {
    static let fields: Set<String> = [
        "action", "actor", "connector", "decision", "details", "id", "run", "run_id", "severity", "target", "type",
    ]

    var fieldTerms: [(field: String, value: String)] = []
    var freeTerms: [String] = []

    var isEmpty: Bool { fieldTerms.isEmpty && freeTerms.isEmpty }

    static func == (lhs: AuditSearchQuery, rhs: AuditSearchQuery) -> Bool {
        lhs.freeTerms == rhs.freeTerms
            && lhs.fieldTerms.map { "\($0.field):\($0.value)" } == rhs.fieldTerms.map { "\($0.field):\($0.value)" }
    }

    init(_ raw: String) {
        for term in raw.lowercased().split(whereSeparator: \.isWhitespace).prefix(12) {
            if let colon = term.firstIndex(of: ":") {
                let field = String(term[..<colon])
                let value = String(term[term.index(after: colon)...])
                if Self.fields.contains(field) {
                    // An empty value matches every row, as in the TUI.
                    if !value.isEmpty { fieldTerms.append((field, value)) }
                    continue
                }
            }
            freeTerms.append(String(term))
        }
    }

    /// The exact term check on a loaded row (the SQL pre-filter is wider for
    /// `type:` and `decision:`, which are not columns).
    func matches(_ event: AuditEvent, body: [String: Any]) -> Bool {
        for (field, value) in fieldTerms {
            let haystack: String
            switch field {
            case "type": haystack = AuditPresentation.targetType(action: event.action)
            case "decision": haystack = Self.decision(event, body: body)
            case "action": haystack = "\(event.action) \(Self.decision(event, body: body))".lowercased()
            case "target": haystack = AuditPresentation.eventTarget(event, body: body).lowercased()
            default: continue // matched exactly by the SQL filter
            }
            if !haystack.contains(value) { return false }
        }
        return true
    }

    /// audit.py::_event_decision.
    static func decision(_ event: AuditEvent, body: [String: Any]) -> String {
        if AuditPresentation.matches(event, body: body, preset: .blocks) { return "block" }
        if let decision = AuditPresentation.hookRowDecision(event, body: body) { return decision.rawValue }
        let effective = AuditPresentation.structuredText(body, "defenseclaw.guardrail.effective_action")
        return effective == "none" ? "" : effective
    }
}
