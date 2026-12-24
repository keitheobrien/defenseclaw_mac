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

// The Monitor panels' audit.db projections against a runtime 1.0.13-shaped
// fixture: persisted hook counters, Audit chips and record hydration, related
// events, Activity mutations, the alert change probe, judge history, and the
// pure helpers they are built on.

import Darwin
import Foundation
import SQLite3

enum ConfigStore {
    static let auditDBURL = URL(fileURLWithPath: "/dev/null")
}

@main
enum MonitorAuditProjectionTests {
    static func main() async {
        hookDecisionRulesMatchTheRuntimeClassifier()
        await hookCountersUsePersistedTotals()
        await auditChipsUseRuntimePredicates()
        await auditDetailReadsTheRecordBody()
        await relatedEventsStayNearTheEvent()
        await mutationsComeFromTheirOwnQuery()
        await alertProbeOnlyFlagsPossibleAlerts()
        await actionableAlertsFollowTheRuntimePredicate()
        await judgeHistoryMergesBothStores()
        await scanCountUsesTheIndexedInstant()
        await lockedOrMissingStoreIsNotEmpty()
        alertRowsShowRuleAndMatchFacts()
        logFiltersFollowTheTUI()
        mutationDiffLinesAreReadable()
        await canonicalLogRowsCarryDetailFields()
        print("MonitorAuditProjectionTests passed")
    }

    // MARK: Hook decisions

    private static func hookDecisionRulesMatchTheRuntimeClassifier() {
        func hook(_ details: String, enforced: Any? = nil) -> HookDecision {
            HookDecision.connectorHook(details: details, enforced: enforced)
        }
        expect(hook("connector=claudecode action=allow raw_action=allow mode=observe would_block=false") == .allow,
               "a plain allow is an allow")
        expect(hook("connector=claudecode result=ok action=allow raw_action=alert severity=MEDIUM mode=observe") == .alert,
               "an allow whose raw action was alert is a warning")
        expect(hook("action=ACTION_BLOCK mode=action") == .block && hook("action=ACTION_BLOCK mode=observe") == .alert,
               "Agent Inspect actions respect observe mode")
        expect(hook("action=ACTION_ALLOW raw_action=ACTION_BLOCK") == .alert
               && hook("action=ACTION_REDACT") == .alert && hook("action=ACTION_ALLOW") == .allow,
               "raw blocks and redact outcomes are warnings")
        expect(hook("action=block mode=action") == .block, "a block outside observe mode is a block")
        expect(hook("action=block mode=observe") == .alert, "a block in observe mode is a would-block")
        expect(hook("action=allow would_block=true") == .alert, "would_block=true is a warning")
        expect(hook("action=allow", enforced: 1) == .block, "the enforced column is authoritative")
        expect(hook("action=block mode=action", enforced: 0) == .alert, "an explicit enforced=false is never a block")
        expect(hook("action=deny") == .block && hook("action=warn") == .alert, "deny and warn spellings")
        expect(HookDecision.connectorHook(details: "", structured: ["action": "block", "mode": "action"]) == .block,
               "the structured envelope decides when the details carry no tokens")

        let tokens = HookDecision.detailTokens(#"connector=codex reason="policy denied \"rm\"" action=block trailing"#)
        expect(tokens["reason"] == #"policy denied "rm""# && tokens["action"] == "block" && tokens["trailing"] == nil,
               "quoted values keep spaces and escaped quotes; bare words are not keys")

        expect(HookDecision.hookDecisionRow(effectiveAction: "allow", rawAction: "", mode: "observe",
                                             wouldBlock: nil, bodyEnforced: false, enforcedColumn: nil) == .allow,
               "a benign hook_decision row is an allow")
        expect(HookDecision.hookDecisionRow(effectiveAction: "block", rawAction: "block", mode: "action",
                                             wouldBlock: nil, bodyEnforced: true, enforcedColumn: nil) == .block,
               "an enforced hook_decision row is a block")
        expect(HookDecision.row(action: "scan", details: "", body: [:], enforced: nil) == nil,
               "other actions have no hook decision")
        var totals = HookCallTotals(calls: 3, blocks: 5, alerts: 1)
        expect(totals.blocked == 3 && totals.warned == 1 && totals.allowed == 0, "blocks and alerts never exceed calls")
        totals.record(.allow, at: nil)
        expect(totals.calls == 4, "recording a decision counts a call")
    }

    private static func hookCountersUsePersistedTotals() async {
        let url = temporaryDatabaseURL("hooks")
        defer { cleanup(url) }
        execute(url, schema)
        func hookRow(_ id: String, _ details: String, connector: String? = "claudecode", enforced: String = "NULL") -> String {
            "('\(id)', '2026-12-12T21:00:0\(id.count % 10)Z', 'connector-hook', 'PreToolUse', 'defenseclaw', '\(details)', '{}', 'INFO', 'run', \(connector.map { "'\($0)'" } ?? "NULL"), \(enforced), 'guardrail.evaluation', 'legacy.audit.connector.hook', '', '', '', 'operator_api', 'logs', NULL, NULL, NULL)"
        }
        func decisionRow(_ id: String, _ payload: String, connector: String = "claudecode") -> String {
            "('\(id)', '2026-12-12T21:01:00Z', 'hook_decision', NULL, 'defenseclaw', 'hook_decision', NULL, 'INFO', 'run', '\(connector)', NULL, 'guardrail.evaluation', 'hook_decision', '', '', '', 'connector', 'logs', '\(payload)', NULL, NULL)"
        }
        func proxyRow(_ id: String, _ action: String, connector: String) -> String {
            "('\(id)', '2026-12-12T21:02:00Z', '\(action)', 'tool', 'gateway', '', NULL, 'INFO', 'run', '\(connector)', NULL, NULL, NULL, '', '', '', 'gateway', 'logs', NULL, NULL, NULL)"
        }
        execute(url, "INSERT INTO audit_events VALUES " + [
            hookRow("h1", "connector=claudecode action=allow raw_action=allow mode=observe would_block=false"),
            hookRow("h2", "connector=claudecode action=allow raw_action=alert severity=MEDIUM mode=observe"),
            hookRow("h3", "connector=claudecode action=block mode=action"),
            hookRow("h4", "connector=claudecode action=block mode=observe"),
            hookRow("h5", "connector=claudecode action=allow", enforced: "1"),
            hookRow("h6", "connector=codex action=allow", connector: nil),
            decisionRow("d1", #"{"defenseclaw.guardrail.effective_action":"allow","defenseclaw.guardrail.mode":"observe","defenseclaw.guardrail.enforced":false}"#),
            decisionRow("d2", #"{"defenseclaw.guardrail.effective_action":"block","defenseclaw.guardrail.mode":"action","defenseclaw.guardrail.enforced":true}"#),
            decisionRow("d3-paired", #"{"defenseclaw.guardrail.effective_action":"block","defenseclaw.guardrail.mode":"action"}"#),
            proxyRow("p1", "inspect-tool-block", connector: "openclaw"),
            proxyRow("p2", "inspect-tool-timeout", connector: "OpenClaw"),
            proxyRow("p3", "block", connector: "openclaw"),
            proxyRow("p4", "block", connector: "claudecode"),
        ].joined(separator: ",\n") + ";")
        execute(url, "INSERT INTO audit_hook_lone VALUES ('d1', NULL), ('d2', NULL);")

        let store = AuditStore(url: url)
        let start = Date()
        let stats = await store.hookCallStats(now: start)
        expect(stats.available && stats.complete, "a small store is counted in one call")
        let claude = stats.connectors["claudecode"] ?? HookCallTotals()
        expect(claude.calls == 7, "connector-hook rows plus lone hook_decision rows are calls: \(claude.calls)")
        expect(claude.blocked == 3, "an action-mode block, an enforced row and a lone block: \(claude.blocked)")
        expect(claude.warned == 2, "raw alert and observe-mode block are warnings: \(claude.warned)")
        expect(claude.allowed == 2, "the rest were allowed: \(claude.allowed)")
        expect(stats.connectors["codex"]?.calls == 1, "a row without the column is attributed by its details")
        let proxy = stats.connectors["openclaw"] ?? HookCallTotals()
        expect(proxy.calls == 2 && proxy.blocks == 2 && proxy.blocked == 2,
               "proxy tool inspections are calls; a timeout is no block: \(proxy)")
        expect(stats.totals().calls == 10 && stats.totals(scope: ["ClaudeCode", "codex"]).calls == 8,
               "scope sums are case-insensitive")
        let table = await store.connectorStatsAllTime()
        expect(table["claudecode"]?.hookCalls == 7 && table["claudecode"]?.blocks == 3 && table["claudecode"]?.alerts == 2,
               "the Connectors table reads the same totals")

        // Only the rows written since the last call are read again.
        execute(url, "INSERT INTO audit_events VALUES " + hookRow("h7-new", "connector=claudecode action=block mode=action") + ";")
        let next = await store.hookCallStats(now: start.addingTimeInterval(5))
        expect(next.connectors["claudecode"]?.calls == 8 && next.connectors["claudecode"]?.blocked == 4,
               "a later call adds the new rows to the remembered totals")

        // A retention pass deletes counted rows: the next check counts again.
        execute(url, "DELETE FROM audit_events WHERE id IN ('h3', 'd1'); DELETE FROM audit_hook_lone WHERE audit_event_id = 'd1';")
        let stale = await store.hookCallStats(now: start.addingTimeInterval(10))
        expect(stale.connectors["claudecode"]?.calls == 8, "between checks the remembered totals stand")
        let recounted = await store.hookCallStats(now: start.addingTimeInterval(120))
        expect(recounted.connectors["claudecode"]?.calls == 6 && recounted.connectors["claudecode"]?.blocked == 3,
               "the periodic check notices deleted rows and counts again: \(String(describing: recounted.connectors["claudecode"]))")
        await store.close()
    }

    // MARK: Audit chips

    private static func auditChipsUseRuntimePredicates() async {
        let url = temporaryDatabaseURL("chips")
        defer { cleanup(url) }
        execute(url, schema)
        func row(_ id: String, _ second: Int, action: String, target: String = "", actor: String = "defenseclaw",
                 details: String = "", severity: String = "INFO", connector: String = "claudecode",
                 enforced: String = "NULL", payload: String? = nil, projection: String? = nil,
                 bucket: String = "guardrail.evaluation") -> String {
            let stamp = String(format: "2026-12-12T21:10:%02dZ", second)
            func quoted(_ value: String?) -> String { value.map { "'\($0)'" } ?? "NULL" }
            return "('\(id)', '\(stamp)', '\(action)', \(target.isEmpty ? "NULL" : "'\(target)'"), '\(actor)', '\(details)', NULL, '\(severity)', 'run-1', '\(connector)', \(enforced), '\(bucket)', '\(action)', 'trace-\(id)', 'req-\(id)', 'sess', 'connector', 'logs', \(quoted(payload)), \(quoted(projection)), \(1_000 + second))"
        }
        execute(url, "INSERT INTO audit_events VALUES " + [
            row("allow-hook", 1, action: "connector-hook", target: "PreToolUse",
                details: "connector=claudecode action=allow severity=NONE mode=observe would_block=false elapsed=3ms",
                projection: #"{"correlation":{"semantic_event_id":"sem-allow"}}"#),
            row("block-hook", 2, action: "connector-hook", target: "PreToolUse",
                details: "connector=claudecode action=block severity=CRITICAL mode=action elapsed=9ms",
                projection: #"{"correlation":{"semantic_event_id":"sem-block"}}"#),
            row("block-decision", 3, action: "hook_decision",
                payload: #"{"defenseclaw.guardrail.effective_action":"block","defenseclaw.guardrail.mode":"action","defenseclaw.guardrail.rule_ids":["SEC-AWS-KEY"],"defenseclaw.guardrail.reason":"matched: SEC-AWS-KEY","defenseclaw.hook.event":"PreToolUse"}"#,
                projection: #"{"correlation":{"semantic_event_id":"sem-block"}}"#),
            row("lone-block", 4, action: "hook_decision",
                payload: #"{"defenseclaw.guardrail.effective_action":"block","defenseclaw.guardrail.mode":"action","defenseclaw.guardrail.rule_ids":["PATH-SSH"],"defenseclaw.hook.event":"PreToolUse"}"#,
                projection: #"{"correlation":{"semantic_event_id":"sem-lone"}}"#),
            row("watcher", 5, action: "watcher-block", target: "plugin@source", details: "type=plugin reason=auto-block",
                bucket: "enforcement.action"),
            row("enforced", 6, action: "tool_invocation", enforced: "1"),
            row("config-rejected", 7, action: "config.reload.rejected", details: "config.reload.rejected", bucket: "compliance.activity"),
            row("judge", 8, action: "llm-judge-response", details: "blocked by judge"),
            row("would-block", 9, action: "connector-hook", target: "PreToolUse",
                details: "connector=codex action=allow raw_action=block mode=observe would_block=true", connector: "codex"),
            row("finding", 10, action: "scan-finding", target: "claudecode:PreToolUse", details: "scanner=hook-rules",
                severity: "HIGH", bucket: "security.finding"),
            row("health", 11, action: "sink-delivery", details: "delivery failed", severity: "ERROR", bucket: "platform.health"),
            row("scan-clean", 12, action: "scan", target: "claudecode:PostToolUse", details: "scanner=hook-rules verdict=clean",
                bucket: "asset.scan"),
            row("lifecycle", 13, action: "lifecycle", details: "event scanner=none", bucket: "agent.lifecycle"),
            row("operator", 14, action: "config-update", actor: "cli:operator", details: "config.change.applied",
                payload: #"{"defenseclaw.admin.target_ref":"config:llm:guardrail.judge","defenseclaw.admin.diff":[{"op":"replace","path":"model","before":"haiku","after":"sonnet"}]}"#,
                bucket: "compliance.activity"),
            row("keys", 15, action: "keys-set", details: "credential stored", bucket: "compliance.activity"),
        ].joined(separator: ",\n") + ";")

        let store = AuditStore(url: url)
        func ids(_ preset: AuditPreset, _ search: String = "") async -> [String] {
            let page = await store.auditPage(preset: preset, search: search, limit: 200)
            expect(page.available, "the fixture store is readable")
            return page.events.map(\.id)
        }

        let all = await ids(.all)
        expect(all.count == 15 && all.first == "keys" && all.last == "allow-hook", "All lists every row, newest first")

        let blocks = Set(await ids(.blocks))
        expect(blocks == ["block-hook", "lone-block", "watcher", "enforced"],
               "Blocks lists real blocks once each, not allow rows or a refused config change: \(blocks.sorted())")

        let risk = Set(await ids(.risk))
        expect(risk.isSuperset(of: ["block-hook", "lone-block", "watcher", "enforced", "would-block", "finding", "health"]),
               "Risk keeps blocks, would-blocks, high severities and failures: \(risk.sorted())")
        expect(!risk.contains("allow-hook") && !risk.contains("scan-clean") && !risk.contains("lifecycle"),
               "Risk drops routine allow rows although they carry would_block=false")

        let scans = Set(await ids(.scans))
        expect(scans == ["finding", "scan-clean"], "Scans matches the action, not a scanner= detail: \(scans.sorted())")

        let credentials = Set(await ids(.credentials))
        expect(credentials.contains("keys") && !credentials.contains("lifecycle"), "Credentials matches key and credential rows")

        let actionable = Set(await ids(.actionable))
        expect(actionable.isSuperset(of: ["block-hook", "finding", "health"]),
               "the default view keeps HIGH, ERROR and elevated hook rows: \(actionable.sorted())")
        expect(!actionable.contains("allow-hook") && !actionable.contains("lifecycle") && !actionable.contains("scan-clean"),
               "the default view hides routine rows")
        let routine = await store.countRoutineEvents()
        expect(routine == 12, "routine rows are everything outside the actionable predicate: \(String(describing: routine))")

        expect(Set(await ids(.all, "severity:high")) == ["finding"], "severity: matches the stored severity word")
        expect(Set(await ids(.all, "severity:error")) == ["health"], "an ERROR row is found by its own word")
        expect(Set(await ids(.all, "severity:critical")) == ["block-hook"], "a hook row is found by its decision's severity")
        expect(Set(await ids(.all, "connector:codex")) == ["would-block"], "connector: narrows by connector")
        expect(Set(await ids(.all, "type:scan")) == ["finding", "scan-clean"], "type: matches the derived type")
        expect(Set(await ids(.all, "action:block")).isSuperset(of: ["block-hook", "lone-block", "watcher"]),
               "action:block also matches the decision a row records")
        expect(Set(await ids(.all, "decision:block")) == blocks.union(["block-decision"]),
               "decision:block finds every row that records a block")
        expect(Set(await ids(.all, "target:llm")) == ["operator"], "target: reads the target a record names")
        expect(Set(await ids(.all, "plugin auto-block")) == ["watcher"], "free terms must all match")
        expect(await ids(.all, "100%_done").isEmpty, "LIKE wildcards in typed text are literal")

        let page = await store.auditPage(preset: .all, limit: 4)
        let second = await store.auditPage(preset: .all, limit: 4, offset: page.fetched)
        expect(page.fetched == 4 && Set(page.events.map(\.id)).isDisjoint(with: second.events.map(\.id)),
               "pages advance by the rows fetched")

        // List rows name the call, the decision and the rule from the record body.
        let events = (await store.auditPage(preset: .all, limit: 200)).events
        func event(_ id: String) -> AuditEvent { events.first { $0.id == id }! }
        let lone = event("lone-block")
        let loneBody = AuditPresentation.body(lone)
        expect(lone.target.isEmpty && AuditPresentation.rowTargetLabel(lone, body: loneBody) == "PreToolUse",
               "a row without a target names its hook point")
        expect(AuditPresentation.rowDetailsLabel(lone, body: loneBody) == "block · PATH-SSH",
               "a v8 row shows its decision and rule, not its event name")
        let hook = event("block-hook")
        expect(AuditPresentation.rowTargetLabel(hook, body: [:]) == "claudecode · PreToolUse"
               && AuditPresentation.rowDetailsLabel(hook, body: [:]) == "block · CRITICAL · 9ms",
               "a hook row summarizes connector, decision, severity and elapsed time")
        expect(AuditPresentation.displaySeverity(hook) == .critical && hook.severity == .info,
               "a hook row stored INFO shows its decision's severity")
        let operatorRow = event("operator")
        expect(AuditPresentation.rowDetailsLabel(operatorRow, body: AuditPresentation.body(operatorRow)) == "model: haiku -> sonnet",
               "an operator change says what changed")
        expect(event("finding").eventType == "scan" && event("keys").eventType == "credential" && event("lifecycle").eventType == "",
               "Type is derived from the action")
        expect(event("health").severity == .high, "ERROR is shown in the HIGH bucket, not INFO")
        expect(event("enforced").enforced && !event("lifecycle").enforced, "the enforced column is decoded")
        expect(event("finding").traceID == "trace-finding" && event("finding").requestID == "req-finding" && event("finding").sessionID == "sess",
               "correlation ids are decoded")
        execute(url, "INSERT INTO audit_events VALUES " + [
            row("stop", 16, action: "emergency-stop-engage"),
            row("refused", 17, action: "connector-hook", details: "rule_id=EMERGENCY_STOP"),
            row("otel", 18, action: "emergency_stop.state_changed"),
            row("summary", 19, action: "emergency_stop.enforcement_summary"),
            row("other", 20, action: "sandbox-stop")
        ].joined(separator: ",\n") + ";")
        expect(await ids(.emergencyStop) == ["summary", "otel", "refused", "stop"],
               "Emergency Stop includes native, telemetry and rule rows only")
        await store.close()
    }

    private static func auditDetailReadsTheRecordBody() async {
        let url = temporaryDatabaseURL("detail")
        defer { cleanup(url) }
        execute(url, schema)
        execute(url, """
            INSERT INTO audit_events VALUES
            ('native', '2026-12-12T21:20:00Z', 'hook_decision', NULL, 'defenseclaw', 'hook_decision', NULL, 'INFO', 'run', 'claudecode', NULL,
             'guardrail.evaluation', 'hook_decision', '', '', '', 'connector', 'logs',
             '{"defenseclaw.guardrail.effective_action":"block","defenseclaw.guardrail.mode":"enforce","defenseclaw.guardrail.would_block":true,"defenseclaw.guardrail.rule_ids":["SEC-AWS-KEY","PATH-SSH"],"defenseclaw.guardrail.reason":"matched: SEC-AWS-KEY","defenseclaw.hook.event":"PreToolUse","host.id":"host-1","user.id":"501"}',
             NULL, 1),
            ('compat', '2026-12-12T21:20:01Z', 'connector-hook', 'PreToolUse', 'defenseclaw', 'connector=claudecode action=allow mode=observe', '{"action":"allow"}', 'INFO', 'run', 'claudecode', NULL,
             'guardrail.evaluation', 'legacy.audit.connector.hook', '', '', '', 'operator_api', 'logs', NULL,
             '{"body":{"host.id":"host-1"}}', 2),
            ('projected-only', '2026-12-12T21:20:02Z', 'hook_decision', NULL, 'defenseclaw', 'hook_decision', NULL, 'INFO', 'run', 'claudecode', NULL,
             'guardrail.evaluation', 'hook_decision', '', '', '', 'connector', 'logs', NULL,
             '{"body":{"defenseclaw.guardrail.effective_action":"allow","defenseclaw.judge.kind":"injection"}}', 3);
            """)
        let store = AuditStore(url: url)
        guard let native = await store.event(id: "native") else { fatalError("native row") }
        let body = AuditPresentation.body(native)
        expect(body["host.id"] as? String == "host-1" && body["user.id"] as? String == "501",
               "the inspector record is the row's payload_json body")
        let facts = AuditPresentation.factPairs(native, body: body, detailLabels: [])
        expect(facts.map(\.0) == ["Decision", "Mode", "Would block", "Rules", "Reason", "Hook"], "outcome facts in the TUI's order: \(facts.map(\.0))")
        expect(facts.first { $0.0 == "Mode" }?.1 == "action" && facts.first { $0.0 == "Rules" }?.1 == "SEC-AWS-KEY, PATH-SSH"
               && facts.first { $0.0 == "Would block" }?.1 == "yes",
               "enforce reads action, rule lists are joined, booleans read yes")
        let profiles = #"[{"agent_control.profile_type":"SSP_PROFILE","agent_control.profile_ids":["fixture"],"agent_control.profile.action":"BLOCK"}]"#
        let inspect = AuditPresentation.structuredFactPairs([
            "defenseclaw.agent.surface_id": "urn:cisco:defenseclaw:v1:cmid:fixture-device:product:openai.codex",
            "defenseclaw.agent.avc.resolution": "resolved",
            "defenseclaw.guardrail.ssp_profile_results": profiles,
            "defenseclaw.guardrail.rule_ids": ["CISCO-ACCESS-POLICY-DENY"],
            "defenseclaw.guardrail.effective_action": "block"
        ])
        expect(inspect.map(\.1) == ["block", "CISCO-ACCESS-POLICY-DENY", "openai.codex", "resolved", "block 1"],
               "v2 summary shows enforcement, product and profile outcomes without the device or profile IDs")
        expect(CanonicalPayload.profileSummary("[]") == nil
               && CanonicalPayload.profileSummary(profiles.replacingOccurrences(of: "BLOCK", with: "UNKNOWN")) == nil
               && CanonicalPayload.profileSummary(String(repeating: " ", count: 32769) + profiles) == nil,
               "invalid or oversized profile evidence is not presented as a verdict")
        let deduplicated = AuditPresentation.factPairs(native, body: body, detailLabels: ["Decision", "Enforcement mode", "Hook event"])
        expect(deduplicated.map(\.0) == ["Would block", "Rules", "Reason"],
               "a fact the row's own details already state is not repeated")

        guard let compat = await store.event(id: "compat") else { fatalError("compat row") }
        expect(CanonicalPayload.object(compat.structuredJSON)["action"] as? String == "allow",
               "a compatibility row keeps its own structured_json")
        guard let projected = await store.event(id: "projected-only") else { fatalError("projected row") }
        let projectedBody = AuditPresentation.body(projected)
        expect(AuditPresentation.structuredTargetLabel(projectedBody) == "injection judge",
               "a row whose body lives only in the projected record is still read")
        let missingEvent = await store.event(id: "missing")
        let emptyIDEvent = await store.event(id: "")
        expect(missingEvent == nil && emptyIDEvent == nil, "unknown ids hydrate to nothing")

        let rows = StructuredDetailParser.auditRows("connector=claudecode action=allow severity=NONE mode=observe would_block=false elapsed=320ms raw_payload=<redacted len=8 sha=84ed0c96> custom_key=1")
        expect(rows.map(\.0) == ["Connector", "Decision", "Enforcement mode", "Elapsed", "Raw payload", "Custom Key"],
               "hook details use the TUI's labels and order and drop the defaults: \(rows.map(\.0))")
        expect(rows.first { $0.0 == "Raw payload" }?.1 == "redacted · 8 bytes · sha:84ed0c96", "redaction placeholders are summarized")
        expect(StructuredDetailParser.auditRows("would_block=true mode=observe").first { $0.0 == "Would block" }?.1 == "yes",
               "a real would-block is kept and reads yes")
        expect(StructuredDetailParser.auditRows("finding.observed").isEmpty, "prose is not a key/value record")
        await store.close()
    }

    private static func relatedEventsStayNearTheEvent() async {
        let url = temporaryDatabaseURL("related")
        defer { cleanup(url) }
        execute(url, schema)
        func row(_ id: String, _ stamp: String, target: String = "", run: String = "session") -> String {
            // The gateway keeps the indexed integer instant beside the text.
            let nanos = Int64((DCDates.parse(stamp)?.timeIntervalSince1970 ?? 0) * 1_000) * 1_000_000
            return "('\(id)', '\(stamp)', 'scan', \(target.isEmpty ? "NULL" : "'\(target)'"), 'a', '', NULL, 'INFO', '\(run)', 'claudecode', NULL, 'asset.scan', 'scan.completed', '', '', '', 's', 'logs', NULL, NULL, \(nanos))"
        }
        execute(url, "INSERT INTO audit_events VALUES " + [
            row("event", "2026-12-12T21:30:00.500000Z", target: "skill-a"),
            row("near-after", "2026-12-12T21:30:10Z"),
            row("near-before", "2026-12-12T21:29:55.25Z"),
            row("edge", "2026-12-12T21:31:59Z"),
            row("far-later", "2026-12-12T21:40:00Z"),
            row("far-newest", "2026-12-12T22:40:00Z"),
            row("other-run", "2026-12-12T21:30:01Z", run: "other"),
            row("same-target-old", "2026-12-11T10:00:00Z", target: "skill-a", run: "older"),
        ].joined(separator: ",\n") + ";")
        let store = AuditStore(url: url)
        guard let event = await store.event(id: "event") else { fatalError("event row") }
        let related = await store.relatedEvents(for: event, limit: 12).map(\.id)
        expect(related == ["near-before", "near-after", "edge", "same-target-old"],
               "same-run rows within 120 s, nearest first, then the same target: \(related)")
        let targetOnly = await store.relatedEvents(target: "skill-a", limit: 5).map(\.id)
        expect(targetOnly == ["event", "same-target-old"], "target history is newest first")
        expect(await store.relatedEvents(target: "", limit: 5).isEmpty, "an empty target relates to nothing")
        await store.close()
    }

    // MARK: Mutations

    private static func mutationsComeFromTheirOwnQuery() async {
        let url = temporaryDatabaseURL("mutations")
        defer { cleanup(url) }
        execute(url, schema)
        var values: [String] = [
            """
            ('change', '2026-12-12T20:00:00Z', 'config.change.applied', NULL, 'observability_runtime', 'config.change.applied', NULL, 'INFO', 'run', NULL, NULL,
             'compliance.activity', 'config.change.applied', '', '', '', 'system', 'logs',
             '{"defenseclaw.admin.actor_ref":"cli:operator","defenseclaw.admin.target_ref":"config:dotenv:OPENAI_API_KEY","defenseclaw.admin.operation":"secret_set","defenseclaw.admin.diff":[{"op":"replace","path":"/.env/OPENAI_API_KEY","before":"unset","after":"set"}],"defenseclaw.config.generation":4,"defenseclaw.config.generation.previous":3}',
             NULL, NULL)
            """,
            """
            ('enforce', '2026-12-12T20:05:00Z', 'watcher-block', 'plugin@src', 'watcher', 'type=plugin reason=auto-block', NULL, 'INFO', 'run', 'codex', NULL,
             'enforcement.action', 'enforcement.applied', '', '', '', 'gateway', 'logs',
             '{"defenseclaw.enforcement.id":"enf-1","defenseclaw.admin.before_state":"allowed","defenseclaw.admin.after_state":"blocked"}', NULL, NULL)
            """,
            """
            ('metric', '2026-12-12T20:06:00Z', 'config.change.applied', NULL, 'x', 'x', NULL, 'INFO', 'run', NULL, NULL,
             'compliance.activity', 'config.change.applied', '', '', '', 'system', 'metrics', '{}', NULL, NULL)
            """,
        ]
        // Far more ordinary telemetry than the mixed window holds, newer than both changes.
        for index in 0..<1_200 {
            values.append("('noise-\(index)', '2026-12-12T21:\(String(format: "%02d", index / 60 % 60)):\(String(format: "%02d", index % 60))Z', 'tool_invocation', NULL, 'gateway', 'tool.invocation.completed', NULL, 'INFO', 'run', 'claudecode', NULL, 'tool.activity', 'tool.invocation.completed', '', '', '', 'connector', 'logs', '{}', NULL, NULL)")
        }
        execute(url, "BEGIN; INSERT INTO audit_events VALUES " + values.joined(separator: ",\n") + "; COMMIT;")
        let store = AuditStore(url: url)
        guard case .available(let mixed) = await store.canonicalHistory(limit: 1000) else { fatalError("canonical history") }
        expect(!mixed.contains { $0.bucket == "compliance.activity" }, "the newest mixed rows hold no mutation in this fixture")

        guard let mutations = await store.mutationHistory(limit: 500) else { fatalError("mutation history") }
        expect(mutations.map(\.id) == ["v8:enforce", "v8:change"], "mutations are read on their own, newest first, logs only")
        let change = mutations[1]
        expect(change.actor == "cli:operator" && change.targetID == "config:dotenv:OPENAI_API_KEY",
               "actor and target come from the admin record: \(change.actor) \(change.targetID)")
        expect(change.changes == ["/.env/OPENAI_API_KEY: unset -> set"], "the field change is carried: \(change.changes)")
        expect(change.reason == "secret set" && change.versionFrom == "3" && change.versionTo == "4",
               "a reason that only repeats the event name becomes the operation: \(change.reason)")
        let enforce = mutations[0]
        expect(enforce.changes == ["replace: allowed -> blocked"] && enforce.targetID == "enf-1" && enforce.connector == "codex"
               && enforce.reason == "type=plugin reason=auto-block" && enforce.actor == "watcher",
               "before / after state is a change line; the row's own details are the reason: \(enforce)")
        await store.close()

        let legacy = temporaryDatabaseURL("mutations-legacy")
        defer { cleanup(legacy) }
        execute(legacy, "CREATE TABLE audit_events (id TEXT, timestamp TEXT, action TEXT, details TEXT, severity TEXT);")
        let legacyStore = AuditStore(url: legacy)
        expect(await legacyStore.mutationHistory() == nil, "a store without canonical rows reports no mutation source")
        await legacyStore.close()
    }

    // MARK: Alert change probe

    private static func alertProbeOnlyFlagsPossibleAlerts() async {
        let url = temporaryDatabaseURL("probe")
        defer { cleanup(url) }
        execute(url, schema)
        func insert(_ id: String, action: String, severity: String, bucket: String?) {
            execute(url, "INSERT INTO audit_events VALUES ('\(id)', '2026-12-12T21:00:00Z', '\(action)', NULL, 'a', '', NULL, '\(severity)', 'run', 'claudecode', NULL, \(bucket.map { "'\($0)'" } ?? "NULL"), 'e', '', '', '', 's', 'logs', NULL, NULL, NULL);")
        }
        insert("first", action: "lifecycle", severity: "INFO", bucket: "agent.lifecycle")
        let store = AuditStore(url: url)
        guard let initial = await store.alertChangeProbe(sinceRow: nil) else { fatalError("probe") }
        expect(initial.mayHaveNewAlerts && initial.newestRow == 1 && initial.dispositions == 0, "the first load always reads the list")
        guard let quiet = await store.alertChangeProbe(sinceRow: initial.newestRow) else { fatalError("probe") }
        expect(!quiet.mayHaveNewAlerts, "nothing new means no reload")

        insert("telemetry", action: "tool_invocation", severity: "INFO", bucket: "tool.activity")
        insert("clean-scan", action: "scan", severity: "INFO", bucket: "asset.scan")
        guard let routine = await store.alertChangeProbe(sinceRow: initial.newestRow) else { fatalError("probe") }
        expect(!routine.mayHaveNewAlerts && routine.newestRow == 3, "routine INFO telemetry cannot be an alert")

        insert("finding", action: "scan-finding", severity: "MEDIUM", bucket: "security.finding")
        guard let finding = await store.alertChangeProbe(sinceRow: routine.newestRow) else { fatalError("probe") }
        expect(finding.mayHaveNewAlerts, "a finding with a severity may be an alert")

        insert("enforcement", action: "watcher-block", severity: "INFO", bucket: "enforcement.action")
        guard let enforcement = await store.alertChangeProbe(sinceRow: finding.newestRow) else { fatalError("probe") }
        expect(enforcement.mayHaveNewAlerts, "an INFO enforcement action may be an alert")
        insert("legacy", action: "block", severity: "INFO", bucket: nil)
        guard let legacy = await store.alertChangeProbe(sinceRow: enforcement.newestRow) else { fatalError("probe") }
        expect(legacy.mayHaveNewAlerts, "a bucket-less legacy row may be an alert")

        execute(url, "INSERT INTO alert_acknowledgement_projection VALUES ('finding');")
        guard let acked = await store.alertChangeProbe(sinceRow: legacy.newestRow) else { fatalError("probe") }
        expect(!acked.mayHaveNewAlerts && acked.dispositions == 1, "a disposition is reported by its count")
        guard let reset = await store.alertChangeProbe(sinceRow: 999) else { fatalError("probe") }
        expect(reset.mayHaveNewAlerts, "a mark beyond the newest row (a replaced store) reloads")
        await store.close()
    }

    // MARK: Actionable alerts

    private static func actionableAlertsFollowTheRuntimePredicate() async {
        let url = temporaryDatabaseURL("actionable")
        defer { cleanup(url) }
        execute(url, schema)
        var second = 0
        func row(_ id: String, action: String, severity: String, bucket: String?, event: String = "e", details: String = "",
                 structured: String? = nil, connector: String = "claudecode", enforced: String = "NULL",
                 request: String = "", payload: String? = nil) -> String {
            second += 1
            func quoted(_ value: String?) -> String { value.map { "'\($0)'" } ?? "NULL" }
            return "('\(id)', '\(String(format: "2026-12-12T21:40:%02dZ", second))', '\(action)', 't', 'a', '\(details)', \(quoted(structured)), '\(severity)', 'run', '\(connector)', \(enforced), \(quoted(bucket)), '\(event)', '', '\(request)', '', 's', 'logs', \(quoted(payload)), NULL, \(2_000 + second))"
        }
        let finding = "finding.observed"
        execute(url, "INSERT INTO audit_events VALUES " + [
            row("finding-high", action: "scan-finding", severity: "HIGH", bucket: "security.finding", event: finding),
            row("finding-medium", action: "scan-finding", severity: "MEDIUM", bucket: "security.finding", event: finding),
            row("finding-acked", action: "scan-finding", severity: "HIGH", bucket: "security.finding", event: finding),
            row("finding-detection-only", action: "scan-finding", severity: "HIGH", bucket: "security.finding", event: finding,
                payload: #"{"defenseclaw.finding.tags":[" Detection-Only "]}"#),
            row("enforce-info", action: "watcher-block", severity: "INFO", bucket: "enforcement.action",
                payload: #"{"defenseclaw.enforcement.effective_action":"block"}"#),
            row("enforce-allow", action: "watcher-allow", severity: "INFO", bucket: "enforcement.action",
                payload: #"{"defenseclaw.enforcement.effective_action":"allow"}"#),
            row("egress-info-block", action: "egress", severity: "INFO", bucket: "network.egress",
                payload: #"{"defenseclaw.network.decision":"block"}"#),
            row("egress-high-block", action: "egress", severity: "HIGH", bucket: "network.egress",
                payload: #"{"defenseclaw.network.decision":"block"}"#),
            row("egress-audit-only", action: "egress", severity: "HIGH", bucket: "network.egress",
                payload: #"{"defenseclaw.network.decision":"block","defenseclaw.network.decision_code":"SANDBOX_EGRESS_HARNESS_FETCH"}"#),
            row("health-error", action: "sink-delivery", severity: "ERROR", bucket: "platform.health"),
            row("health-info", action: "sink-delivery", severity: "INFO", bucket: "platform.health"),
            row("hook-block", action: "connector-hook", severity: "INFO", bucket: "guardrail.evaluation",
                event: "legacy.audit.connector.hook", details: "connector=claudecode action=block mode=action",
                structured: #"{"severity":"CRITICAL"}"#, enforced: "1", request: "req-solo"),
            row("hook-block-explained", action: "connector-hook", severity: "INFO", bucket: "guardrail.evaluation",
                event: "legacy.audit.connector.hook", details: "connector=claudecode action=block mode=action",
                enforced: "1", request: "req-shared"),
            row("finding-shared", action: "scan-finding", severity: "CRITICAL", bucket: "security.finding", event: finding,
                request: "req-shared"),
            row("hook-observe", action: "connector-hook", severity: "INFO", bucket: "guardrail.evaluation",
                event: "legacy.audit.connector.hook", details: "connector=claudecode action=block mode=observe"),
            row("hook-allow", action: "connector-hook", severity: "INFO", bucket: "guardrail.evaluation",
                event: "legacy.audit.connector.hook", details: "connector=claudecode action=allow mode=action"),
            row("hook-unattributed", action: "connector-hook", severity: "INFO", bucket: "guardrail.evaluation",
                event: "legacy.audit.connector.hook", details: "action=block mode=action", connector: "", enforced: "1"),
            row("legacy-block", action: "block", severity: "INFO", bucket: nil),
            row("legacy-failure", action: "dismiss-failure", severity: "INFO", bucket: nil),
            row("compat-finding", action: "tool-result-pii-alert", severity: "HIGH", bucket: "security.finding",
                event: "legacy.audit.tool.result"),
            row("lifecycle", action: "lifecycle", severity: "INFO", bucket: "agent.lifecycle"),
        ].joined(separator: ",\n") + ";")
        execute(url, "INSERT INTO alert_acknowledgement_projection VALUES ('finding-acked');")

        let store = AuditStore(url: url)
        guard let alerts = await store.actionableAlertEvents(limit: 500) else { fatalError("actionable alerts") }
        expect(alerts.map(\.id) == ["compat-finding", "legacy-block", "finding-shared", "hook-block", "health-error",
                                    "egress-high-block", "enforce-info", "finding-high"],
               "the runtime's actionable alerts, newest first: \(alerts.map(\.id))")
        func severity(_ id: String) -> Severity? { alerts.first { $0.id == id }?.severity }
        expect(severity("enforce-info") == .high && severity("legacy-block") == .high,
               "an INFO enforcement action or explicit block is shown HIGH")
        expect(severity("hook-block") == .critical, "an enforced hook block shows its rule's CRITICAL")
        expect(severity("health-error") == .high && severity("finding-shared") == .critical, "ERROR is HIGH; stated severities stand")
        expect(alerts.allSatisfy { $0.eventType == "runtime-alert" && AlertRow.audit($0).isActionable },
               "every row is an actionable runtime alert")
        let newest = await store.actionableAlertEvents(limit: 2)
        expect(newest?.map(\.id) == ["compat-finding", "legacy-block"], "the limit keeps the newest")
        await store.close()

        let legacy = temporaryDatabaseURL("actionable-legacy")
        defer { cleanup(legacy) }
        execute(legacy, """
            CREATE TABLE audit_events (id TEXT, timestamp TEXT, action TEXT, target TEXT, actor TEXT, details TEXT, severity TEXT);
            INSERT INTO audit_events VALUES
                ('old-finding', '2026-01-01T00:00:01Z', 'scan-finding', '', '', '', 'CRITICAL'),
                ('old-block', '2026-01-01T00:00:02Z', 'connector-hook', '', '', 'action=block mode=action', 'INFO'),
                ('old-info', '2026-01-01T00:00:03Z', 'scan', '', '', '', 'INFO');
            """)
        let legacyStore = AuditStore(url: legacy)
        let legacyAlerts = await legacyStore.actionableAlertEvents()
        expect(legacyAlerts?.map(\.id) == ["old-block", "old-finding"] && legacyAlerts?.first?.severity == .high,
               "a pre-v8 store uses the legacy predicate: \(String(describing: legacyAlerts?.map(\.id)))")
        await legacyStore.close()
        let missing = await AuditStore(url: temporaryDatabaseURL("actionable-absent")).actionableAlertEvents()
        expect(missing == nil, "no store, no list")
    }

    // MARK: Judge history

    private static func judgeHistoryMergesBothStores() async {
        let bodies = temporaryDatabaseURL("judge-bodies")
        let audit = temporaryDatabaseURL("judge-audit")
        let empty = temporaryDatabaseURL("judge-empty")
        defer { cleanup(bodies); cleanup(audit); cleanup(empty) }
        execute(bodies, """
            CREATE TABLE judge_responses (id TEXT PRIMARY KEY, timestamp TEXT, kind TEXT, direction TEXT, model TEXT,
                action TEXT, severity TEXT, latency_ms INTEGER, parse_error TEXT, raw TEXT, request_id TEXT, trace_id TEXT,
                run_id TEXT, input_hash TEXT, confidence REAL, fail_closed_applied INTEGER, inspected_model TEXT,
                prompt_template_id TEXT, timestamp_unix_nano INTEGER);
            INSERT INTO judge_responses VALUES
                ('shared', '2026-12-12T21:00:00Z', 'injection', 'prompt', 'haiku', 'block', 'HIGH', 412, NULL, 'authoritative body', 'req-1', 'trace-1', 'run', 'hash', 0.0, 1, 'sonnet', 'tmpl-1', 1797109200000000000),
                ('newest', '2026-12-12T21:05:00.250Z', 'pii', 'completion', 'haiku', 'allow', 'INFO', 90, NULL, 'newest body', NULL, NULL, NULL, NULL, 0.875, 0, NULL, NULL, 1797109500250000000);
            """)
        execute(audit, """
            CREATE TABLE judge_responses (id TEXT PRIMARY KEY, timestamp DATETIME, kind TEXT, direction TEXT, model TEXT,
                action TEXT, severity TEXT, latency_ms INTEGER, parse_error TEXT, raw_response TEXT);
            INSERT INTO judge_responses VALUES
                ('shared', '2026-12-12T21:00:00Z', 'injection', 'prompt', 'haiku', 'block', 'HIGH', 400, NULL, 'legacy copy'),
                ('legacy-only', '2026-12-12 20:00:00.5 +0000 UTC', 'injection', 'prompt', 'haiku', 'alert', 'MEDIUM', 300, 'bad json', 'legacy body');
            """)
        execute(empty, "CREATE TABLE other (id TEXT);")

        let bodiesStore = AuditStore(url: bodies)
        let auditStore = AuditStore(url: audit)
        let emptyStore = AuditStore(url: empty)
        let missingStore = AuditStore(url: temporaryDatabaseURL("judge-missing"))
        let authoritative = await bodiesStore.judgeResponseRecords(limit: 20)
        let legacy = await auditStore.judgeResponseRecords(limit: 20)
        let uninitialized = await emptyStore.judgeResponseRecords(limit: 20)
        expect(authoritative?.rows.count == 2 && authoritative?.hasTable == true, "the judge-bodies store is read")
        expect(legacy?.rows.first { $0["id"] == "legacy-only" }?["raw"] == "legacy body", "raw_response is read as raw")
        expect(uninitialized?.rows.isEmpty == true && uninitialized?.hasTable == false, "a store without the table is not an error")
        expect(await missingStore.judgeResponseRecords(limit: 20) == nil, "a missing store is not an empty history")

        let merged = JudgeHistory.result(sources: [
            (true, authoritative, "judge_bodies.db"), (false, legacy, "audit.db"),
        ])
        expect(merged.error.isEmpty && merged.rows.map(\.stableID) == ["newest", "shared", "legacy-only"],
               "rows are merged newest first: \(merged.rows.map(\.stableID))")
        expect(merged.rows[1].raw == "authoritative body" && merged.rows[1].latencyMs == "412",
               "the authoritative store wins a shared id")
        expect(merged.rows.map(\.index) == [0, 1, 2], "rows are numbered in display order")
        let pairs = JudgeHistory.detailPairs(merged.rows[1])
        expect(pairs.map(\.0) == ["Timestamp", "Kind", "Direction", "Action", "Severity", "Latency (ms)", "Inspected model",
                                  "Judge model", "Request ID", "Trace ID", "Run ID", "Input hash", "Confidence", "Fail-closed", "Prompt template"],
               "detail rows follow the TUI: \(pairs.map(\.0))")
        expect(pairs.first { $0.0 == "Confidence" }?.1 == "0.000", "a 0.0 confidence is a verdict, not a missing value")
        expect(JudgeHistory.detailPairs(merged.rows[2]).contains { $0.0 == "Parse error" && $0.1 == "bad json" }
               && !JudgeHistory.detailPairs(merged.rows[2]).contains { $0.0 == "Fail-closed" },
               "optional rows appear only when set")
        expect(JudgeHistory.merge(sources: [(true, authoritative!.rows)], limit: 1).map(\.stableID) == ["newest"], "the limit keeps the newest")

        expect(JudgeHistory.result(sources: []).error == JudgeHistory.unavailableMessage, "no store at all is unavailable")
        expect(JudgeHistory.result(sources: [(true, uninitialized, "judge_bodies.db")]).error == JudgeHistory.uninitializedMessage,
               "a store without the table is not initialized yet")
        expect(JudgeHistory.result(sources: [(true, nil, "judge_bodies.db")]).error.contains("judge_bodies.db"),
               "an unreadable store is an error that names it")
        let emptyRecords: (rows: [[String: String]], hasTable: Bool)? = (rows: [], hasTable: true)
        let initialized = JudgeHistory.result(sources: [(true, emptyRecords, "judge_bodies.db")])
        expect(initialized.rows.isEmpty && initialized.error.isEmpty, "an empty initialized store is a clean empty history")

        expect(JudgeHistory.unixNano("2026-12-12T21:00:00Z") == 1_797_109_200_000_000_000, "RFC 3339 UTC")
        expect(JudgeHistory.unixNano("2026-12-12T16:00:00.250-05:00") == 1_797_109_200_250_000_000, "offset and fraction")
        expect(JudgeHistory.unixNano("2026-12-12 21:00:00.5 +0000 UTC") == 1_797_109_200_500_000_000, "Go's default time text")
        expect(JudgeHistory.unixNano("1970-01-01T00:00:00Z") == 0 && JudgeHistory.unixNano("not a time") == Int64.min
               && JudgeHistory.unixNano("") == Int64.min, "epoch and invalid text")

        let data = URL(fileURLWithPath: "/data/dc", isDirectory: true)
        let auditURL = data.appendingPathComponent("audit.db")
        let defaults = JudgeHistory.resolvePaths(judgeBodiesPath: nil, localPath: "  ", dataDirectory: data, auditDBURL: auditURL)
        expect(defaults.authoritative.path == "/data/dc/judge_bodies.db" && defaults.legacy.path == "/data/dc/audit.db",
               "defaults are the data directory's stores")
        let configured = JudgeHistory.resolvePaths(judgeBodiesPath: "/opt/dc/judge.db", localPath: "history/audit.db",
                                                   dataDirectory: data, auditDBURL: auditURL)
        expect(configured.authoritative.path == "/opt/dc/judge.db" && configured.legacy.path == "/data/dc/history/audit.db",
               "configured paths are honoured; a relative one is under the data directory")
        await bodiesStore.close()
        await auditStore.close()
        await emptyStore.close()
    }

    private static func scanCountUsesTheIndexedInstant() async {
        let url = temporaryDatabaseURL("scans")
        defer { cleanup(url) }
        execute(url, """
            CREATE TABLE scan_results (id TEXT PRIMARY KEY, scanner TEXT, target TEXT, timestamp TEXT, raw_json TEXT,
                run_id TEXT, retention_timestamp_unix_nano INTEGER);
            INSERT INTO scan_results VALUES
                ('old', 's', 't', '2026-12-12T20:00:00Z', NULL, 'r', 1797105600000000000),
                ('new', 's', 't', '2026-12-12T21:30:00Z', NULL, 'r', 1797111000000000000),
                ('backfill', 's', 't', '2026-12-12T21:45:00Z', NULL, 'r', NULL);
            """)
        let store = AuditStore(url: url)
        let since = Date(timeIntervalSince1970: 1_797_109_200) // 21:00:00Z
        expect(await store.countScanResultsSince(since) == 2, "indexed instants plus rows still awaiting backfill")
        expect(await store.countScanResultsSince(nil) == 3, "no session window counts every scan")
        await store.close()
    }

    private static func lockedOrMissingStoreIsNotEmpty() async {
        let missing = AuditStore(url: temporaryDatabaseURL("absent"))
        let page = await missing.auditPage(preset: .all, limit: 10)
        expect(!page.available && page.events.isEmpty, "a store that cannot be opened is unavailable, not empty")
        expect(await missing.countRoutineEvents() == nil, "no routine count without a store")
        expect(await missing.alertChangeProbe(sinceRow: nil) == nil, "no probe without a store")
        expect(await missing.mutationHistory() == nil, "no mutation source without a store")
        let stats = await missing.hookCallStats()
        expect(!stats.available && stats.connectors.isEmpty, "no hook totals without a store")
    }

    // MARK: Pure helpers

    private static func alertRowsShowRuleAndMatchFacts() {
        func alert(action: String = "scan-finding", severity: Severity = .medium, target: String = "claudecode:PreToolUse",
                   details: String = "scanner=hook-rules", connector: String = "claudecode", facts: [(String, String)] = []) -> AlertRow {
            .audit(AuditEvent(id: "a1", timestamp: Date(timeIntervalSince1970: 0), action: action, eventType: "runtime-alert",
                              connector: connector, target: target, actor: "", details: details, structuredJSON: "",
                              severity: severity, runID: "",
                              runtimeFacts: facts.map { InventoryField(label: $0.0, value: $0.1) }))
        }
        let finding = alert(facts: [("Rule", "SEC-AWS-KEY: AWS access key"), ("Decision", "would block (observe mode)")])
        expect(finding.displayDetails == "SEC-AWS-KEY: AWS access key · would block (observe mode)",
               "a finding shows its rule and decision, not scanner=hook-rules")
        expect(finding.matchesSearch("sec-aws") && finding.matchesSearch("would block") && !finding.matchesSearch("path-ssh"),
               "search reads the facts and the shown details")
        expect(finding.matchesSearch("connector:claude sec-aws") && !finding.matchesSearch("connector:codex"),
               "connector:<name> narrows by connector")
        expect(finding.alertID == "a1" && AlertRow.scan(ScanBlockEvent(scanID: "s", timestamp: Date(), scanner: "", target: "",
                                                                       severity: .high, verdict: "", findingCount: 0, findingTitles: [])).alertID == nil,
               "only audit rows carry a runtime alert id")
        expect(!finding.isActionable, "a MEDIUM finding that names no failure is not actionable")
        expect(alert(severity: .high).isActionable && alert(severity: .critical).isActionable, "HIGH and CRITICAL are actionable")
        expect(alert(severity: .low, details: "type=plugin reason=auto-block").isActionable, "a low row that says block is actionable")
        expect(alert(action: "watcher-block", severity: .info, details: "").isActionable, "the action can carry the token")

        let hook = alert(action: "connector-hook", severity: .high, target: "PreToolUse",
                         details: "connector=claudecode action=block severity=CRITICAL mode=action elapsed=12ms")
        expect(hook.displayDetails == "block · CRITICAL · 12ms", "a hook alert summarizes its decision")
        let sandbox = alert(action: "sandbox-finding", details: "finding.observed", facts: [("Description", "Outbound call to an unlisted host")])
        expect(sandbox.displayDetails == "Outbound call to an unlisted host", "a finding with only an event name shows its description")
        expect(AlertRow.humanizeDetails("host=127.0.0.1 port=8080 mode=observe model=anthropic/claude scanner=x findings=2 extra=1 tail")
               == "127.0.0.1:8080 observe claude extra=1 tail", "the detail humanizer matches the runtime's")
        expect(AlertRow.humanizeDetails("plain prose") == "plain prose", "prose is left alone")
        let parsed = AlertRow.splitConnectorToken("Connector:Codex  blocked call")
        expect(parsed.connector == "codex" && parsed.remaining == "blocked call", "the connector token is split out")

        expect(Severity.parseBucket("ERROR") == .high && Severity.parseBucket("warning") == .medium
               && Severity.parseBucket(nil) == .info && Severity.parse("ERROR") == .info,
               "the 1.0.x bucket shows ERROR as HIGH; the legacy rule is unchanged")

        var metrics = OverviewEnforcementMetrics(hookCalls: 12, blocks: 2, allowed: 9, warned: 1, allTime: true)
        expect(metrics.hookCallsCaption == "allowed 9 · warned 1 · blocked 2" && metrics.blocksCaption == "2 recorded",
               "the tile captions name the persisted decisions")
        metrics.allTime = false
        expect(metrics.hookCallsCaption == "Latest 500 audit events", "the window fallback says what it is")
        expect(OverviewEnforcementMetrics(allTime: true).hookCallsCaption == "no calls yet"
               && OverviewEnforcementMetrics(allTime: true).blocksCaption == "no blocks yet", "empty totals")

        let idle = HealthSnapshot.PrimaryConnectorHealth(name: "openclaw", state: "running", requests: 0)
        var inspected = idle
        inspected.toolInspections = 3
        var cowork = idle
        cowork.coworkRequests = 1
        expect(!idle.sawTraffic && inspected.sawTraffic && cowork.sawTraffic,
               "tool inspections and Cowork events are traffic, not only requests")
    }

    private static func logFiltersFollowTheTUI() {
        func row(_ message: String, stream: LogStream = .otel, severity: Severity = .info, raw: String = "",
                 type: String = "lifecycle", action: String = "") -> LogRow {
            LogRow(id: UUID().uuidString, timestamp: Date(), stream: stream, severity: severity, action: action,
                   eventType: type, message: message, rawJSON: "{}", rawSeverity: raw)
        }
        expect(!LogPreset.noNoise.matches(row("tool.invocation.completed allowed — ok")),
               "No Noise drops an INFO event that names no failure")
        expect(LogPreset.noNoise.matches(row("hook_decision block — matched", action: "block")),
               "No Noise keeps a block")
        expect(LogPreset.noNoise.matches(row("guardrail evaluation", severity: .high, raw: "HIGH")), "No Noise keeps HIGH")
        expect(LogPreset.noNoise.matches(row("gateway listening on 127.0.0.1", stream: .gateway)),
               "a plain line with no severity marker is kept")
        expect(!LogPreset.noNoise.matches(row("level=x severity=info started", stream: .gateway))
               && !LogPreset.noNoise.matches(row("event tick seq=4 error", stream: .gateway)),
               "marked INFO lines and noise patterns are dropped")
        expect(LogPreset.errors.matches(row("sink delivery", raw: "ERROR", type: "error"))
               && !LogPreset.errors.matches(row("guardrail verdict", severity: .critical, raw: "CRITICAL")),
               "Errors matches error / fatal / panic text, as the TUI line would")
        expect(LogPreset.warningsPlus.matches(row("warn: retrying", stream: .gateway)), "Warnings+ adds warn")
        expect(LogPreset.scan.matches(row("finding.observed", type: "scan_finding")) && LogPreset.drift.matches(row("rescan queued")),
               "Scan includes findings; Drift includes rescans")
        expect(LogPreset.guardrail.matches(row("guard decision")) && LogPreset.hooks.matches(row("x", action: "connector-hook")),
               "Guardrail and Hooks")
        expect(LogSeverityFilter.high.matches(rawSeverity: "HIGH", bucket: .high)
               && !LogSeverityFilter.high.matches(rawSeverity: "CRITICAL", bucket: .critical)
               && LogSeverityFilter.highPlus.matches(rawSeverity: "CRITICAL", bucket: .critical)
               && !LogSeverityFilter.highPlus.matches(rawSeverity: "ERROR", bucket: .high)
               && LogSeverityFilter.info.matches(rawSeverity: "", bucket: .info)
               && LogSeverityFilter.all.matches(rawSeverity: "ERROR", bucket: .high),
               "severity chips are exact; High+ is HIGH and CRITICAL")
    }

    private static func mutationDiffLinesAreReadable() {
        expect(ActivityMutation.diffLine(op: "replace", path: "/.env/NAME", before: "unset", after: "set") == "/.env/NAME: unset -> set",
               "a path change")
        expect(ActivityMutation.diffLine(op: "add", path: "", before: nil, after: "on") == "add: -> on", "an op without a path")
        expect(ActivityMutation.diffLine(op: "remove", path: "/x", before: nil, after: nil) == "remove /x", "no values")
        expect(ActivityMutation.changeLines(payload: ["defenseclaw.admin.diff": #"[{"op":"replace","path":"mode","before":"observe","after":"action"}]"#])
               == ["mode: observe -> action"], "a diff stored as JSON text is read")
        expect(ActivityMutation.changeLines(payload: ["defenseclaw.admin.diff": "not json"]).isEmpty
               && ActivityMutation.changeLines(payload: [:]).isEmpty, "no diff, no lines")
        expect(ActivityMutation.reason(payload: ["defenseclaw.guardrail.reason": "policy"], details: "x", eventName: "e", action: "a") == "policy",
               "the record's reason wins")
        expect(ActivityMutation.reason(payload: [:], details: "config.change.applied", eventName: "config.change.applied", action: "x").isEmpty,
               "an event name is not a reason")
        expect(CanonicalPayload.text(["a": true, "b": 7, "c": "  x "], "missing", "a") == "true"
               && CanonicalPayload.text(["b": 7], "b") == "7" && CanonicalPayload.text(["c": "  x "], "c") == "x",
               "payload text reads booleans, numbers and trimmed strings")
        expect(CanonicalPayload.body(payloadJSON: "", projectionJSON: #"{"body":{"k":"v"}}"#)["k"] as? String == "v",
               "a record without payload_json is read from its projected body")
    }

    private static func canonicalLogRowsCarryDetailFields() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DefenseClaw-monitor-logs-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = EventStreamReader(
            url: root.appendingPathComponent("retired.jsonl"),
            gatewayLogURL: root.appendingPathComponent("gateway.log"),
            watchdogLogURL: root.appendingPathComponent("watchdog.log")
        )
        func event(_ id: String, bucket: String, name: String, severity: String, payload: String, projection: String = "{}") -> CanonicalEvent {
            CanonicalEvent(id: id, timestamp: Date(timeIntervalSince1970: 1_797_109_200), bucket: bucket, eventName: name,
                           source: "connector", severity: Severity.parseBucket(severity), action: "", actor: "gateway",
                           details: name, connector: "claudecode", payloadJSON: payload, projectionJSON: projection,
                           payloadOmitted: false, rawSeverity: severity, runID: "run-9", traceID: "trace-9",
                           requestID: "req-9", sessionID: "sess-9", redactionProfile: "sensitive", target: "")
        }
        _ = await reader.poll(canonicalHistory: .available([
            event("health", bucket: "platform.health", name: "sink.delivery.failed", severity: "ERROR",
                  payload: #"{"defenseclaw.error.code":"E_SINK","defenseclaw.error.summary":"delivery failed"}"#),
            event("verdict", bucket: "guardrail.evaluation", name: "guardrail.evaluation.completed", severity: "HIGH",
                  payload: #"{"defenseclaw.guardrail.decision":"block","defenseclaw.guardrail.rule_ids":["SEC-1","SEC-2"],"defenseclaw.guardrail.latency_ms":42,"gen_ai.request.model":"claude","defenseclaw.hook.event":"PreToolUse","host.id":"host-1"}"#,
                  projection: #"{"correlation":{"span_id":"span-9"}}"#),
            event("compat", bucket: "guardrail.evaluation", name: "legacy.audit.connector.hook", severity: "INFO",
                  payload: "", projection: #"{"outcome":"allowed","body":{"defenseclaw.guardrail.reason":"compat reason"}}"#),
            event("info-health", bucket: "platform.health", name: "sink.ok", severity: "INFO", payload: "{}"),
        ]))
        let buffers = await reader.logBuffers
        let verdicts = buffers[.verdicts] ?? []
        let otel = buffers[.otel] ?? []
        expect(verdicts.contains { $0.id == "v8:health" && $0.eventType == "error" && $0.rawSeverity == "ERROR" && $0.severity == .high },
               "a health row at ERROR is an error in Verdicts, shown HIGH")
        expect(otel.contains { $0.id == "v8:info-health" && $0.eventType == "diagnostic" } && !verdicts.contains { $0.id == "v8:info-health" },
               "an INFO health row stays a diagnostic outside Verdicts")
        guard let verdict = verdicts.first(where: { $0.id == "v8:verdict" }) else { fatalError("verdict row") }
        let fields = Dictionary(verdict.fields.map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first })
        expect(fields["Request ID"] == "req-9" && fields["Run ID"] == "run-9" && fields["Trace ID"] == "trace-9"
               && fields["Session ID"] == "sess-9" && fields["Span ID"] == "span-9",
               "correlation ids are labelled rows: \(fields)")
        expect(fields["Stage"] == "completed" && fields["Direction"] == "PreToolUse" && fields["Model"] == "claude"
               && fields["Categories"] == "SEC-1, SEC-2" && fields["Latency (ms)"] == "42" && fields["Redaction"] == "sensitive"
               && fields["Detail: id"] == "host-1",
               "stage, direction, model, categories, latency and body fields are labelled: \(fields)")
        guard let compat = otel.first(where: { $0.id == "v8:compat" }) else { fatalError("compat row") }
        expect(compat.message.contains("compat reason") && compat.action == "allowed",
               "a compatibility row reads its body from the projected record")
        expect(LogSeverityFilter.high.matches(rawSeverity: verdict.rawSeverity, bucket: verdict.severity), "raw severity feeds the chips")
    }

    // MARK: Fixture

    /// The audit_events columns of a runtime 1.0.13 store that these readers use.
    private static let schema = """
        CREATE TABLE audit_events (
            id TEXT PRIMARY KEY, timestamp TEXT NOT NULL, action TEXT NOT NULL, target TEXT, actor TEXT, details TEXT,
            structured_json TEXT, severity TEXT, run_id TEXT, connector TEXT, enforced INTEGER, bucket TEXT, event_name TEXT,
            trace_id TEXT, request_id TEXT, session_id TEXT, source TEXT, signal TEXT, payload_json TEXT,
            projected_record_json TEXT, retention_timestamp_unix_nano INTEGER
        );
        CREATE INDEX idx_audit_action ON audit_events(action);
        CREATE INDEX idx_audit_timestamp ON audit_events(timestamp);
        CREATE INDEX idx_audit_bucket_timestamp ON audit_events(bucket, timestamp);
        CREATE INDEX idx_audit_severity_timestamp ON audit_events(severity, timestamp);
        CREATE TABLE audit_hook_lone (audit_event_id TEXT PRIMARY KEY, semantic_event_id TEXT) WITHOUT ROWID;
        CREATE TABLE alert_acknowledgement_projection (alert_id TEXT PRIMARY KEY);
        """

    private static func temporaryDatabaseURL(_ suffix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DefenseClaw-monitor-\(suffix)-\(UUID().uuidString).db")
    }

    private static func cleanup(_ url: URL) {
        for suffix in ["", "-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
    }

    private static func execute(_ url: URL, _ sql: String) {
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            fatalError("could not create test database")
        }
        defer { sqlite3_close(database) }
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &error) == SQLITE_OK else {
            let detail = error.map { String(cString: $0) } ?? "unknown SQLite error"
            sqlite3_free(error)
            fatalError(detail)
        }
    }

    private static func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        if !condition {
            fputs("FAIL: \(message())\n", stderr)
            exit(1)
        }
    }
}
