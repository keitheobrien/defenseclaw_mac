# Monitor cluster coverage audit — Overview, Alerts, Logs, Audit, Activity

Scope: DefenseClawMac @ acabf4d (v1.1.40) vs runtime TUI 1.0.13. Read-only audit.
TUI paths are relative to `cli/defenseclaw/` in `dc-1.0.13`; Mac paths are relative to `DefenseClawMac/`.
Status: PRESENT / PARTIAL / MISSING / WRONG (behaves differently from the runtime). "n/a" = not a TUI capability.

Ground truth captured from the live 1.0.13 install (read-only):
- `/health` top-level keys: acp, ai_discovery, ai_runtime, api, application_protection, config, connector, connectors[], gateway, guardrail, policy, provenance, routing, started_at, telemetry, uptime_ms, watcher. **No `sinks`, no `sandbox`.** `gateway.state = "disabled"` (no OpenClaw fleet) on a hook-only roster (claudecode + codex). `connectors[].last_activity_at` is present.
- `audit_events` columns: id, timestamp, action, target, actor, details, structured_json, severity, run_id, connector, step_idx, enforced, rule_pack_dir, bucket, event_name, trace_id, request_id, session_id, agent_name, agent_instance_id, policy_id, destination_app, tool_name, tool_id, schema_version, content_hash, generation, binary_version, agent_id, sidecar_instance_id, source, signal, bucket_catalog_version, payload_json, projected_record_json, record_schema_version, projection_hash, redaction_profile, mandatory, turn_id, evaluation_id, scan_id, finding_id, enforcement_action_id, payload_hmac, integrity_algorithm, integrity_key_id, retention_timestamp_unix_nano, record_sha256. **No `event_type` / `type` column.**
- Native v8 rows (bucket set, event_name not `legacy.audit.*`) have `structured_json` NULL and their fields in `payload_json`; `legacy.audit.*` compat rows keep `structured_json` and no `payload_json`.
- Row counts: `connector-hook` 74 (all `action=allow`, all carry `would_block=false`), `hook_decision` 973, `audit_hook_lone` 899, `compliance.activity` 671, `enforcement.action` 26,374, `alert_acknowledgement_projection` 1,180, `activity_events` 0, `judge_responses` 0, `network_egress_events` 0, `findings` 0, `scan_findings` 118, `scan_results` 28,439. Newest 1,000 audit rows span about 100 seconds.
- `defenseclaw alerts --json --limit 500`: 500 rows spanning 37 minutes (405 HIGH `watcher-block`, 95 `scan-finding`); keys: action, actor, agent_depth, agent_identity_id, agent_instance_id, connector, decision, details, id, location, rule, scanner, session_id, severity, surface, target, timestamp, user (plus route, sandbox, path, moved_to, description, next_step when present). Takes about 0.8 s per run.
- `doctor_cache.json` on disk is an old schema-1 file; 1.0.13 writes schema 2 (`schema_version, run_id, mode, passive, outcome, exit_code, summary, repair_summary, repairs`, checks with `check_id, section, reason_code, remediation, duration_ms`).
- `config.yaml` here is `config_version: 9` (`openshell:` spelling); 1.0.13 also reads version 10 (`sandbox:`).

## 1. Overview

| # | Capability | TUI (file:line, symbol) | Mac (file:line, symbol) | Status | Note |
|---|---|---|---|---|---|
| O1 | Header: version, uptime | tui/app.py:9266 `_overview_renderable` | Features/OverviewView.swift:266 `statusHeader` | PRESENT | |
| O2 | Notices list (first 4) | tui/app.py:9310; overview_state.py:890 `build_notices` | OverviewView.swift:166 `noticesCard`; App/AppState.swift:2151 `overviewNotices` | PRESENT | Mac shows 3 plus "Show N More". |
| O3 | Notice: audit history loading | overview_state.py:901 | — | MISSING | Cosmetic. |
| O4 | Notice: not set up yet | overview_state.py:909 | FirstRunView flow | PRESENT | Different surface. |
| O5 | Notice: "First time?" | overview_state.py:918 | AppState.swift `overviewNotices` | PRESENT | |
| O6 | Notice: gateway health failed / status not available / not running | overview_state.py:925-943 | `overviewNotices` ("Gateway is offline") | PARTIAL | One message for all three states; no failure detail. |
| O7 | Notice: gateway starting / reconnecting (info) | overview_state.py:944 | `overviewNotices` | PARTIAL | Mac treats any state other than running/disabled as offline (error + Start button). |
| O8 | Notice: standalone hint, suppressed when the fleet uplink is unused | overview_state.py:946, :1494 `gateway_standalone_hint`, :1478 `_fleet_uplink_unused` | `overviewNotices` (`gatewayStandalone`) | WRONG | Mac shows the fleet hint on hook-only rosters. Verified on the live install. |
| O9 | Notice: connector roster degraded | overview_state.py:949 | `overviewNotices` | PRESENT | |
| O10 | Notice: guardrail off (two wordings) | overview_state.py:955-963 | `overviewNotices` | PARTIAL | Missing "Guardrail is off - no connector is guarded". |
| O11 | Notice: guardrail profile lookup error | overview_state.py:964 | DataLayer/GatewayClient.swift:619 ("Lookup error" row in Effective policy card) | PARTIAL | Shown only inside the collapsed Configuration section. |
| O12 | Notice: skill-scanner unavailable | overview_state.py:973 | `overviewNotices` | PRESENT | |
| O13 | Notice: silent LLM bypass (5 min) | overview_state.py:980; event_models.py:77 | `overviewNotices`; AppState.swift `refreshAlerts` | PRESENT | |
| O14 | Notice: telemetry export failing | overview_state.py:988, :1877 `failing_export_destinations` | — | MISSING | |
| O15 | Notice: Doctor found N failures | overview_state.py:1009 | `overviewNotices` | PRESENT | |
| O16 | Notice: Doctor checked N removed destinations | overview_state.py:1016, :1186 `_doctor_destination_removed` | — | MISSING | |
| O17 | Notice: stale failures, /health disagrees | overview_state.py:1024 | `overviewNotices`; AppState.swift:2265 `liveHealthContradicts` | PRESENT | |
| O18 | Notice: Doctor cache stale (15 min, or more than 5 min in the future) | overview_state.py:400 `is_stale` | DataLayer/DoctorCache.swift:52 `isStale` | PARTIAL | No clock-skew branch. |
| O19 | Notice: Doctor repairs failed / blocked | overview_state.py:1034-1048 | — | MISSING | `repair_summary` / `repairs` not parsed. |
| O20 | Notice: last Doctor run failed outcome / needs operator attention | overview_state.py:1049-1069, :476 `outcome_state` | — | MISSING | `outcome`, `exit_code`, `schema_version` not parsed. |
| O21 | Notice: missing required API keys | overview_state.py:1071 | `overviewNotices` | PRESENT | |
| O22 | Notice: connector drift | overview_state.py:1096 | `overviewNotices` | PRESENT | Remedy text differs. |
| O23 | Notice: idle connector (single) uses any guarded traffic | overview_state.py:2068 `_connector_saw_traffic`, :2110 | `overviewNotices` (`primary.requests == 0`) | PARTIAL | Ignores tool_inspections, tool_blocks, subprocess_blocks, Cowork. |
| O24 | Notice: idle (multi-connector) only when no connector saw traffic | overview_state.py:1108-1121 | `overviewNotices` | WRONG | Mac emits the primary connector's notice regardless of the others. |
| O25 | Notice: gateway is elevated (sudo) | overview_state.py:1124 | — | MISSING | |
| O26 | Notice: runtime findings unobserved / Runtime watching or degraded | overview_state.py:1133-1151 | — | MISSING | |
| O27 | Notice: routing tile | overview_state.py:1152 | — | MISSING | |
| O28 | Quiet fallback replaced by "N critical/high alerts need review" | tui/app.py:10474 `_overview_alert_review_notice` | OverviewView.swift `noticesCard` | PARTIAL | Mac always says "Runtime signals are quiet." (header shows the count). |
| O29 | Config error banner | tui/app.py:10497 | `overviewNotices` (`config.loadError`) | PRESENT | |
| O30 | Tile: Hook Calls value = persisted all-time totals | tui/app.py:7047-7050; db.py:1081 `connector_hook_event_stats` | DataLayer/AuditStore.swift:560 `overviewHookCallCount`; AppState.swift:923 | WRONG | Mac counts `connector-hook` rows in the newest 500 rows. Live: TUI basis 973, Mac window about 0-1. |
| O31 | Tile: Hook Calls detail (allowed / warned / blocked, top event, per-connector split, outside roster) | tui/app.py:7060-7150 | OverviewView.swift:648 `enforcementTilesCard` ("Latest 500 audit events") | MISSING | |
| O32 | Tile: Blocks value = persisted block total; detail "most blocked: X xN" | tui/app.py:7053, :7098 | AuditStore.swift:574 `overviewBlockCount` | WRONG | Newest-500 window; no top target. |
| O33 | Tile: Findings count plus severity breakdown | tui/app.py:6964-6972 | `enforcementTilesCard` | PARTIAL | Count present; breakdown missing. |
| O34 | Tile: Guardrail ON / OFF / DOWN with mode, port, LLM, HITL, judge, fallbacks | tui/app.py:6975-7015 | `enforcementTilesCard` | PARTIAL | No DOWN when the gateway is stopped; fewer details. |
| O35 | Tile trend sparklines | widgets/native_metrics.py | Activity 24 h histogram | PARTIAL | Different visual. Mac histogram labels every non-block row "allowed". |
| O36 | Tile click opens Logs / Audit / Alerts | tui/app.py `target_panel` | `enforcementTilesCard` | PRESENT | |
| O37 | SERVICES: Gateway row shows sidecar availability when the fleet uplink is unused | overview_state.py:1356 `subsystem_state`, :1467 `gateway_detail` | AppState.swift:1817 `services` (`gatewayDetail`) | WRONG | Mac shows "Gateway disabled — no OpenClaw fleet configured". Verified live. |
| O38 | SERVICES: Agent row (aggregate, idle and not-running suffixes) | overview_state.py:1631, :1658 `agent_detail` | `services` (`agentState`, `agentDetail`) | PARTIAL | No "idle", no "not running: X", raw tool-inspection mode. |
| O39 | SERVICES: Watchdog (singular forms, admission scanning off) | overview_state.py:1742 | `services` (`watchdogDetail`) | PARTIAL | |
| O40 | SERVICES: Guardrail | overview_state.py:1818 | `services` (`guardrailDetail`) | PRESENT | |
| O41 | SERVICES: API | overview_state.py:1443 | `services` | PRESENT | |
| O42 | SERVICES: Sinks row hidden unless reported | tui/app.py:9379; overview_state.py:1360 | `services` (default "disabled") | WRONG | Mac shows "Sinks disabled" although /health has no sinks key. Cosmetic. |
| O43 | SERVICES: Telemetry degraded on failing exports | overview_state.py:1404 | `services` | PARTIAL | Raw state only. |
| O44 | SERVICES: AI Discovery | overview_state.py:1849 | `services` (`aiDetail`) | PRESENT | |
| O45 | SERVICES: Sandbox row | overview_state.py:1413 (`health.sandbox` else "disabled"); gateway down: :1369 uses `cfg.sandbox_enabled` | `services` (`state("sandbox")`, default "disabled") | PRESENT | While the gateway is up the row is /health only, so no config key is read. |
| O46 | SERVICES with gateway down: per-service offline / disabled list | overview_state.py:1365-1373 | OverviewView.swift:403 `servicesCard` (unreachable hint) | PARTIAL | Mac hides the rows, so the `sandbox.enabled` distinction is never shown. |
| O47 | RUNTIME box (health title, findings, processes, connections, planes, next action) | tui/app.py:10013 `_overview_runtime_panel` | — | MISSING | Not on the Mac Overview. |
| O48 | OBSERVABILITY destinations and storage lines | tui/app.py:10215 | OverviewView.swift:885 `observabilityCard`; RuntimeOverviewSummary.swift | PRESENT | |
| O49 | ENFORCEMENT box (active alerts, total scans, calls, blocks, skills / MCPs, silent bypass, connector coverage) | tui/app.py:10585-10640 | OverviewView.swift:952 `activityCard`, `connectorCoverageRows` | PRESENT | Calls and blocks inherit O30 / O32. |
| O50 | CONFIGURATION rows | tui/app.py:10519-10545 | AppState.swift:2457 `configurationRows` | PRESENT | |
| O51 | CONFIGURATION Cowork rows | overview_state.py:148 `cowork_overview_rows`, :106 `cowork_line` | — | MISSING | No Cowork surface anywhere in the Monitor panels. |
| O52 | CONNECTORS table: columns | tui/app.py:10090 | OverviewView.swift:524 `connectorCard` | PRESENT | |
| O53 | CONNECTORS: CALLS / BLOCKS / ALERTS from persisted totals | tui/app.py:8443 `_overview_connector_rows`, :7659 | AppState.swift:2354 `connectorTableRows`; pulse enrichment near :820 | WRONG | Mac uses /health restart-scoped `requests`, falling back to `connectorStatsAllTime` (connector-hook rows only). |
| O54 | CONNECTORS: LAST ACTIVITY = max(/health `last_activity_at`, persisted newest) | tui/app.py:8420 `_connector_last_activity` | AuditStore.swift:728 `connectorStats` | WRONG | `last_activity_at` is not parsed; attribution by `connector=` in details misses native rows. |
| O55 | CONNECTORS: status "offline (gateway not running)", OpenCode "degraded" without a health row | tui/app.py:8487-8497 | `connectorTableRows` ("unknown") | PARTIAL | |
| O56 | SCANNERS box (skill-scanner, credentials, overrides, policy, coverage) | tui/app.py:10690-10712 | OverviewView.swift:788 `scannersCard`; ScannerProbe.swift | PRESENT | Mac superset. |
| O57 | DOCTOR box: summary parts, age, stale, top checks, all green | overview_state.py:1207 `doctor_box` | AppState.swift:2297 `doctorBox`; OverviewView.swift:980 `doctorCard` | PRESENT | |
| O58 | DOCTOR box: Outcome line, Repairs line, "gateway stopped after this run" note, "destination removed" | tui/app.py:9745-9775; overview_state.py:1250-1262 | — | MISSING | Depends on schema-2 cache fields. |
| O59 | DISCOVERED AI AGENTS box | overview_state.py:1298 | OverviewView.swift:1113 `aiCard` | PRESENT | |
| O60 | Quick action `s` → `defenseclaw skill scan --all` | overview_state.py:667 `QUICK_ACTIONS` | OverviewView.swift:332 `quickActionsCard` | PRESENT | Same argv. |
| O61 | Quick action `d` / Run Doctor → `defenseclaw doctor` | overview_state.py:669; tui/app.py:6244 | OverviewView.swift:1309 `runDoctor` | PRESENT | Same argv. |
| O62 | `G` / Start, Restart Gateway → `defenseclaw-gateway start|restart` | tui/app.py:12194, :6237 | AppState.swift `runGatewayLifecycle` | PRESENT | |
| O63 | `z` / Enable or Run AI Discovery → `defenseclaw agent discovery enable --yes` / `scan` | tui/app.py:12198, :6249 | `aiCard` (text hint only); AIDiscoveryActionPolicy.swift:34 | PARTIAL | Button lives in the AI Discovery panel, not on Overview. |
| O64 | `i`, `l`, `p`, `g`, `m`, Enter drill-down | tui/app.py:12203-12225 | sidebar, tiles, `ConnectorFilterChip`, "Open X Alerts" | PRESENT | |
| O65 | `b` Notify → modal → `defenseclaw setup notifications on|off --yes` | screens/notifications.py:33; tui/app.py:12226 | DataLayer/CommandRegistry.swift:259 (palette entry) | PARTIAL | Palette only; no current-state modal. |
| O66 | Fill Missing Keys → `defenseclaw keys fill-missing` | tui/app.py:6267 | CommandRegistry.swift:394 (palette); notice opens Setup | PARTIAL | |
| O67 | `u` Upgrade, `X` Uninstall | overview_state.py:678-679 | runtime update flow; CommandRegistry.swift:421-424 | PRESENT | Outside this cluster. |
| O68 | Refresh cadence (2 s render, 3 s health, 15 s runtime, 30 s AI usage, 60 s slow) | tui/app.py:2397-2441 | AppState.swift:729 `startPulse` (5 s) | PRESENT | |

## 2. Alerts

| # | Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|---|
| A1 | Source: newest 500 alert rows plus an actionable priority lane | services/v8_event_history.py:667 `_load(alert_only=True)`; panels/alerts.py:635 `refresh` | AppState.swift:943 (`alerts --json --limit 500`); DataLayer/RuntimeV1Alerts.swift:6 `parse` | PARTIAL | Newest 500 of any severity; older HIGH / CRITICAL fall out. One 0.8 s CLI process per 5 s pulse. |
| A2 | Scope chips: Actionable (default), All, Critical, High, Medium, Low; `h`/`l`; Esc resets | panels/alerts.py:810, :833; tui/app.py:1732 | Features/AlertsView.swift:381 (All + four severities) | PARTIAL | No Actionable scope. |
| A3 | Summary: Actionable N · In scope N · C/H/M/L · N selected | panels/alerts.py:1171 `summary_text` | AlertsView.swift:363 `header` | PARTIAL | Four severity cards only. |
| A4 | Detection-only line (24 h) | panels/alerts.py:1193; db.py:1661 | AlertsView.swift:407 `detectionOnlyLine`; AuditStore.swift:432 | PRESENT | Same text and SQL. |
| A5 | Search: free text over severity, action, target, details, facts and the Details cell; `connector:<name>` token | panels/alerts.py:725, :766 `_matches_shown_text` | AlertsView.swift:49-54 | PARTIAL | Facts (rule, scanner, decision) are not searched; no `connector:` token. |
| A6 | Columns: Sel, Severity, Time (`%b %d %H:%M`), Action, [Connector], Target, Details | panels/alerts.py:1210 | AlertsView.swift:98-134 | PARTIAL | Time has no date; no Connector column. |
| A7 | Details cell: rule · decision, or the summary | panels/alerts.py:2061 `_alert_details_label` | Models.swift:501 `AlertRow.details` | WRONG | Finding rows read "scanner=hook-rules". |
| A8 | Target cell: connector · phase; Cowork and Copilot spellings | panels/alerts.py:2036; alert_semantics.py:77, :140 | Models.swift:493 | PARTIAL | `surface` is not read. |
| A9 | Severity buckets (WARNING → MEDIUM, ERROR → HIGH) | panels/alerts.py:1594 | RuntimeV1Alerts.swift:27 | PRESENT | |
| A10 | Mark (Space), select all (`a`), clear (`X`) | panels/alerts.py:1031-1042 | native table selection | PRESENT | |
| A11 | `x` / Ack selected → `defenseclaw alerts acknowledge --id <id>… [--yes]` | panels/alerts.py:1103, :1708 `_alert_id_command_args` | AppState.swift:1122 `acknowledge`; DataLayer/AlertDispositionCommand.swift:27 | WRONG | Mac runs `alerts acknowledge --severity <SEV>` with "y" on stdin: the whole class. |
| A12 | `d` → `defenseclaw alerts dismiss --id …` | panels/alerts.py:1071 | AppState.swift:1185 `dismiss` (local hide); :1168 `dismissViaCLI` has no caller | MISSING | |
| A13 | `c` / Dismiss filtered (destructive confirm) | panels/alerts.py:1122 | — | MISSING | |
| A14 | `C` / Dismiss all loaded | panels/alerts.py:1138 | Features/MenuBarPopover.swift:285 ("Acknowledge All…", by severity class) | MISSING | |
| A15 | Confirm text names the alerts | panels/alerts.py:1673-1705 | AlertsView.swift:438-458 | PARTIAL | Mac text describes class-wide acknowledgement. |
| A16 | `y` copy detail (multi-line, IDs) | panels/alerts.py:1489 `copy_detail_text` | AlertsView.swift:233 | PARTIAL | One line. |
| A17 | Detail: Severity, Action, Target, facts (Connector, Surface, Rule, Scanner, Decision, Route, Sandbox, File, User, Agent, Instance, Session, Depth), Timestamp, Summary / Details | panels/alerts.py:1423 `detail_pairs`, :1357 `get_detail_info` | AlertsView.swift:215 `alertInspector` | PARTIAL | No Surface, `description`, `next_step`; labels are "Agent Identity Id" etc. |
| A18 | Detail: Run ID, Trace ID, Request ID, Session ID | panels/alerts.py:1466-1473 | `alertInspector`; AlertsView.swift:339 skips hydration for runtime-alert rows | PARTIAL | Only Session (from JSON). |
| A19 | Detail: findings by run, remediation; history for target (5) | panels/alerts.py:1779, :1812 | AlertsView.swift:324 `loadSelectedDetail` | PRESENT | |
| A20 | `r` refresh | panels/alerts.py:1043 | AlertsView.swift:176 | PRESENT | |
| A21 | Connector filter | panels/alerts.py:779 | `ConnectorFilterChip` | PRESENT | |
| A22 | Empty states | panels/alerts.py:1270 | AlertsView.swift:83 | PRESENT | |
| A23 | Failure feedback for a disposition command | tui/app.py `_confirm_and_run_intent` | AppState.swift `ackError` (read only in MenuBarPopover.swift:266) | PARTIAL | Alerts panel does not show `ackError`. |

## 3. Logs and judge history

| # | Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|---|
| L1 | Four sources (Gateway, Verdicts, OTEL, Watchdog), `h`/`l` | panels/logs.py:41 | Features/LogsView.swift `streamPicker`; Models.swift:588 `LogStream` | PRESENT | |
| L2 | Presets All, No Noise (default), Important, Errors, Warnings+, Scan, Drift, Guardrail, Hooks (`f`, `e`, `w`) | panels/logs.py:59, :1110 `line_matches_current_filter` | Models.swift:607 `LogPreset.matches` | PARTIAL | No Noise lacks the actionable-signal rule; Errors / Warnings+ use severity not text; Scan lacks "finding"; Drift lacks "rescan". |
| L3 | Verdicts chips: action (exact), type (exact), severity (exact, plus HIGH+) | services/gateway_log_views.py:44-60, :755 | LogsView.swift:54, :67 `applyFilter`, :227 `severityPicker` | PARTIAL | Severity is a floor only; action is a substring. |
| L4 | Search with `connector:<name>` token | panels/logs.py:1120 | LogsView.swift `applyFilter` | PARTIAL | Plain substring. |
| L5 | Pause / LIVE badge, follow tail (`Space`, `G`, `g`) | panels/logs.py:970-1000 | LogsView.swift Auto-scroll toggle | PRESENT | |
| L6 | Detail: Timestamp, Event type, Severity, Action, Stage, Direction, Model, Provider, Request / Run / Trace / Span / Session ID, Categories, Latency, Judge fields, Subsystem, Transition, hook rows, Error fields, Raw JSON | services/gateway_log_views.py:590 `detail_pairs` | LogsView.swift:384 `logInspector` | PARTIAL | Mac: First, Last, Stream, Event, Action, Severity, Connector, Occurrences, raw JSON. Correlation IDs are not selected by AuditStore.swift:213 `canonicalHistory`. |
| L7 | `J` (Verdicts): judge response history, last 20, from `judge_bodies.db` and `audit.db` `judge_responses` | panels/logs.py:966; services/judge_history.py:113; screens/judge_history.py:126 | — | MISSING | |
| L8 | `b`: notifications toggle | panels/logs.py:968 | palette only | PARTIAL | See O65. |
| L9 | Row text (VERDICT / JUDGE / SCAN / FINDING / ACT / V8 lines) | services/gateway_log_views.py:330, :322 | DataLayer/EventStreamReader.swift:258 `replaceCanonicalHistory` | PARTIAL | Mac: "event_name action — reason". |
| L10 | Event type mapping; health rows with ERROR severity are "error" | services/gateway_log_views.py:307-320 | EventStreamReader.swift:279-289; Models.swift:48 `Severity.parse` | WRONG | ERROR parses to INFO, so those rows become "diagnostic" and leave Verdicts. No ERROR rows exist in the live DB. |
| L11 | Compat rows take their body from `projected_record_json.$.body` | services/v8_event_history.py:812-816 | EventStreamReader.swift:267 | PARTIAL | Mac reads `payload_json` only. |
| L12 | Canonical window 1,000 rows; raw tails 512 KiB | services/v8_event_history.py:62; panels/logs.py:1355 | AuditStore.swift:213; EventStreamReader.swift:32-33 | PRESENT | Mac keeps 2,000 lines, TUI 5,000. |
| L13 | Line count, redaction entry point, empty and error texts | panels/logs.py:454; tui/app.py `_logs_body_text` | LogsView.swift `resultCount`, `redactionButton` | PRESENT | |

## 4. Audit

| # | Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|---|
| U1 | Default view hides routine rows; "N routine hidden, l shows all" | panels/audit.py:387 `refresh`, :590; db.py:907, :922 | Features/AuditView.swift:363 `load` | PARTIAL | Mac default is All. |
| U2 | Chip Risk | panels/audit.py:1097-1107 | AuditView.swift:381 | WRONG | Mac: severity HIGH / CRITICAL only; no ERROR, blocks, would-blocks or failures. |
| U3 | Chip Blocks | panels/audit.py:1108-1128; db.py:871 | AuditView.swift:382; AuditStore.swift:255 `recentEvents` | WRONG | Mac matches "block" in details, so every allow row with `would_block=false` is listed (74 of 74 hook rows live); blocks recorded only in the record body (`enforced=1`, `defenseclaw.guardrail.effective_action=block`) are missed. |
| U4 | Chip Scans (action only) / Credentials | panels/audit.py:1129-1132 | AuditView.swift:383-384 | PARTIAL | Mac also matches details. |
| U5 | Blocks: one row per decision | panels/audit.py:1137 `_without_duplicate_hook_decisions` | — | MISSING | |
| U6 | Window: newest 500 plus all older blocks; header says so | panels/audit.py:1062, :267 | AuditView.swift paging (200, "Load older events") | PRESENT | Different mechanism. |
| U7 | Search: AND terms, `field:value` for action, actor, connector, decision, details, id, run, severity, target, type | panels/audit.py:1188 | AuditStore.swift:255 (`LIKE` on action, target, details) | PARTIAL | Whole-database reach on Mac, no field tokens. |
| U8 | `t` same target, `u` same run | panels/audit.py:484, :497 | AuditView.swift `filterSameTarget`, `filterSameRun` | PRESENT | Applies to loaded rows. |
| U9 | `e` export JSON (id, timestamp, action, target, actor, details, severity, run_id) | panels/audit.py:365, :876 | AuditView.swift:408 `prepareExport` | PRESENT | Same keys. |
| U10 | Column TYPE from the action | panels/audit.py:1038 `_target_type_from_action` | AuditStore.swift:184 `decodeAuditEvent` (`event_type` / `type`) | WRONG | Always "audit": those columns do not exist. |
| U11 | Columns TARGET / DETAILS fall back to structured facts on native rows | panels/audit.py:1506, :1550; db.py:790 | AuditView.swift:160 `table` | PARTIAL | Native rows show blank target and the event name. |
| U12 | Column CONNECTOR (multi-connector); connector column wins over details | panels/audit.py:50, :1645 | `decodeAuditEvent` | PARTIAL | No column; details win over the column. |
| U13 | Severity shown for hook rows uses the decision severity | panels/audit.py:1077 | — | PARTIAL | ERROR shows as INFO. |
| U14 | Detail: Time, Event ID, Action, Target, Severity, Actor, Connector, Run ID | panels/audit.py:621 | AuditView.swift:234 `auditInspector` | PRESENT | |
| U15 | Detail: Decision, Mode, Would block, Rules, Reason, Judge, ACP method, ACP client, Hook from the record body | panels/audit.py:1657 `_STRUCTURED_FACTS`; db.py:1736 `get_event` | AuditStore.swift:310 `event(id:)` | MISSING | Mac reads `structured_json` only, which is NULL on native rows. |
| U16 | Detail: Change (`defenseclaw.admin.diff`) | panels/audit.py:1586 | — | MISSING | |
| U17 | Detail: Current State (actions table) | panels/audit.py:1026 | — | MISSING | |
| U18 | Detail: key=value rows with redaction prettifier | panels/audit.py:1471 | DataLayer/StructuredDetailParser.swift:13 | PRESENT | Labels differ (Action vs Decision). |
| U19 | Detail: Related = same run within 120 s nearest first, then same target | panels/audit.py:999 | AuditView.swift:333; AuditStore.swift:288 | WRONG | Mac takes the newest 12 rows of the run. |
| U20 | Detail: findings by `findings.scan_id = run_id` | panels/audit.py:914 | AuditStore.swift:318 `scanFindings` | PARTIAL | Mac lists scan_results of the whole run. |
| U21 | Order by `retention_timestamp_unix_nano` | db.py:1397 | `ORDER BY timestamp DESC, rowid DESC` | PARTIAL | |
| U22 | Error and loading states | panels/audit.py:404, :769 | AuditView.swift empty state | PARTIAL | A locked database reads as "No audit events". |

## 5. Activity

| # | Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|---|
| C1 | Tabs Commands / Mutations | panels/activity.py:329 | Features/ActivityView.swift `ActivityTab` | PRESENT | |
| C2 | Command list, output view, cancel, clear | panels/activity.py:120-300; tui/app.py:6456 | ActivityView.swift:208 `commandInspector`; CommandActivityStore.swift | PRESENT | |
| C3 | Meta footer (config reloaded, gateway restarted, doctor cache refreshed, next) | panels/activity.py:152 | Side Effects column, "Next" row | PRESENT | |
| C4 | Copy output (`Y`), save log (`Ctrl+S`), diagnose (`D`) | tui/app.py:1335-1343 | App/DefenseClawApp.swift:145-160 | PRESENT | |
| C5 | Rerun last command (`!`, Rerun button) | tui/app.py:12668 | — | MISSING | |
| C6 | Stdin forwarding to a running command | tui/app.py `_forward_activity_stdin` | — | MISSING | Mac commands are non-interactive by design. |
| C7 | Mutations source: newest 500 `compliance.activity` / `enforcement.action` rows | services/v8_event_history.py:401 `load_mutations` | ActivityView.swift:287 `loadMutations`; EventStreamReader.swift:323; AuditStore.swift:680 | WRONG | Mac derives them from the newest 1,000 mixed rows (about 100 s here) and the empty `activity_events` table. |
| C8 | Mutation actor / target keys | panels/activity.py:76-97 | EventStreamReader.swift:324-327 | PARTIAL | Missing `defenseclaw.admin.actor_ref`, `defenseclaw.admin.target_ref`. |
| C9 | Mutation reason | panels/activity.py:50 `_mutation_reason` | EventStreamReader.swift:331 | PARTIAL | Mac repeats the event name. |
| C10 | Enter shows the change (`defenseclaw.admin.diff`, before / after state) | panels/activity.py:30 `_mutation_diff`, :448 | ActivityView.swift:272 `mutationInspector` | MISSING | `beforeJSON` / `afterJSON` are always empty on canonical rows. |

## 6. Status strip

| # | Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|---|
| S1 | Gateway, Watchdog, Guardrail, alerts count, connector, version | widgets/status_strip.py:60 `status_segments` | OverviewView.swift `statusHeader`; MenuBarPopover.swift | PRESENT | |
| S2 | Keys missing, redaction label, policy posture, applied policy | widgets/status_strip.py:76-92 | Scanners card, Configuration, Effective policy card | PRESENT | Different placement. |

## 7. 1.0.11 → 1.0.13 changes in this cluster

| # | Change | Evidence | Mac | Status |
|---|---|---|---|---|
| X1 | `sandbox_enabled` reads `config.sandbox.enabled` | tui/app.py:16770; overview_state.py:317 | Sandbox service row reads /health only (O45), so it needs no config key. `AppState.sandboxesWatched` read `openshell.enabled` at acabf4d; the working tree now reads `config.raw.sandboxValue("sandbox.enabled")` (changed by the concurrent edit during this audit) | PRESENT in working tree |
| X2 | Judge history ignores a config with a wrong-shape sandbox block | services/judge_history.py:292 | Feature absent (L7) | MISSING |
| X3 | `cmd_status`: sandbox wording, `_enterprise_profile` shape guard | commands/cmd_status.py:98, :402, :3031 | Not consumed by the Monitor panels | n/a |
| X4 | `cmd_doctor`: new checks (Semantic tool-result worker, Hermes profiles, Hermes hooks per profile, file-drop kernel, pack-differs row, Anthropic probe rows); cache write skipped under `.install.lock` | commands/cmd_doctor.py:455-461, :14868, :10957 | Checks arrive through the cache generically | PRESENT |
| X5 | `Store.connector_hook_event_answered` | db.py:945 | Not used by the Monitor panels | n/a |
| X6 | New audit actions (`config.machine_owner.*`, `rights-only-heal`) | audit_actions.py:82-84, :123 | Generic rows | PRESENT |
| X7 | `host.id`, `user.id` in record bodies | live rows | TUI Audit detail does not label them; TUI Logs shows them in Raw JSON. Mac Logs raw event shows them; Mac Audit does not (U15) | PARTIAL |
| X8 | Detection Engine v2 | panels/alerts.py, logs.py, audit.py, gateway_log_views.py, v8_event_history.py unchanged between tags | No new rendered fields to port | PRESENT |
