# Govern and Discover audit: TUI 1.0.13 vs DefenseClawMac @ acabf4d (v1.1.40)

Read-only audit. Three slices: (1) Registries, Policies, Routing; (2) Skills, MCPs, Plugins, Tools catalogs; (3) Inventory, AI Discovery, Runtime.

Row totals across slices: PRESENT 123, PARTIAL 57, MISSING 21, WRONG 12 (informational n/a rows excluded).

---

# Coverage: Registries, Policies, Routing (TUI 1.0.13 vs DefenseClawMac @ acabf4d)

Paths: TUI = `cli/defenseclaw/tui/...` under `dc-1.0.13`; CLI = `cli/defenseclaw/...`; Mac = `DefenseClawMac/...`.
Status: PRESENT / PARTIAL / MISSING / WRONG. "n/a" rows are informational and not counted.

Changed 1.0.11 -> 1.0.13 in this slice: `tui/panels/registries.py` (+8, entry "Error" field), `tui/services/registry_cache.py` (+2, `error`), `commands/cmd_registry.py` (+28, text-mode error detail only), `tui/services/policy_state.py` (`config.sandbox.pack`, text "sandbox.pack"), `commands/cmd_routing.py` (+34, long-context price tier, `pricing list` alias). Unchanged: `tui/policy_panel.py`, `tui/screens/policy_picker.py`, `tui/routing_panel.py`, `tui/services/routing_state.py`.

Ground truth run on this host (runtime 1.0.13, read-only): `registry list --json` (`[]`), `registry --help`, `registry add --help`, `routing status --json`, `routing usage --json --since 7d --by model`, `routing pricing show --json` (`{}`: no price table here), `--help` for every routing subcommand, `sandbox pack list -o json`, and the app's own read-only `Resources/policy_catalog_bridge.py` under the runtime venv python (exit 0, 7 views, scopes global/claudecode/codex).

## Registries

| # | TUI / CLI capability (symbol, file:line) | Mac counterpart (symbol, file:line) | Status | Note |
|---|---|---|---|---|
| R1 | Sub-tabs Sources / Entries / Approved (`TAB_NAMES` panels/registries.py:37; `h`/`l`) | `RegistryTab` Features/DiscoverViews.swift:912; segmented Picker :970 | PRESENT | |
| R2 | Sources columns ID, Kind, Content, On, Status, Entries, C/W/B/E, Last Sync (`data_table_columns` :342) | `sourcesTable` DiscoverViews.swift:1159 | PRESENT | Mac splits Clean / Warn / Block-Error, shows relative Last Sync and the full status. |
| R3 | Entries columns Source, Name, Type, Status, Severity, A/R, Location | `entriesTable` :1198 | PARTIAL | Severity: `entry_severity_label` (:695) prints `CLEAN` for a clean zero-finding entry and `-` otherwise; Mac prints the raw severity upper-cased (e.g. `INFO`). Status is not remapped to `rejected` (R15). |
| R4 | Approved tab = approved entries only (`visible_entries` :264) | `filteredEntries` :945 | PRESENT | |
| R5 | `s` sync selected source (also from an entry row): `registry sync <id> --json` (`sync_source_intent` :539) | `RegistryCLIArguments.sync` DataLayer/RegistryStore.swift:297; `syncSelected` DiscoverViews.swift:1327 | PRESENT | TUI confirm names the cost (`SYNC_CONSEQUENCE` :489); Mac runs directly. |
| R6 | `S` sync all: `registry sync --all --json` (:548) | `RegistryCLIArguments.syncAll` RegistryStore.swift:301 | PRESENT | |
| R7 | `a` approve: `registry approve <src> <name> --type T --json` with consequence modal (:557) | `approve` DiscoverViews.swift:1336; args RegistryStore.swift:303 | PARTIAL | Same argv. Mac runs on one click with no confirmation; TUI modal says "Approved entries are promoted even without a clean scan and stay approved across syncs; NAME is promoted into policy now." |
| R8 | `x` reject: `registry reject <src> <name> --type T --json` (:570) | `reject` :1347; confirmationDialog :1113 | PRESENT | Wording differs. |
| R9 | `e` require toggle: `registry require --type skill\|mcp --enabled\|--disabled --json` (:311, `require_type_intent` :598) | `toggleRequirement` DiscoverViews.swift:1351; `setRequired` RegistryStore.swift:311 | PARTIAL | (a) Mac offers it only with an entry selected on Entries/Approved; TUI also on Sources using `source.content` (:320). (b) No confirmation; TUI modal states "Asset policy is off: nothing is blocked yet … Turn enforcement on with: defenseclaw registry require --type T --enabled --enforce" and "Applies to every active connector (N)". (c) Current state read from global `asset_policy.<type>.registry_required` only (DataLayer/ConfigStore.swift:1259); TUI `_registry_required` (:435) needs every active connector's effective policy (`config.py:2779 effective_asset_type_policy`). (d) Success banner "Registry is now required for T entries." ignores result JSON `enforcing:false` (TUI: "· not enforced: asset policy is off", :783). |
| R10 | `d` remove source: `registry remove <id> --non-interactive --json` (:581) | `remove` :1360; dialog :1097 | PRESENT | |
| R11 | `r` refresh (config + index reload) | `load()` :1306 | PRESENT | |
| R12 | Source detail: Kind, Content, Enabled, URL, Last Sync, Status, Fetched At, Publisher, Entries, Clean, Warnings, Blocked, Errors, Rejected, Index Error, Cache Path (`source_detail_info` :662) | `inspectorContent` :1237 | PARTIAL | No "Rejected" count: `rejected_count` is not decoded (`RegistryIndex` RegistryStore.swift:255 has no field). |
| R13 | Entry detail: Source ID, Type, Status, Severity, Findings, Approved, Rejected, Transport, Command, Args, URL, Source URL, Location, Error (`entry_detail_info` :818; Error :840-847 new in 1.0.13) | `inspectorContent` :1256 | PARTIAL | No Error row (STALE-FOR-1.0.13). No separate URL / Source URL rows (only Location). Status lacks "pending (no scan verdict yet; sync the source to scan it)" (`entry_status_label` :704). |
| R14 | Index verdict key `error` (services/registry_cache.py:53, :164; written by `EntryVerdict.to_dict` registries/cache.py:79) | `RegistryStore.decodeIndex` RegistryStore.swift:153-169; `RegistryEntry` DataLayer/Models.swift:2044 | MISSING | STALE-FOR-1.0.13: key never read, so a failed entry shows status `error` with no cause. |
| R15 | `_entry_status`: stored `blocked` + `rejected:true` reads `rejected` (registry_cache.py:174); `blocked_count` recounted when the index has no `rejected_count` (:137); `rejected_count` (:143) | `decodeIndex` RegistryStore.swift:158, :178 | PARTIAL | Older indexes show rejected entries as blocked and inflate the Blocked count; predates 1.0.13 (GAP-2371). |
| R16 | Result line from `--json` output (`registry_result_summary` :711): "ID: fetched N, scanned N, promoted …, blocked N · N errors: first", "· gateway restart failed; run: defenseclaw-gateway restart" | `run` DiscoverViews.swift:1376 | PARTIAL | Fixed strings ("Synced ID."). A sync with any entry error exits 1 (cmd_registry.py:1072-1074) and Mac shows the last 400 characters of raw JSON. |
| R17 | Jump from Skills/MCPs to the entry (`focus_entry` :246; app.py:12417) | none | MISSING | Same gap as the catalogs slice (registry badge / `R`). |
| R18 | Empty states (`empty_state` :391) | `DCEmptyState` :1136-1150 | PRESENT | Wording differs. |
| R19 | `status_note` "Enter on a source shows its full error." (:382) | full status shown in table and inspector | PRESENT | |
| R20 | (beyond the TUI panel) add / enable / disable a source | `AddRegistrySourceSheet` :1454; `RegistryCLIArguments.add` / `setSourceEnabled` RegistryStore.swift:315-340 | PRESENT | Kinds and content types match `registry add --help` at 1.0.13. |
| R21 | Mutation gate | buttons `.disabled(!appState.installationMutationsAllowed)`; `CLIRunner` refuses mutations (DataLayer/CLIRunner.swift:997) | PRESENT | |
| R22 | CLI-only 1.0.13: `registry show` Errors block, `registry entries` error line (`_safe_error_detail` cmd_registry.py:698, :738, :1589) | not used | n/a | Text mode only; JSON unchanged. |

## Policies

The Mac panel projects the runtime's own `PoliciesPanelModel` through `Resources/policy_catalog_bridge.py`, so table cells, detail text and intents come from the installed runtime.

| # | TUI / CLI capability (symbol, file:line) | Mac counterpart (symbol, file:line) | Status | Note |
|---|---|---|---|---|
| P1 | Views Posture / Opt-in packs / Chains / Rule families / Policies / Rule packs / Sandbox packs (`POLICY_VIEWS` services/policy_state.py:54) | `PolicyCatalogView.identifiers` DataLayer/PolicyCatalog.swift:31; bridge loop policy_catalog_bridge.py:122-146 | PRESENT | Verified live on 1.0.13. `PolicyCatalogSnapshot.decode` (:20) requires the exact view set, so a runtime that adds a view fails the whole panel. |
| P2 | Per-view columns (`table` :1677) | bridge `model.table(width=180)` :131; `Table` Features/PoliciesView.swift:63 | PARTIAL | Cosmetic: two synthetic columns ("Name / scope", "Effective settings"); cells keep the TUI's `fit()` truncation (scope 16, pack 22, policy 24, description 40, folder 48). |
| P3 | Header "● default policy · default pack · N of M opt-in packs · K chains (B can block)" (`header` :1556) | none | MISSING | Cosmetic. |
| P4 | Per-view status line (`headline` :1578), e.g. "New sandboxes use the X pack (sandbox.pack); change it in Setup." (:1588, 1.0.13 wording), "Global: blocks …, alerts …", "Scope: S · N of M on", "N bounded chains · ✓ B can block · … · secret flow MODE" | fixed caption PoliciesView.swift:48-51 | MISSING | The 1.0.13 `sandbox.pack` sentence is never shown; the active sandbox pack is only the `●` cell. |
| P5 | `set_config` reads `config.sandbox.pack` (:952-955, renamed from `openshell` in 1.0.13) | bridge `model.set_config(config)` :18 with the runtime's `dc_config.load()` :154 | PRESENT | Inherited from the runtime; live output marks `open` active. |
| P6 | Posture `m`: `guardrail mode observe\|action [--connector C]` (`mode_intent` :360; `_mode_flow` policy_panel.py:606) | bridge :57-61 | PRESENT | Mac lists both values, including the current one. |
| P7 | Posture `b` / `a`: `guardrail block-at\|alert-at LEVEL\|inherit [--connector C]` (`level_intent` :396) | bridge :62-69 | PRESENT | Current value is not filtered out. |
| P8 | Posture `h`: `guardrail hilt on --min-severity S \| off [--connector C] --yes` (`hilt_intent` :424) | bridge :70-88 (runtime `hilt_change_modal`) | PRESENT | |
| P9 | Posture `p` / Rule packs Enter: scope and pack picker, validate, `guardrail use-pack <preset\|path> [--connector C]` (`_rule_pack_flow` policy_panel.py:581) | bridge `pack_actions` :32-47; `PoliciesView.execute` :200 | PARTIAL | No "Custom folder…" option (screens/rule_pack_picker.py:38, :169): a pack folder outside the discovered list cannot be chosen. |
| P10 | Opt-in Space/Enter: `guardrail protection enable\|disable NAME [--connector C]` where C = `command_connector(row)`, empty on a single-connector install (policy_panel.py:740, :1176; policy_state.py:1188) | bridge :95 uses `model.connector_of(model.selected_scope())` | WRONG | On a single-connector install with the connector scope selected the Mac sends `--connector C` (writes `guardrail.connectors.C.rules.protections`); the TUI changes the global pack. Not observable here (two connectors). |
| P11 | Staged opt-in pack: hint "X is staged and can't be turned on yet." (:1525) | bridge returns no actions unless `status == "selectable"` (:92) | PRESENT | |
| P12 | `s` next scope (Opt-in, Families) | Scope Picker PoliciesView.swift:39-43 | PRESENT | |
| P13 | Chains: Secret flow tracking rows with live gateway data (`chain_rows` :1358; `secret_flow_rows` :1052; `_load_secret_flow` policy_panel.py:388, `GET /v1/guardrail/secret-flow` gateway.py:1095, keys `recent_hits`, `tracked_sessions`) | bridge never calls `apply_secret_flow` / `set_secret_flow_error` | WRONG | Live bridge output always carries "── tracked sessions: 0" and "── recent hits: none recorded" (policy_state.py:1069, :1074), whatever the gateway holds. |
| P14 | Rule families (read-only) | bridge | PRESENT | |
| P15 | Policies Enter: picker and `policy activate NAME` with comparison, weaker and side effects (`_policy_activate_flow` policy_panel.py:548) | bridge :99-106 | PRESENT | |
| P16 | Policies `b` / `a`: `policy edit guardrail --block-threshold\|--alert-threshold N [-p NAME]` (`threshold_intent` :373; `_edited_policy` policy_panel.py:938) | bridge :107-115 | PRESENT | |
| P17 | Sandbox packs (read-only; `sandbox pack list -o json`) | `PolicyCatalog.load` PolicyCatalog.swift:87; bridge :23-26 | PRESENT | |
| P18 | `i` / Enter details (`aside` :1894) | bridge `detail_text()` :139; `policyInspector` PoliciesView.swift:118 | PRESENT | |
| P19 | Consequence modal with a weaker-protection warning | sheet + `acknowledgeWeaker` PoliciesView.swift:95-115 | PRESENT | |
| P20 | Errors and empty states (`empty_state` :1629) | `view.error`, `view.empty` | PRESENT | |
| P21 | `r` refresh | Refresh button :46 | PRESENT | |
| P22 | 1.0.13 `guardrail.profile_selection` (strictest \| priority), per-profile `priority`, `profile explain` (`fresh_groups=True` cmd_guardrail.py:6693; config.py:3468) | none in this cluster | n/a | Not referenced by `tui/policy_panel.py`, `policy_state.py` or `policy_picker.py` at 1.0.13: a CLI/config feature, no panel capability to port. The Mac calls `/api/v1/guardrail/profiles/resolve` only from Overview (`GatewayClient.appliedPolicy` DataLayer/GatewayClient.swift:598), as the TUI overview does. |

## Routing

| # | TUI / CLI capability (symbol, file:line) | Mac counterpart (symbol, file:line) | Status | Note |
|---|---|---|---|---|
| G1 | Tab shown while `routing.enabled` or `routing.admin` is set (`_routing_tab_wanted` routing_panel.py:41) | sidebar panel `.routing` Features/MainWindow.swift:246; `Runtime1010Features.supported` | PRESENT | Always listed on runtime 1.0.10+. |
| G2 | `routing status --json` | `load()` Features/RuntimeFeaturesView.swift:225 | PRESENT | Live keys all read: managed, enabled, classifier, models, rule_list, budget_list, health.state, effective, warnings. |
| G3 | Summary "Routing on\|off · classifier X · HEALTH · set by your administrator" (`summary_line` services/routing_state.py:169) | :115-118; managed label :50 | PRESENT | |
| G4 | Applying / not applied (6 reads, 2 s apart; `runtime_label` :195) | :114-117; loop :219-239 | PRESENT | |
| G5 | Warnings (first, "+N more") | all warnings :119 | PRESENT | |
| G6 | Rows model / rule / budget with marks default, locked, used up (`rows` :118; `_rule_text` :337; `_budget_text` :348) | `RuntimeFeatureJSON.routingRows` / `rowDescription` DataLayer/Runtime1010Features.swift:255-281 | PARTIAL | Budget has no `percent_used` fallback (:351; gateway `internal/gateway/api_routing.go:90`), so a non-admin sees "unknown used". A default-only rule renders "→ unknown". |
| G7 | `a` add model: `routing models add --provider P --model M -- ALIAS` (`intent_for_prompt` :279) | action `model-add` Runtime1010Features.swift:140 | PRESENT | |
| G8 | `d` delete the highlighted model, rule or budget: `routing models\|rules\|budgets remove -- NAME` (`_delete_action` :267) | actions `model-remove`, `rule-remove`, `budget-remove` :142, :145, :147 | PARTIAL | Rows are not selectable; the alias or ID has to be retyped. |
| G9 | `e` on/off: `routing enable` / `routing disable` | `routing-enable`, `routing-disable` :148-149 | PRESENT | |
| G10 | `t` test: `routing test -- TEXT` (read-only) | `routing-test` :150 | PRESENT | |
| G11 | `p` prices: `routing pricing show` incl. the 1.0.13 long-context tier line (cmd_routing.py:1409-1424; JSON `models[].long_context{above_input_tokens,input_per_mtok,output_per_mtok,cache_read_per_mtok,cache_write_per_mtok,reasoning_per_mtok}`) | Prices tab RuntimeFeaturesView.swift:156-169 | PARTIAL | STALE-FOR-1.0.13: `long_context` is not rendered. |
| G12 | `u` usage: `routing usage --json --since 24h\|7d\|30d`; Model, Calls, Input, Output, Cost; `d`/`w`/`m` | Usage tab :58-67, :138-153; argv :223 (adds `--by`) | PRESENT | |
| G13 | Usage scope / hint / empty text (`empty_state` :206) | :140-143 | PRESENT | |
| G14 | Managed: mutation keys removed (`keys` :221) | `managed` :23; `.disabled(item.mutation && managed)` :93 | PRESENT | |
| G15 | `r` refresh | Refresh :41 | PRESENT | |
| G16 | 1.0.13 `routing pricing list` alias; `pricing set` keeps the tier (cmd_routing.py:1428, :1480) | uses `show` / `set` | PRESENT | No change needed. |
| G17 | (beyond the TUI panel) `routing rules add` options at 1.0.13: `--severity-at-least [low\|medium\|high\|critical]` (`SEVERITIES` cmd_routing.py:35), `--deny`, `--message` | action `rule-add` Runtime1010Features.swift:143 | WRONG | Minor: the Mac offers `INFO`, which the CLI rejects, and has no deny / message fields. All other routing action flags match `--help`. |

Counts (this slice): PRESENT 40, PARTIAL 12, MISSING 4, WRONG 3 (2 n/a excluded).

---

# Catalog panels coverage: Skills, MCPs, Plugins, Tools (TUI 1.0.13 vs DefenseClawMac @ acabf4d + working tree)

Sources
- TUI: `dc-1.0.13/cli/defenseclaw/tui/services/catalog_state.py` (CS), `screens/mcp_set_form.py` (MSF), `app.py` (APP)
- CLI: `commands/cmd_skill.py`, `cmd_mcp.py`, `cmd_plugin.py`, `cmd_tool.py`, `connector_paths.py`, `enforce/policy.py`
- Mac: `DefenseClawMac/DataLayer/CatalogCLI.swift` (CLI.swift), `Features/CatalogViews.swift` (CV.swift), `DataLayer/Models.swift`

Version delta: `catalog_state.py`, `screens/mcp_set_form.py`, `panels/{skills,mcps,plugins,tools}.py` are byte-identical in 1.0.11 and 1.0.13; the only `app.py` change is an unrelated Overview line. Every PARTIAL/MISSING/WRONG row below therefore predates 1.0.13 unless marked.

Ground truth run on this host (runtime 1.0.13): `skill list --json` (2 connector groups, 14 rows), `mcp list --json` (2 groups, 2 rows), `tool list --json` (2 empty groups). `plugin list --json` did not return in 10 minutes (CPU-bound in one SQLite fetch on audit.db) and was stopped; plugin keys are from source only.

## Shared behaviour

| TUI capability (symbol, file:line) | Mac counterpart (symbol, file:line) | Status | Note |
|---|---|---|---|
| Load `<res> list --json`, one call per active connector merged (`_load_catalog_model` APP:14682, `_load_catalog_merged` APP:14758) | `CatalogCLI.rows` CLI.swift:162, `CLIRunner.runReadOnlyCatalogList` | PRESENT | Mac runs one un-scoped call and flattens the connector groups; same rows. |
| Auto-load on first visit, `r` reload (`handle_key` CS:735/843/957/1095) | `CatalogListScaffold.task` + `RefreshButton` CV.swift:22, 1063 | PRESENT | |
| Stale-load guard (`_catalog_load_seq` APP:14697) | `installationGeneration` checks in each `load()` | PRESENT | |
| Connector column when more than one connector (`show_connector_column` CS:358, `_table_layout` CS:641) | `TableColumn("Connector")` in all four tables | PRESENT | Always shown on Mac. |
| Shared connector filter `m` (`set_connector_filter` CS:363, `_open_connector_filter_picker` APP:14553) | `CatalogConnectorChip` CV.swift:521, `AppState.connectorFilterAllows` | PRESENT | |
| Text filter `/` over per-panel fields (`apply_filter` CS:499; fields CS:681, 785, 905, 1008) | `.searchable` + `filtered` CV.swift:104, 216, 329, 433 | PARTIAL | Skills search omits `source`; Plugins search omits id, description, origin. |
| Row detail pane on Enter (`catalog_detail_text` CS:2069, `_format_*_detail` CS:2224-2390) | none (tables have no selection or inspector) | MISSING | Decisions line, severity breakdown, scan age, not-loaded repair, plugin description, tool target never shown. |
| Action menu `o` per row state (`_open_catalog_action_menu` APP:14500) | `CatalogActionMenu` CV.swift:531 | PRESENT | Per-state contents compared per panel below. |
| Direct keys s/b/a/u with "Can't block X: it is blocked" hint (`direct_action` CS:550) | menu only | PRESENT | Keyboard shortcut form not applicable; actions reachable. |
| Command preview + confirm before a mutation (`_confirm_and_run_intent` APP:14792, `CommandPreviewScreen`) | `CatalogCommandSheet` CV.swift:555 (shows exact argv, Run/Cancel) | PRESENT | Scan and Info run without confirm on Mac. |
| Destructive double confirm for plugin remove (`_destructive_intent_modal` APP:14843) | `CatalogInvocation.destructive` -> red "Run Destructive Action" | PRESENT | Single confirm on Mac. |
| Result recorded in Activity (`_run_command`) | `AppState.runCommand(... category: "catalog")` CV.swift:708 | PRESENT | |
| Reload after a mutation (`_refresh_loaded_catalog_after_mutation` APP:13904) | `CatalogCommandSheet.onComplete` -> `load()` | PRESENT | |
| Empty state: filter miss "No skills match the filter." (CS:764, 874, 986, 1138) | `emptyMessage` constant CV.swift:117, 231, 344, 454 | PARTIAL | Mac shows "No skills were reported by `defenseclaw skill list --json`." when the search or connector filter hides every row. |
| Empty state: connector filter hides rows "No skills for Codex; N in other connectors..." (`connector_filter_empty_state` CS:512) | same constant | PARTIAL | Not distinguished. |
| Empty state: merged view names the active connectors (`merged_empty_state` CS:526) | same constant | PARTIAL | Cosmetic. |
| Load error "Error loading skills: ..." (CS:695) | `CatalogContainer` error banner + "Catalog unavailable" CV.swift:962 | PRESENT | |
| Registry badge `registry:<id>` in Source cell and detail (`registry_badge` panels/registries.py:653, `_registry_attribution_from_config` APP:15965, `catalog_row_cells` CS:2046) | none | MISSING | Skills and MCPs. |
| `R` jumps to Registries and focuses the entry (`registry_focus` CS:729/837, APP:12417, `_REGISTRY_FOCUS_FOUND` APP:17383) | none | MISSING | |
| Audit-store corruption fallback | `CatalogCLI.auditHistoryUnavailableMessage`, isolated list | PRESENT | Mac-only addition. |

## Skills

| TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|
| Columns Name, Status, Source(+registry), Actions, Details (CS:641, 2046) | Status, Name, Description, Scan, Connector, Source CV.swift:134 | PARTIAL | No Actions summary (blocked/allowed/quarantined/disabled); Mac folds it into Status. |
| Status precedence: disabled flag, quarantine, block, disable, allow, raw blocked/disabled, removed, verdict rejected/warning, active/inactive (`skill_list_to_row` CS:1187) | `CatalogCLI.effectiveStatus` CLI.swift:282 + `CatalogStatusLabel` CV.swift:885 | PARTIAL | No "removed" state for `source` in {enforcement, scan-history} with `eligible` false; raw "blocked" outranks quarantine. Cosmetic. |
| Bundled row: Info only (`skill_actions` CS:1494) | `CatalogActions.skills` CLI.swift:331 | PRESENT | |
| Default state menu: Scan, Info, Block, Allow, Disable, Quarantine, Install (CS:1535) | CLI.swift:353 | PRESENT | |
| Blocked: Scan, Info, Unblock, Allow (CS:1509) | CLI.swift:341 | PRESENT | |
| Allowed: Scan, Info, Block, Disable (CS:1516) | CLI.swift:344 | PRESENT | |
| Disabled: Scan, Info, Enable, Block (CS:1528) | CLI.swift:349 | PRESENT | |
| Quarantined: Info, Restore, Scan removed (CS:1523, GAP-2367) | CLI.swift:347 keeps Scan | PARTIAL | Scan on a quarantined skill cannot find it. |
| `actions.install == "block"` with status other than blocked (watcher block reads "disabled"): drop Block/Allow, add Unblock + Allow (CS:1496, GAP-1820) | not modelled; `SkillItem` keeps no install action | WRONG | Mac offers Enable/Block and no Unblock. |
| argv `skill <verb> <name> [--connector <row connector>]` (`skill_action_intent` CS:1648) | `CatalogActions.invocation(_:skill:)` CLI.swift:427 -> `skill <verb> --connector c -- <name>` | PRESENT | Equivalent. |
| `global_decision` row: Unblock runs bare `skill unblock <name>`, label "(every connector)" (CS:1669; emitted cmd_skill.py:1640) | key not decoded; `--connector` always appended | WRONG | Connector-scoped unblock leaves the global block in force (cmd_skill.py:4573 help). |
| Info `skill info <name>` | verb "info" | PRESENT | |
| Install via ClawHub `skill install <name>` (`n` in menu) | row action "install" + `CatalogInstallSheet` CV.swift:816 (`--force`, `--action`, `--connector`) | PRESENT | Mac adds a toolbar install form. |
| Detail: Decisions `install=... runtime=... file=...` (`_format_decisions` CS:2151) | none | MISSING | |
| Detail: Scan line with `severity_counts` breakdown (`_scan_line` CS:2194) | `CatalogScanLabel` "N SEV findings" CV.swift:925; `CatalogCLI.scan` CLI.swift:239 drops `severity_counts` | PARTIAL | |
| JSON keys name, description, source, status, eligible, disabled, bundled, connector, scan{clean,max_severity,total_findings,target}, actions, verdict | `CatalogCLI.skills` CLI.swift:48 | PRESENT | |
| JSON keys `global_decision`, `scan.severity_counts` (read by TUI) | not decoded | MISSING | |
| JSON keys `reason`, `verdict_detail`, `alias_of`, `homepage` (not read by TUI either) | not decoded | n/a | Mac reads `version`, which the CLI never emits. |
| 1.0.13: bare-name scan of a vendor-bundled skill prints SKIPPED (cmd_skill.py `_vendor_bundled_skill_on_any_connector`) | bundled rows expose Info only | PRESENT | No Mac change needed. |

## MCPs

| TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|
| Columns Name, Status, Source(transport+registry), Actions, Details(url/command) (CS:2051) | Status, Name, Transport, Command/URL, Scan, Connector CV.swift:250 | PARTIAL | Scan column is always "Not scanned" (see below). |
| Status active/blocked/allowed/disabled/quarantined from `actions` (`mcp_list_to_row` CS:1289) | `effectiveStatus` CLI.swift:282 | PRESENT | |
| Status "not loaded" + detail "Not loaded <repair>" from `not_loaded_repair`/`not_loaded` (CS:1301, 2271); load status "N listed, M not loaded by the agent" (`_catalog_loaded_text` APP:617) | keys not decoded; label shows verdict "Not Loaded" only | PARTIAL | Repair instruction never shown. |
| Severity from `severity` key (CS:1312); CLI emits `severity`, `last_good_severity`, `last_scan_error`, no `scan` object (`_mcp_list_json_items` cmd_mcp.py:727) | `CatalogCLI.mcps` CLI.swift:78 reads `scan`, `status`, `server_url`, `version` (none emitted) | WRONG | Every MCP row reads "Not scanned". Live rows here carry `last_scan_error` and verdict "scan failed". |
| Default menu: Scan, Info, Block, Allow (`mcp_actions` CS:1548) | `CatalogActions.mcps` CLI.swift:364 | PRESENT | |
| Blocked: Scan, Info, Unblock, Unset; Allowed: Scan, Info, Block, Unset | CLI.swift:375-380 | PRESENT | |
| Bundled MCP: full menu (no bundled gate in `mcp_actions`) | Info only (CLI.swift:365, tested in CatalogActionSafetyTests) | PRESENT | Mac is stricter on purpose. |
| Info runs `mcp list [--connector c]` (`mcp_action_intent` CS:1681) | `invocation(_:mcp:)` CLI.swift:431 | PRESENT | |
| argv `mcp scan|block|allow|unblock|unset <name> --connector c` | CLI.swift:437 | PRESENT | |
| Unset description names the connector's config file (`mcp_unset_target_for_connector` CS:1787) | "Remove from the connector configuration" | PARTIAL | Cosmetic. |
| Set form opens with `n`/`+`, name prefilled from the selected row, connector from row/filter (`_open_mcp_set_form` APP:13722) | toolbar "Set MCP Server" -> `MCPSetSheet` CV.swift:737, connector picker | PARTIAL | No prefill; explicit connector picker instead. |
| Form fields Name, Command, Args, URL, Transport, Env vars, Skip scan (`MCP_FIELD_ORDER` MSF:26) | Name, Command, Arguments, URL, Transport, Connector, Skip scan | PARTIAL | No Env vars field (TUI passes pairs as child-process environment, MSF:102-107). |
| Transport free text, "blank = auto", `--transport` only when set (MSF:27, 100) | Picker stdio/sse, `--transport` always sent (CV.swift:773, 807) | WRONG | URL servers are always written as SSE. |
| Validation: name required; one of Command/URL; not both; env pair is KEY=VAL (MSF:79-90, 275) | `inputIsValid` CV.swift:754 ties Command/URL to the picked transport | PARTIAL | Same exclusivity, different coupling. |
| argv `mcp set <name> [--command] [--args] [--url] [--transport] [--skip-scan] [--connector]` (MSF:92-116) | `MCPSetSheet.invocation` CV.swift:799 | PARTIAL | See transport row. |
| Partial discovery (exit 1 + stderr diagnostics) | `CatalogCLI.partialMCPWarning` CLI.swift:210 | PRESENT | Mac-only handling; TUI shows the error. |
| 1.0.13: hidden `mcp scan --entry-stdin`, `stdio_cwd` (cmd_mcp.py) | n/a | n/a | Gateway-only, not user-facing. |
| 1.0.13: plugin-declared MCP servers, `runtime_server_name` | n/a | n/a | Lives in Go (`internal/config/{claude,codex,cursor}_plugin_mcp.go`, `internal/gateway/inventory_events.go`); Python `mcp list` and the TUI MCPs panel do not list them. |

## Plugins

| TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|
| Columns Name, Status, Verdict, Source(origin), Details(description) (`_table_layout` CS:897, CS:2055) | Status, Name, Version, Origin, Scan, Connector, Source CV.swift:361 | PARTIAL | Status and verdict share one label; description not shown. |
| Status: blocked shown as enabled/disabled (`_plugin_status` CS:2035, GAP-2228) | `CatalogStatusLabel` shows "Blocked" | PARTIAL | Cosmetic. |
| Menu: Scan, Info, Block/Allow or Unblock by verdict, Disable/Enable, Quarantine/Restore, Remove (`plugin_actions` CS:1583) | `CatalogActions.plugins` CLI.swift:388 | PRESENT | |
| Unblock runs `plugin unblock <id>` (`plugin_action_intent` CS:1720, GAP-1530; CLI cmd_plugin.py:4334) | `invocation(_:plugin:)` CLI.swift:441 remaps unblock to `plugin allow` | WRONG | Adds an allow-list entry instead of clearing enforcement. |
| argv `plugin <verb> <id> [--connector c]`, target is `id` | CLI.swift:442 uses `commandID` | PRESENT | |
| Direct scan `s` (`plugin_direct_scan_intent` CS:1700) | menu Scan | PRESENT | |
| Consequence text for Block/Unblock (`_PLUGIN_CONSEQUENCES` CS:1754, `_plugin_consequence` CS:1745) | generic "This action changes DefenseClaw policy..." CV.swift:608 | PARTIAL | Cosmetic. |
| Detail: Scan line, `scan.scanned_at` age "(15 h ago) · press s to rescan with this build" (`_scanned_line` CS:2297) | `CatalogCLI.scan` drops `scanned_at`, `severity_counts` | MISSING | |
| Detail: "Verdict rejected: the policy refuses it at install; this copy still loads until you act" (CS:2352) | none | MISSING | |
| Detail: Findings hint with `defenseclaw plugin scan <id>` (CS:2358) | none | MISSING | |
| Detail: description, cut at 160 chars (CS:2278) | `description` not decoded by `CatalogCLI.plugins` CLI.swift:113 | MISSING | |
| Install: `: plugin install <name>` via command line (empty state CS:1000) | `CatalogInstallSheet` (path/package/URI, `--force`, `--action`, `--connector`) | PRESENT | |
| JSON keys id, name, version, origin, source, status, enabled, connector, verdict, scan{clean,max_severity,total_findings} (cmd_plugin.py:2704) | CLI.swift:113 | PRESENT | Source-verified only. |

## Tools

| TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|
| Rows are the `asset_policy.tool` rules, one per rule; audit rows on Secure Client (`tool_rule_entries` enforce/policy.py:56, `apply_action_entries` CS:1047, APP:15154) | `CatalogCLI.tools` CLI.swift:138 (`tool list --json`), Secure Client and offline fallbacks `ToolsView.load` CV.swift:483 | PARTIAL | CLI JSON repeats a global rule under every connector group, tagged with that connector (`_tool_row_json_connector` cmd_tool.py:729); Mac shows it once per connector. |
| Columns Name, Status, Scope ("(global)"), Reason (CS:2063) | Status, Tool, Reason, Scope, Connector CV.swift:461 | PRESENT | |
| Menu: Info; blocked -> Unblock, Allow; allowed -> Unblock, Block; else Block, Allow (`tool_actions` CS:1614) | `CatalogActions.tools` CLI.swift:411 | PRESENT | |
| argv `tool status|block|allow|unblock <target> [--connector c]`; a global rule has no connector (`tool_action_intent` CS:1766, `dispatch_target` CS:323) | `invocation(_:tool:)` CLI.swift:446 always appends the group connector | WRONG | Unblock/Allow/Block on a global rule becomes connector-scoped (`unblock_tool_for_connector` enforce/policy.py:226). Source-verified; no tool rules on this host. |
| Connector filter keeps global rows visible (`_row_matches_connector_filter` CS:1064) | `ToolsView.filtered` CV.swift:433 (`connector.isEmpty && scope.isEmpty`) | PARTIAL | CLI rows carry scope "global" and a connector, so the special case never applies. |
| Source-scope rows: `connector: null` (cmd_tool.py:650, 732) | `CatalogCLI.string` CLI.swift:249 turns JSON null into "<null>" | WRONG | Secure Client only: connector "<null>" and `--connector <null>`. |
| Summary "N of M policy rows ... unblocked tools disappear from this table." (CS:1126) | empty text "No tool policy rows. Unblocked tools do not appear in this table." | PRESENT | |
| Add-rule hint `TOOLS_ADD_HINT` "press : and type: tool block <tool-name> --connector <connector>" (CS:1147) | none in panel; `CommandRegistry` has "block tool"/"allow tool" | PARTIAL | No pointer from the Tools panel. |
| Detail: Status, Scope, Reason, Target (`_format_tool_detail` CS:2380) | columns | PRESENT | Target not shown; cosmetic. |
| JSON keys name, connector, scope, status(block/allow/none), reason (cmd_tool.py:709) | CLI.swift:145 | PRESENT | Mac reads `usage_count` and `target_name`, never emitted. |

## Discovered-skills inventory (AI Discovery, Skills tab)

| Runtime source | Mac counterpart | Status | Note |
|---|---|---|---|
| ai-usage evidence rows `type: skill_entry`, `basename`, `path_hash`, `origin`, `bundled`, `skill{content_hash, content_status, scope, location, author, description, version, plugin{id,version,author,enabled}, manifest_hash, manifest_size}` (`AISkillFacts` internal/inventory/ai_skill_facts.go:70, `AISkillPlugin` ai_plugin_skills.go:33) | `DiscoveredSkillInventory.decodeEvidence` Models.swift:2279, `DiscoveredSkillsView` | PRESENT | Struct unchanged 1.0.11 -> 1.0.13. The TUI's `ai_discovery_state.py` has no skill-evidence view; this is a Mac addition. |

## Dead code noted

`SkillScanner`, `MCPScanner`, `PluginScanner` (`DataLayer/SkillScanner.swift`) have no call sites in the app; only `Tests/ConnectorInventoryCompatibilityTests.swift` references them.

Counts: PRESENT 41, PARTIAL 21, MISSING 9, WRONG 7 (n/a 3).

---

# Coverage: Inventory, AI Discovery, Runtime (TUI 1.0.13 vs DefenseClawMac @ acabf4d)

Paths: TUI = `cli/defenseclaw/tui/...` under `dc-1.0.13`; CLI = `cli/defenseclaw/...`; Go = `internal/...`; Mac = `DefenseClawMac/...`.
Status: PRESENT / PARTIAL / MISSING / WRONG. "n/a" rows are informational and not counted.

TUI files unchanged 1.0.11 -> 1.0.13 in this slice: `services/ai_discovery_state.py`, `services/runtime_state.py`, `panels/{inventory,ai_discovery,runtime}.py`, `inventory/claw_inventory.py` (aibom). Changed: `services/inventory_state.py` (+48), `gateway.py` (claimed_root_key, identity de-dupe), `commands/cmd_agent.py` (+62), Go `agent_identity*.go`, `ai_runtime_api.go` (`runtime_visibility`), `internal/sensor/*` (Plane D, file drop).

## Inventory

| # | TUI / CLI capability (symbol, file:line) | Mac counterpart (symbol, file:line) | Status | Note |
|---|---|---|---|---|
| I1 | Sub-tabs Summary, Skills, Plugins, MCPs, Agents, Tools, Models, Memory, IDE plugins - `INVENTORY_SUBTABS` services/inventory_state.py:35-56; buttons app.py:1759-1767 | `InventoryView` segmented Picker Features/DiscoverViews.swift:106-114; `InventoryCategory` DataLayer/Models.swift:1984 | PRESENT | Mac labels "Memories", "IDE Plugins". |
| I2 | Load: `aibom scan --json` (+`--connector <name>` once per connector on multi-connector) - `load_args` :751, `_load_inventory_merged` app.py:14409 | `InventoryView.scan()` DiscoverViews.swift:302-306 runs one `aibom scan --json`; `InventoryOutputParser.parse` accepts object or array | PRESENT | Equivalent data; CLI emits one document per connector. |
| I3 | IDE-only scan when no connector: `aibom scan --json --only ide_plugins` - `_inventory_scan_args` app.py:262 | DiscoverViews.swift:304-305 | PRESENT | |
| I4 | Fast scan scope: key `o` / buttons "All scope", "Fast" -> next scan adds `--only skills,plugins,mcp` - `toggle_fast_scan` :807, `FAST_SCAN_CATEGORIES` :34, app.py:1768-1769, 6344-6355 | none (only `--only ide_plugins` exists) | MISSING | Header text "r scans: skills, plugins, mcp (fast)". |
| I5 | `r` / Refresh rescans - `handle_key` :1710 | "Rescan All" toolbar button DiscoverViews.swift:201-207; `.dcRefreshPanel` :217 | PRESENT | Mac gates on `installationMutationsAllowed` (aibom writes the audit DB). |
| I6 | Auto-load on first open; 60 s background reload of opened panels - app.py:3045, 2495; `_reselect` keeps cursor :941 | `.task` scans once when empty DiscoverViews.swift:210-212; `StaleBadge` :123 | PARTIAL | No periodic rescan (deliberate: scan is recorded as a mutation). |
| I7 | Agent identities: `agent identities --json --limit 1000` - `identities_intent` :869-876, `_load_agent_identities` app.py:14395 | DiscoverViews.swift:331-333; `RuntimeV1Inventory.agentRows` DataLayer/RuntimeV1Inventory.swift:59 | PRESENT | Same argv. |
| I8 | Identity row decode: `agent_id`, `connector`, user (`user`/`user_name`/`user_id`), `first_seen`, `last_seen`, `sessions_seen`, **`subagents_seen`, `install_fp`, `install_hint`, `dropped_roots`** - `InventoryAgent.from_identity` :226-248 | `agentRows` projection list RuntimeV1Inventory.swift:67: `agent_id, connector, user, user_name, user_id, first_seen, last_seen, sessions_seen` | PARTIAL | STALE-FOR-1.0.13: the four new keys are dropped. |
| I9 | Identity Workspace cell: `(agent claims <install_hint>)` else `install_fp` - :233, table row :1562-1574 | `path: "agent identity"` constant RuntimeV1Inventory.swift:65 | MISSING | No config root shown anywhere in the row. |
| I10 | Identity detail: User, Connector, Config root (if `install_fp`), Claimed root (if `install_hint`), First seen, Last seen, Sessions, Sub-agents, Dropped roots (only if >0) - `_detail_info` :1381-1398 | `inventoryInspector` DiscoverViews.swift:265-285 shows projected fields only: Agent Id, Connector, User Name, User Id, First Seen, Last Seen, Sessions Seen | PARTIAL | Missing Config root, Claimed root, Sub-agents, Dropped roots. |
| I11 | Row key = (id, connector, user, identity, `claimed_root_key(install_hint)`) - `_row_key` :660-668; `claimed_root_key` gateway.py:962; CLI page de-dupe on `(agent_id, claimed_root_key(install_hint))` gateway.py:1337-1354; Go `AgentIdentityRecord.RowKey` internal/inventory/agent_identity_store.go:143 | `InventoryItem.id` = `"\(category.rawValue)/\(connector)/\(name)/\(path)"` DataLayer/Models.swift:2006; `selectedItem` = `items.first { $0.id == selectedID }` DiscoverViews.swift:89-92 | WRONG | Two rows for one `agent_id` (default root + claimed root, or several claimed roots) get the same id because `path` is always "agent identity": duplicate ids in the SwiftUI `Table`; inspector always shows the first. |
| I12 | Truncated list: tab label "Agents (N+)" and hint "Agents: newest N of T identities. All: defenseclaw agent identities" (only when `next_cursor`) - `subtab_info` :845, `_subtab_hint` :1714 | note "Showing N of T agent identities (bounded to 1,000)." RuntimeV1Inventory.swift:69-70 (when `total > count`); no "+" on the Agents tab (DiscoverViews.swift:110 only for IDE plugins) | PARTIAL | Cosmetic. |
| I13 | Missing/failed identities command is silent - `apply_agent_identities` :878 | warning "Agent identity inventory is unavailable from the selected runtime." DiscoverViews.swift:339 | PRESENT | Mac is louder. |
| I14 | Summary sub-tab key/value rows: AIBOM version, Generated, Source, Home, Config, Total items, Skills "(N eligible)", Plugins "(N loaded, N disabled)", MCPs, Agents, Rules, Tools, Models, Memory, IDE plugins, Errors, Unsupported capabilities "(informational)", Skill/Plugin policy verdicts, Skill/Plugin scan coverage - `summary_table_rows` :1241-1305 | `summaryView` DiscoverViews.swift:220-263: stat cards (Total Items, Tools, Connectors, Errors, IDE Plugins) + per-connector count table (Connector, Total, Skills, Plugins, MCPs, Agents, Tools, Models, Memory, Source=home) | PARTIAL | Not shown: AIBOM version, Generated, Config path (decoded into `InventoryConnectorSummary.version/generatedAt/config` DiscoverViews.swift:446-449 but never rendered), eligible/loaded suffixes, Unsupported capabilities count, policy verdict and scan coverage roll-ups (`summary.policy_skills/scan_skills/policy_plugins/scan_plugins`). |
| I15 | Rules counted in Summary ("N (list them with: defenseclaw aibom scan)") - :431-433, :1281-1286; aibom emits `rules` array + `summary.rules.count` | not read (`rows(from:)` DiscoverViews.swift:351-438 has no `rules`) | MISSING | Cosmetic; TUI has no Rules sub-tab either. |
| I16 | Summary under "All" names every connector; a selected connector shows its own snapshot - `_summary_inventory` :1178, :1250-1259 | `scopedSummaries` DiscoverViews.swift:79-81 | PRESENT | |
| I17 | Skills columns ID, Verdict, Enabled, Severity, Findings, Source - `data_table_columns` :1487 | generic Table Name, Version, Connector, Verdict, Status, Path / Source, Detail DiscoverViews.swift:155-186 | PARTIAL | Enabled / scan severity / findings only in the inspector's raw field list. |
| I18 | Plugins columns Name, Version, Origin, Status, Verdict, Findings, Severity - :1489 | same generic Table | PARTIAL | Findings / Severity inspector-only. |
| I19 | MCP columns ID, Source, Transport, Command/URL - :1491 | generic Table (path = command/url, detail = source) | PARTIAL | Transport inspector-only. |
| I20 | Agents columns ID, Source, Model, Workspace, Default - :1493 | generic Table | PARTIAL | Model / Workspace / Default inspector-only (aibom rows); identity rows see I9. |
| I21 | Tools (ID, Name, Kind, Source), Models (ID, Source, Default Model, Status), Memory (ID, Backend, Provider, Files, Chunks, Workspace) - :1495-1499 | generic Table | PARTIAL | Cosmetic; all raw keys are in the inspector. |
| I22 | User column when more than one user (plugins / mcp / agents) - `_show_user_column` :1141, `_with_connector_cell` :1513 | none (identity user is in Detail; plugins/mcp user only in inspector) | PARTIAL | Cosmetic. |
| I23 | Connector column on multi-connector - :1509 | Connector column always DiscoverViews.swift:158 | PRESENT | |
| I24 | Detail card per row type - `_detail_info` :1319-1482 | `inventoryInspector` DiscoverViews.swift:265-285 (all raw keys via `fields(_:)` :363) | PRESENT | For aibom rows. |
| I25 | Filters: Skills All/Eligible/Warning/Blocked, Plugins All/Loaded/Disabled/Blocked (keys 1-4, chips) with exact equality on `eligible` / `verdict` / `status` - `handle_key` :1637-1664, `filtered_skills` :1087, `filtered_plugins` :1101 | `statusOptions` DiscoverViews.swift:94-101; match is `"\(status) \(verdict) \(detail)".lowercased().contains(statusFilter)` :67-68 | PARTIAL | Substring match over status+verdict+detail instead of exact field equality. |
| I26 | IDE plugins table (IDE, Plugin, Version, Enabled, AI, +User), labels `IDE_PLUGIN_ENABLED_LABELS` :66, `IDE_REMOTE_LABELS` :60, `ide_label` :335 | `RuntimeV1Inventory.ideRows/ideLabel/idePluginEnabledLabel` RuntimeV1Inventory.swift:9-39 | PRESENT | |
| I27 | IDE plugin detail fields - :1462-1476 | projected keys RuntimeV1Inventory.swift:33 | PRESENT | |
| I28 | IDE empty/note/partial text - `empty_state` :1729-1735; "partial installation" app.py:10777-10781; count "N+" :846 | warnings DiscoverViews.swift:341-345; "N+" :110, :233 | PRESENT | |
| I29 | IDE count summary "N (X AI, Y disabled, Z users)" - `_ide_count_summary` :1802 | `RuntimeV1Inventory.ideCountSummary` RuntimeV1Inventory.swift:49 | PRESENT | |
| I30 | Shared connector filter; IDE plugins not narrowed - `_connector_keep` :728, `filtered_ide_plugins` :1129 | `InventoryConnectorChip`, `filtered` DiscoverViews.swift:57-75 | PRESENT | |
| I31 | Empty/error text ("Press \"r\" to load inventory…", "Error loading inventory: …", "No <sub> found.", no-connector hint) - `empty_state` :1722, app.py:14377-14390 | `DCEmptyState` + error label DiscoverViews.swift:131-152, 316-322 | PRESENT | Wording differs. |
| I32 | Capability limitations are informational, not errors - `InventoryLimitation` :468, row :1295 | `InventoryOutputParser.actionableErrorCount` / `nonActionableCapabilityNotes` DataLayer/InventoryOutputParser.swift:34-57 | PRESENT | Count itself not displayed (see I14). |

## AI Discovery

| # | TUI / CLI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| A1 | Snapshot from GET `/api/v1/ai-usage` - `_fetch_ai_usage` app.py:16272; `OrchestratorClient.ai_usage` gateway.py:1364 | `GatewayClient.aiUsage()` DataLayer/GatewayClient.swift:658 | PRESENT | |
| A2 | Signal keys - `AIUsageSignal.from_mapping` services/ai_discovery_state.py:365-400 (signal_id, signature_id, name, vendor, product, category, supported_connector, confidence, identity_*, presence_*, state, detector, source, first_seen, last_seen, last_active_at, version, component, model, runtime, **claude_desktop**, evidence_types, sandbox_name) | `AISignalDecoding.decode` DataLayer/Models.swift:1096-1137 | PARTIAL | `claude_desktop` is not decoded. Everything else is read. |
| A3 | Summary keys - `AIUsageSummary.from_mapping` :426-457 | `aiUsage()` GatewayClient.swift:666-683; `AIDiscoveryDiagnostics.fromMapping` Models.swift:790 | PRESENT | |
| A4 | Header parts: `active=`, `new=`, `changed=`, `gone=` (non-zero), `files=` (non-zero only), **`scan=<result>`** when result not ok/success/complete, **`errors=<n>`** (or count of `detector_errors`), `model-lookup=online/offline` - `header_parts` :1049-1075 | `AIUsageSnapshot.discoveryHeaderParts` Models.swift:771-779 | PARTIAL | No `scan=` and no `errors=`; `files=0` always printed. `isPartial` / `discoveryIssueLabel` (Models.swift:735-758) are computed but no view uses them. |
| A5 | Products table columns State, Categories, Product, Component, Version, Vendor, Detectors, Count, Identity, Presence - `data_table_columns` :1170 | `standardDiscoveryTable` / `modelDiscoveryTable` DiscoverViews.swift:638-756 | PRESENT | |
| A6 | Grouping key (state, product, vendor, ecosystem, component, version, sandbox) and sort - `_rebuild` :1234-1311 | `AIDiscoveryGrouping.rows` Models.swift:1525+ | PRESENT | Covered by Tests/AIDiscoveryModelTests.swift; grouping code not re-derived line by line. |
| A7 | Local models table (State, Model, Owner, Modality, Relevance, Confidence, Status, Format), recommended vs all (`a`), label "LOCAL MODELS — RECOMMENDED (n of m, k hidden)" - :785-817, :1207-1232 | `LocalModelsView` Features/LocalModelsView.swift:19-47 ("Show all models" toggle, modality + relevance pickers) | PRESENT | Covered by Tests/LocalModelDiscoveryParityTests.swift. |
| A8 | `t` switch products / models | segmented Products / Models / Skills DiscoverViews.swift:547-551 | PRESENT | |
| A9 | `/` filter over products and models - `_apply_filter` :1313-1375 | `.searchable` DiscoverViews.swift:575; `AIDiscoveryGrouping.matches` Models.swift:1575 | PRESENT | |
| A10 | Enter detail: header, provenance line (publisher, country, root, base_models, derivation, quantization, source, confidence, quantized, distilled), per signal: id, detector/source/sandbox, model line (status, format, provider, recipe, modality, relevance, owner, device, size, pinned, discovery_confidence), runtime line, **`claude desktop: <summary>`**, last active/seen - `detail_lines` :1088-1168 | `rowInspector` / `signalInspector` DiscoverViews.swift:758-831; `LocalModelsView` inspector LocalModelsView.swift:50-66; `AIDiscoveryGrouping.modelDetail` Models.swift:1592 | PARTIAL | No Claude Desktop line; provenance shows only Publisher/Country/Root model/Base models/Source (LocalModelsView.swift:56); `modelDetail` omits `provider=`. |
| A11 | `s` Scan now: `agent discovery scan` - `scan_intent` :915 | `AIDiscoveryPrimaryAction.scan` DataLayer/AIDiscoveryActionPolicy.swift:32-37 | PRESENT | |
| A12 | Scan while off: hint "AI discovery is off. Press d to turn it on, then s to scan." :960 | `AIDiscoveryScanRequestStep.showDisabled` DiscoverViews.swift:864-866 | PRESENT | |
| A13 | `r` Refresh | Refresh toolbar DiscoverViews.swift:591-596 | PRESENT | |
| A14 | `d` / "Enable AI Discovery": `agent discovery enable --yes` - app.py:6796 | `AIDiscoveryPrimaryAction.enable` AIDiscoveryActionPolicy.swift:34 | PRESENT | |
| A15 | `d` / "Disable AI Discovery": `agent discovery disable --yes` - app.py:6799, 12269-12271 | not in `AIDiscoveryView` (primary action is Enable or Scan only, DiscoverViews.swift:497-499); only Setup wizard `aiDiscoveryCommands` Features/SetupDefinitions.swift:1730-1735 and palette `CommandRegistry` id 57 DataLayer/CommandRegistry.swift:292 | PARTIAL | Reachable, but not from the panel. |
| A16 | Restart-pending state (config on, gateway reports off): empty text "AI discovery is on in config, but the running gateway started before that change…", button "Apply (restart gateway)" - `restart_pending` :493-497, `empty_state` :1025, app.py:6006-6011, 16312-16314 | none; shows "AI discovery disabled" + "Enable AI Discovery" (same argv) DiscoverViews.swift:509-515 | PARTIAL | Cosmetic: same command, misleading label. |
| A17 | `e` / "Export JSON": write snapshot to `<data_dir>/defenseclaw-ai-usage-<UTC stamp>.json` - `_export_ai_discovery_snapshot` app.py:6857-6889 | none | MISSING | |
| A18 | Empty states - `empty_state` :1019-1047 | `emptyState` DiscoverViews.swift:501-524; LocalModelsView.swift:30-33 | PRESENT | |
| A19 | Sandbox-tagged rows - `display_product` :403 | `AISignal.displayProduct` Models.swift:1079 | PRESENT | |
| A20 | AI Discovery wizard fields incl. "Online Model Provenance" `--lookup-model-provenance-online` / `--no-lookup-model-provenance-online` - `ai_discovery_wizard_fields` panels/setup.py:4562-4722 (:4684) | `aiDiscoveryCommands` SetupDefinitions.swift:1730-1747 | PARTIAL | Provenance flag absent (no occurrence of `lookup-model-provenance` in any Swift file); `--ide-inventory` and `--enable-host-plane` are CLI-only in both. |

## Runtime (sensors / planes)

| # | TUI / CLI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| R1 | Snapshot from GET `/api/v1/ai-usage/runtime` - `_fetch_ai_runtime` app.py:16321 | `GatewayClient.aiRuntime()` GatewayClient.swift:696 | PRESENT | |
| R2 | Snapshot keys enabled, scanned_at, findings, planes, processes_observed, processes_skipped, connections_observed, connections_unattributed, **host_plane_observations, host_plane_gated**, degraded, degraded_reasons - `decode_runtime_snapshot` services/runtime_state.py:215-282 | `AIRuntimeDecoding.snapshot` DataLayer/AIRuntimeModels.swift:217-238 | PARTIAL | `host_plane_observations` / `host_plane_gated` not decoded. |
| R3 | Plane row (plane, name, available, running, mechanism, reason) and badge up/partial/off/idle/blind - `PlaneRow` :78-119 | `AIRuntimePlane` AIRuntimeModels.swift:18-54; strip Features/AIRuntimeView.swift:198-238 | PRESENT | A selected Plane D ("agent runtime visibility", Go internal/sensor/platform/plane.go:78) renders with no Mac change. |
| R4 | Health state/title OFF / STARTING / DEGRADED / WATCHING / HEALTHY - :481-510 | `healthState` / `healthLabel` AIRuntimeModels.swift:177-197 | PRESENT | |
| R5 | Header: findings n/m, polled, processes (partial), connections (unattributed) - `header_parts` :650-673 | `subtitle` AIRuntimeView.swift:180-196 | PRESENT | |
| R6 | Health explanation sentence - `health_explanation` :512-588 | none (plane summaries + degraded reasons AIRuntimeView.swift:223-230) | PARTIAL | Cosmetic. |
| R7 | Per-plane next step ("→ Click Permissions…", host-plane opt-in text) - `plane_fix` :629-648, app.py:5512-5514 | none | MISSING | Cosmetic. |
| R8 | Coverage line "N kernel events from AI agents (M from other processes ignored)" - app.py:5535-5539 | none | MISSING | Needs R2 keys. |
| R9 | Findings context / next action ("k not yet correlated with AI Discovery (inventory unobserved). Open AI Discovery and press Scan now.") - `findings_context` :381, `next_action` :404 | none (empty states only) | PARTIAL | Cosmetic. |
| R10 | Findings table Severity, Score, Process, PID, Agent, Providers, Inventory; sort - :338-353, :267 | `findingsTable` AIRuntimeView.swift:292-311; sort AIRuntimeModels.swift:232-236 | PRESENT | |
| R11 | Finding detail - `detail_text` :688-719 | `detailPane` AIRuntimeView.swift:313-367 | PRESENT | |
| R12 | `/` filter - `RuntimeRow.matches` :164 | `filtered` AIRuntimeView.swift:44-53 | PRESENT | |
| R13 | `e` / "Enable Runtime": `agent discovery runtime enable --yes --no-enable-host-plane` - `command_for` :795-806, `_runtime_enable_command` app.py:6827-6833, tooltip app.py:1917 | `enableRuntime()` AIRuntimeView.swift:507-516: `["agent","discovery","runtime","enable","--yes"]` | WRONG | Without `--no-enable-host-plane` the CLI keeps a prior Plane C opt-in (`_runtime_host_plane_requested` cmd_agent.py:3574-3582). The palette entry (CommandRegistry.swift:295) does use the TUI argv. |
| R14 | Enable button shown when disabled OR an A/B plane is "not selected" - `needs_enable` :590-603, `_sync_runtime_controls` app.py:6045 | `canOfferEnable` only when `!snapshot.enabled` AIRuntimeView.swift:39-42 | PARTIAL | |
| R15 | `s` / "Poll now": `agent discovery runtime scan` - :785 | `scan()` AIRuntimeView.swift:458-461 | PRESENT | |
| R16 | `r` / Refresh | Refresh AIRuntimeView.swift:149-154 | PRESENT | |
| R17 | "Permissions" when degraded/partial: `agent discovery runtime permissions` - app.py:6047, 6847-6849 | `showPermissions()` AIRuntimeView.swift:157-166, 472-487 | PRESENT | |
| R18 | `p` expand/collapse plane list | always expanded | PRESENT | |
| R19 | Empty states - `empty_state` :355-369 | `content` AIRuntimeView.swift:247-290 | PRESENT | |
| R20 | CLI (not a TUI panel control): Plane D selection `agent discovery runtime enable --enable-runtime-visibility / --no-enable-runtime-visibility` - cmd_agent.py:3237-3238, `runtime_planes_for_enable` config.py:5296-5306 | none in `AIRuntimeView`, `SetupDefinitions`, `CommandRegistry` | MISSING | TUI panel's `command_for(ENABLE)` does not pass it either (runtime_state.py unchanged since 1.0.11). |
| R21 | CLI (not TUI): `runtime_visibility` block {observed, entered, left, partial, lifecycle.sources} rendered by `_render_coverage` cmd_agent.py:2360-2381; Go `aiRuntimeResponse.RuntimeVisibility` internal/gateway/ai_runtime_api.go:50 | not decoded (`AIRuntimeDecoding.snapshot`) | MISSING | TUI `decode_runtime_snapshot` ignores it too. |
| R22 | File-drop detection `ai_discovery.runtime.enable_file_drop_detection` / `file_drop_roots` - config.py:5280-5281 (config key only; no TUI control) | none; findings signals `agent_shared_channel_use_local/external` (internal/sensor/scoring) render generically AIRuntimeView.swift:340-343 | PRESENT | TUI-equal: no panel surface on either side. |

## JSON key parity (read-only commands run against the live 1.0.13 install)

| # | Emitted at 1.0.13 | Swift reads | Status | Note |
|---|---|---|---|---|
| J1 | `agent identities --json`: top `enabled, identities, next_cursor, persisted, total` (+`persist_error`); row `agent_id, connector, first_seen, install_fp, last_seen, last_session_id, last_subagent_id, machine_hash, sessions_seen, subagents_seen, user_id, user_name` (+`install_hint`, `dropped_roots`, `retired` when set; Go internal/inventory/agent_identity_store.go:98-137, gateway agent_identity_recorder.go:1135-1143) | `identities`, `total`; row `agent_id, connector, user/user_name/user_id, first_seen, last_seen, sessions_seen` (RuntimeV1Inventory.swift:59-72) | PARTIAL | Same gap as I8-I11. |
| J2 | `agent discovery runtime status --json` (runtime off here): `connections_observed, connections_unattributed, degraded, enabled, findings, host_plane_gated, host_plane_observations, planes, processes_observed, processes_skipped` | all but `host_plane_*` | PARTIAL | Same as R2. |
| J3 | `agent discovery status --json`: `on_disk{…}, live{enabled, reachable, error, lookup_model_provenance_online, summary{…}}, comparison{checked_fields, drift_fields, unverified_fields}, drift, signature_packs{configured, not_loaded}` | not consumed (neither by the TUI panel) | n/a | Mac runs it only as a palette command (CommandRegistry id 58). |

Counts (76 I/A/R/J rows, the one n/a row excluded): PRESENT 42, PARTIAL 24, MISSING 8, WRONG 2.
