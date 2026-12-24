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

// The verdict of a hook row — a port of the runtime's
// cli/defenseclaw/hook_metrics.py. A hook decision is stored as a
// `connector-hook` row (key=value details plus the defenseclaw.hook.v1
// envelope) and as a `hook_decision` row (the canonical v8 record, body keys
// `defenseclaw.*`). Since runtime 1.0.10 a benign allow keeps only its
// hook_decision row locally, listed in the audit_hook_lone table. Every
// Overview counter classifies both kinds with these rules, so the Mac totals
// match `defenseclaw tui`.

import Foundation

enum HookDecision: String, Sendable {
    case allow, alert, block

    static let connectorHookAction = "connector-hook"
    static let hookDecisionAction = "hook_decision"
    /// hook_metrics.HOOK_ROWS_TABLE.
    static let loneRowsTable = "audit_hook_lone"
    /// db.py::_HOOK_STATS_PROXY_ACTIONS — proxy connectors (OpenClaw,
    /// ZeptoClaw) write no connector-hook rows.
    static let proxyCallActions = [
        "inspect-tool-allow", "inspect-tool-alert", "inspect-tool-confirm",
        "inspect-tool-block", "inspect-tool-timeout", "guardrail-verdict",
    ]
    static let proxyBlockActions = ["inspect-tool-block", "block", "guardrail-block"]
    static let proxyAlertActions = ["inspect-tool-alert", "inspect-tool-confirm"]
    static let proxyConnectors = ["openclaw", "zeptoclaw"]
    static var proxyActions: [String] {
        proxyCallActions + ["block", "guardrail-block"]
    }

    private static let blockActions: Set<String> = ["block", "deny"]
    private static let alertActions: Set<String> = ["alert", "warn"]

    /// hook_metrics._iter_detail_tokens — exact whitespace-delimited
    /// `key=value` tokens; a double-quoted value may hold whitespace and
    /// escaped quotes. A later duplicate key wins, as in parse_detail_tokens.
    static func detailTokens(_ value: String) -> [String: String] {
        var out: [String: String] = [:]
        let text = Array(value.trimmingCharacters(in: .whitespacesAndNewlines))
        var index = 0
        while index < text.count {
            while index < text.count, text[index].isWhitespace { index += 1 }
            let keyStart = index
            while index < text.count, text[index] != "=", !text[index].isWhitespace { index += 1 }
            guard index < text.count, text[index] == "=" else {
                while index < text.count, !text[index].isWhitespace { index += 1 }
                continue
            }
            let key = String(text[keyStart..<index])
            index += 1
            if key.isEmpty { continue }
            if index < text.count, text[index] == "\"" {
                index += 1
                var characters: [Character] = []
                while index < text.count {
                    if text[index] == "\"" {
                        index += 1
                        break
                    }
                    if text[index] == "\\", index + 1 < text.count { index += 1 }
                    characters.append(text[index])
                    index += 1
                }
                out[key] = String(characters)
                continue
            }
            let valueStart = index
            while index < text.count, !text[index].isWhitespace { index += 1 }
            out[key] = String(text[valueStart..<index])
        }
        return out
    }

    /// hook_metrics._optional_bool.
    static func optionalBool(_ value: Any?) -> Bool? {
        switch value {
        case nil, is NSNull:
            return nil
        case let number as NSNumber where !(value is String):
            return number.doubleValue != 0
        default:
            let normalized = String(describing: value!).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["true", "1", "yes"].contains(normalized) { return true }
            if ["false", "0", "no", ""].contains(normalized) { return false }
            return nil
        }
    }

    /// hook_metrics.connector_hook_decision — one `connector-hook` row.
    /// A dedicated or structured `enforced=true` is authoritative. An
    /// effective block outside observe mode is a block; a latent block that
    /// was downgraded to allow or alert is an alert (would-block), never an
    /// enforced block.
    static func connectorHook(details: String, structured: [String: Any] = [:], enforced: Any? = nil) -> HookDecision {
        let tokens = detailTokens(details)
        func field(_ name: String) -> String {
            let structuredValue = structured[name].flatMap { value -> String? in
                if value is NSNull { return nil }
                let text = String(describing: value)
                return text.isEmpty ? nil : text
            }
            return (structuredValue ?? tokens[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let action = CanonicalPayload.inspectionAction(field("action"))
        let rawAction = CanonicalPayload.inspectionAction(field("raw_action"))
        let mode = field("mode")
        let wouldBlock = optionalBool(structured.keys.contains("would_block") ? structured["would_block"] : tokens["would_block"]) == true
        var explicitEnforced = optionalBool(enforced)
        if explicitEnforced == nil, structured.keys.contains("enforced") {
            explicitEnforced = optionalBool(structured["enforced"])
        }
        if explicitEnforced == true { return .block }
        if blockActions.contains(action) {
            return (explicitEnforced == false || mode == "observe") ? .alert : .block
        }
        if alertActions.contains(action) || alertActions.contains(rawAction) { return .alert }
        if blockActions.contains(rawAction) || wouldBlock { return .alert }
        return .allow
    }

    /// hook_metrics._hook_decision_row_decision — one `hook_decision` row
    /// from its record body keys. The record states enforced=false for every
    /// call it did not enforce, while the connector-hook row leaves the
    /// column NULL there, so only a true value is passed on.
    static func hookDecisionRow(
        effectiveAction: String, rawAction: String, mode: String,
        wouldBlock: Any?, bodyEnforced: Any?, enforcedColumn: Any?
    ) -> HookDecision {
        let isEnforced = optionalBool(enforcedColumn) == true || optionalBool(bodyEnforced) == true
        return connectorHook(
            details: "",
            structured: [
                "action": effectiveAction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                "raw_action": rawAction.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                "mode": mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                "would_block": optionalBool(wouldBlock) == true,
            ],
            enforced: isEnforced ? true : nil
        )
    }

    /// hook_metrics.hook_row_decision — either hook row kind, nil for any
    /// other action. `body` is the record body of a hook_decision row and the
    /// structured envelope of a connector-hook row.
    static func row(action: String, details: String, body: [String: Any], enforced: Any?) -> HookDecision? {
        switch action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case connectorHookAction:
            return connectorHook(details: details, structured: body, enforced: enforced)
        case hookDecisionAction:
            return hookDecisionRow(
                effectiveAction: CanonicalPayload.text(body, "defenseclaw.guardrail.effective_action"),
                rawAction: CanonicalPayload.text(body, "defenseclaw.guardrail.raw_action"),
                mode: CanonicalPayload.text(body, "defenseclaw.guardrail.mode"),
                wouldBlock: body["defenseclaw.guardrail.would_block"],
                bodyEnforced: body["defenseclaw.guardrail.enforced"],
                enforcedColumn: enforced
            )
        default:
            return nil
        }
    }

    /// hook_metrics.connector_hook_connector — the dedicated column, else the
    /// structured envelope, else the `connector=` detail token.
    static func connector(column: String, structured: [String: Any], details: String) -> String {
        let fromColumn = column.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !fromColumn.isEmpty { return fromColumn }
        let fromStructured = ((structured["connector"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !fromStructured.isEmpty { return fromStructured }
        return (detailTokens(details)["connector"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// All-time hook counters for one connector (db.py::connector_hook_event_stats).
struct HookCallTotals: Sendable, Equatable {
    var calls = 0
    var blocks = 0
    var alerts = 0
    var newest: Date?

    /// tui/app.py::_connector_hook_stats_for_connectors: blocks and alerts
    /// never exceed calls, and the rest were allowed.
    var blocked: Int { min(blocks, calls) }
    var warned: Int { min(alerts, calls) }
    var allowed: Int { max(calls - warned - blocked, 0) }

    mutating func add(_ other: HookCallTotals) {
        calls += other.calls
        blocks += other.blocks
        alerts += other.alerts
        if let date = other.newest, date > (newest ?? .distantPast) { newest = date }
    }

    mutating func record(_ decision: HookDecision, at timestamp: Date?) {
        calls += 1
        switch decision {
        case .block: blocks += 1
        case .alert: alerts += 1
        case .allow: break
        }
        if let timestamp, timestamp > (newest ?? .distantPast) { newest = timestamp }
    }
}

/// The persisted hook totals behind the Overview Hook Calls and Blocks tiles
/// and the Connectors table.
struct HookCallStats: Sendable, Equatable {
    /// db.py: the key of rows no connector could be attributed to.
    static let unattributed = "__unattributed__"

    /// Keyed by lowercased connector name.
    var connectors: [String: HookCallTotals] = [:]
    /// False while an older part of a large store is still being counted;
    /// the totals then cover only the newest rows.
    var complete = true
    /// False when the store could not be read (missing, locked, or a schema
    /// without the needed columns); callers keep their previous numbers.
    var available = false

    /// The sum for a connector scope; an empty scope means every connector.
    func totals(scope: [String] = []) -> HookCallTotals {
        let wanted = Set(scope.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        var sum = HookCallTotals()
        for (name, totals) in connectors where wanted.isEmpty || wanted.contains(name) {
            sum.add(totals)
        }
        return sum
    }
}
