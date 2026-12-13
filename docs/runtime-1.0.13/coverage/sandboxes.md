# Sandboxes, Vault, Agent Substrate — TUI 1.0.13 vs DefenseClawMac capability coverage

Audit date 2026-12-12. Read-only audit. Spec = runtime 1.0.13 (`dc-1.0.13`), Mac = branch `kobrien/runtime-1.0.13-parity` off `acabf4d`
(working tree was being edited concurrently: `SandboxConfigKeys.swift`, `SandboxConfigDocument.swift`, `ConfigStore.swift`,
`ConfigEditorDefinitions.swift`, `SandboxModels.swift` changed during the audit — cite symbols, not only lines).

Abbreviations: `SS` = `cli/defenseclaw/tui/services/sandbox_state.py`, `SP` = `cli/defenseclaw/tui/sandbox_panel.py`,
`SL` = `cli/defenseclaw/tui/screens/sandbox_launch.py`, `VS` = `tui/services/vault_state.py`, `VP` = `tui/vault_panel.py`,
`SUB` = `tui/services/substrate_state.py`, `SM` = `DefenseClawMac/DataLayer/SandboxModels.swift`,
`SV` = `DefenseClawMac/Features/SandboxesView.swift`, `AS` = `DefenseClawMac/App/AppState.swift`.

Ground truth captured on this machine (runtime 1.0.13, config_version 9, sandboxes off):
- `sandbox status --json` → `{"enabled":false,"backend":"openshell","backends":["openshell"],"available":false,"reason":"OpenShell sandboxes are off; run `defenseclaw sandbox setup` to turn them on","admin":{"configured":false,"authority":""},"sandboxes":0,"running":0,"pending_approvals":0,"daemon_uid":501}`
- `sandbox backends --json` → `{"managed":false,"backends":[{name,display_name,preview,installed,supported,version_supported,platform,[platform_reason],[driver],configured,enabled,capabilities{15 bools}}]}`; openshell `platform: supported`, box `platform: refused` ("Strands Box (preview) on macOS is not available in this build yet").
- `sandbox vault list --json` → `{"entries":[],"path":…,"sealed":false,"storage":"file (owner-only, not encrypted)","storage_note":…}`
- `sandbox doctor --json` keys: `backend, checks, configured_driver, driver, microvm, ok, openshell_install, openshell_install_version, openshell_upgrade, ready, service`
- `substrate list --json` → exit 4 (not signed in).
- `config get openshell.vault.auto_capture` and `config get sandbox.vault.auto_capture` both exit 0 on the v9 file.

## A. Panel state, polling, header

| # | TUI capability (1.0.13) | Mac counterpart | Status | Note |
|---|---|---|---|---|
| A1 | Poll `GET /api/v1/sandbox/status`, then `/sandboxes` + `/approvals` when enabled; keep last good snapshot (`fetch_sandbox_snapshot` SP:286, `set_snapshot` SS:1616) | `AppState.refreshSandboxes` AS:1205; `GatewayClient.sandboxStatus/sandboxes/sandboxApprovals` | PRESENT | Same routes, same keep-last-good semantics. |
| A2 | Poll only when sandboxes are on in config or at daemon, or panel open (`_sandbox_config_enabled` SP:419 reads `config.sandbox.enabled`, v10 in-memory shape) | `AppState.sandboxesWatched` AS:1198 | PRESENT (fixed during audit) | Was `config.raw["openshell.enabled"]` (never true on a config_version 10 file); now `config.raw.sandboxValue("sandbox.enabled")`. |
| A3 | Activity feed: SSE stream resumed by seq, epoch-aware restart detection (`_sandbox_stream_loop` SP:553, `resume_point_lost` SS:1840) | Polled `GET /activity?since=` in `refreshSandboxes`; `SandboxSnapshot.resumePointLost` SM | PRESENT | Poll instead of stream; epoch handled. |
| A4 | Feed keeps 500 events (`FEED_LIMIT` SS:107) | `SandboxSnapshot.feedLimit = 200` SM:466; Activity card shows newest 60 (`activityCard` SV:433) | PARTIAL | Smaller window. |
| A5 | States off / unavailable / unreachable / waiting / ready (`state` SS:2292) | `SandboxSnapshot.state` SM:490 | PARTIAL | Missing `or account_denied → unavailable` (SS:2298). |
| A6 | Headline texts (`headline` SS:2340): loading, not answering, off, off+gateway_elsewhere, unavailable, "N running · M total · K ask(s) waiting · gateway" | `SandboxSnapshot.headline` SM:537 | PARTIAL | Unmanaged texts match (wording adapted to Mac Setup). Managed branch (`managed_off_text`) missing. |
| A7 | Stale note "Showing the last good snapshot (last update X ago): err" (`stale_note` SS:2378) | `SandboxSnapshot.staleNote` | PRESENT | |
| A8 | Admin line "Organization policy: detail/authority" (`admin_line` SS:2387) | `header` SV:246 | PARTIAL | Unmanaged form present; managed form (`policy_line`) missing. |
| A9 | View line: feed state live/reconnecting/off | n/a (polling) | PRESENT (n/a) | |
| A10 | "sandboxed by default: claude on · codex off (w)" from `sandbox.wrappers`/`sandbox.harnesses` (SP:676-683) | none | MISSING | See C12. |
| A11 | Header block notice: newest block ≤15 min, "u unblocks"/"select it, then u"/"N more in Activity (t)" (`block_notice` SS:2543) | Menu-bar `SandboxMenuSection` lists 2 recent unblockable blocks; panel header none | PARTIAL | Cosmetic. |
| A12 | Header alert notice "⚠ name: alert (+N more · Enter)" (`alert_notice` SS:2577) | Alerts column + detail labels | PARTIAL | Cosmetic. |
| A13 | Empty state "No sandboxes yet. Press n to start one, or run: cd <project> && defenseclaw sandbox run claude" (`empty_state` SS:2528) | `sandboxTable` SV:303 | PRESENT | |
| A14 | Rows still listed while state is `unavailable` (table is drawn from last rows whatever the state) | `SandboxesView.body` shows table/asks/activity only when `state == "ready"` | PARTIAL | Mac hides the sandbox list, asks and feed when the daemon is on but not connected to OpenShell. |
| A15 | Tab badge = asks + distinct unblockable blocks (`total_count` SS:2719) | no Sandboxes sidebar badge (`MainWindow.badge(for:)`) | MISSING | Cosmetic. |
| A16 | Overview line "Sandboxes: N running / M · K blocked destination(s) · J ask(s) waiting"; unavailable: "Sandboxes unavailable: reason" with `ACCOUNT_NOT_ALLOWED_REASON` when account denied (`overview_line` SS:2724-2740) | `SandboxOverviewCard` SV:633 | PARTIAL | Account-denied reason missing. |
| A17 | Platform gate (Windows unsupported text) | n/a on macOS | PRESENT (n/a) | |

## B. Sandboxes view: table and detail

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| B1 | Columns Name, Phase, Harness, Pack/Profile, Mode, Up, Sites, Blocked, Tool calls, Alerts (`data_table_columns` SS:2411) | `sandboxTable` SV:300: Name, Phase, Harness, Pack/Profile, Mode, Up, Sites (with blocked + AI), Alerts | PARTIAL | No Tool calls column (detail has it). Cosmetic. |
| B2 | **Runtime column** when Agent Substrate agents listed **or more than one backend set up** (`runtime_column` SS:2502; cell = `sandbox.backend or "openshell"` SS:2512) | added during audit (`sandboxTable`, shown when `status.backends.count > 1`) | PARTIAL | Cell shows the label, TUI shows the raw name. Unreachable on macOS today: `backends` is `["openshell"]`; box is `platform: refused`. |
| B3 | Substrate agents as rows in the same table (`_with_runtime` SS:2506) | Separate Agent Substrate panel (`RuntimeFeaturesView.substrateContent`) | PRESENT (elsewhere) | See K. |
| B4 | Alerts cell: health badge words + "N alerts" (`alerts_cell` SS:1665, `badge` SS:726) | count + `SandboxRaisedAlerts.cellText` | PRESENT | Wording differs. |
| B5 | Sort running first, then name | `SandboxSnapshot.apply` | PRESENT | |
| B6 | Detail: Name, Harness | `detailPairs` SV:340 / card title | PRESENT | |
| B7 | Detail **"Backend"** = `backend_label(row.backend)` ("OpenShell", "Strands Box (preview)", unknown name as is; empty → OpenShell) (SS:2670, SS:400) | added during audit (`detailPairs`, `SandboxBackend.label`) | PRESENT (in progress) | Always shown by the TUI, also with one backend. |
| B8 | Detail Phase, Up, Policy | table columns | PRESENT | |
| B9 | Detail "Your policy" (managed) | none | MISSING | See G. |
| B10 | Detail Repo policy, Skip-permissions, Project, Sites, Tool calls, Detached run, Hook events | `detailPairs` | PRESENT | |
| B11 | Detail "Last tool block" = `verdict_reason(last_blocked)` (strips advice written for the agent; SS:2686, SS:294) | raw `row.lastBlocked` | PARTIAL | Mac shows "…Do not retry it in another form." tail. |
| B12 | Detail "Asks waiting" = `pending_approvals` (SS:2688) | decoded (`pendingApprovals`) but not shown | MISSING | Minor. |
| B13 | Detail Image, Processes (GET …/processes, 12 lines), Undo/Pull lines | `detailPairs`, `SandboxProcessTree`, `undoLabel` | PRESENT | |
| B14 | Detail Destinations section: ≤12 hosts with kind/provider/requests/refused/failed/program lineage, "+N more", **"Model calls"** rows from `models` (`destination_pairs` SS:2780) | Inspector Network tab: `sandbox destinations NAME --json`, generic field table per host (`SandboxInspectionDecoding.destinations`) | PARTIAL | `models` (provider/model/calls/failed) never shown. |
| B15 | Detail Alerts (raised), Alert, Policy clamp, Warning | `detailPairs` + labels | PRESENT | |
| B16 | Detail keys line / chip "policy changed: a → b" | none | MISSING | Managed only (G). |

## C. Sandbox actions

| # | TUI key → action | Mac counterpart | Status | Note |
|---|---|---|---|---|
| C1 | `t` switch Sandboxes / Activity / Asks | one scroll with three cards | PRESENT | |
| C2 | `Enter` detail | `SandboxInspectorView` | PRESENT | |
| C3 | `r` refresh | Refresh button | PRESENT | |
| C4 | `n` new run: launch dialog (harness list filtered by `sandbox.admin.allowed_harnesses`, **backend picker when >1 backend → `--backend`**, folder + validation, `--name`, `--profile open|balanced|strict`, `--copy` locked on a no-mount driver with `copy_only_note`, `--safe`); argv `sandbox run <cmd> [--name N] [--copy] [--safe] [--profile P] [--backend B]` in folder (`SandboxLaunchValues.build` SL:94-119; `_sandbox_new_run` SP:1327; live-mount holder menu `_resolve_live_mount` SP:1354) | "Copy run command" copies the fixed text `cd <project> && defenseclaw sandbox run claude` (`header` SV:258-263) | PARTIAL | No harness/profile/name/safe/backend choice, no folder, no admin harness filter. `SandboxStatus.copyOnlyNote` exists but is unused. |
| C5 | `c` connect: `sandbox connect NAME` on the terminal | "Copy connect command" | PRESENT (copy) | |
| C6 | `s` stop: confirm, `sandbox stop NAME` on the terminal; exit 5 → kept/unsynced text | confirm, `sandbox stop NAME --yes`; exit 5 text; "Stop anyway…" → `--discard-unsynced` | PRESENT | Mac adds the discard path. |
| C7 | `d` delete: `sandbox delete NAME` (CLI asks) | confirm, `sandbox delete NAME --yes` | PRESENT | |
| C8 | `U` undo: copy/running → CLI on terminal; stopped mount → REST preview, confirm text lists what changes and what cannot be restored, "Nothing to undo", `undo_done_text` (`_sandbox_undo` SP:1101) | confirm with fixed text, then `sandbox undo NAME --yes` | PARTIAL | No preview before the destructive confirm (`sandbox undo NAME --preview` exists). |
| C9 | `R` review: REST review → pairs modal (`review_pairs` SS:2817) | `sandbox review NAME` CLI, raw output | PRESENT | |
| C10 | `P` pull menu: show (`pull NAME`), apply (`--apply`), branch (`--branch`), named branch (`--branch-name B`) | Copy pull command, Pull to branch, Pull to branch… | PARTIAL (by design) | Show/apply are copy-to-terminal only. |
| C11 | `u` unblock: menu "Only in X" / "In every sandbox (always)…", subtitle says why it was blocked (`block_explanation`), second confirm for always; REST `POST /egress/unblock` | `SandboxUnblockMenu` + confirm; CLI `sandbox unblock HOST --sandbox NAME` or `--always` | PARTIAL | Key text now via `unblockedConfigKey` (see I3). No "why blocked" line. No managed wording. |
| C12 | `w` wrappers menu: per harness "`claude` sandboxed: on/off", runs `defenseclaw sandbox enable|disable <command>`; refuses enable while off/unavailable/waiting/unreachable (`_sandbox_wrappers_menu` SP:1280) | Command palette only (`sandbox enable`, `sandbox disable`); setup wizard `--wrappers` | PARTIAL | No on/off state, no toggle in the panel. |
| C13 | `e` policy (managed): `GET /policy/explain` → "Your sandbox policy on this computer" pairs; unmanaged hint | none | MISSING | See G. |
| C14 | Hints for refused keys (not running, no snapshot, copy vs mount, selection lost) | buttons disabled | PRESENT (as disabled controls) | |
| C15 | Admin hints: "Unblocking is blocked by your organization's DefenseClaw policy; ask your DefenseClaw administrator (openshell.admin.allow_unblock is off)." (`_unblock_action` SS:2173); feed suffix / banner "your saved unblock is off: openshell.admin.allow_unblock" | none (the daemon marks blocks not unblockable, so the menu just is not there) | MISSING | No explanation why Unblock is absent. |
| C16 | One sandbox action at a time ("A sandbox action is still running") | `sandboxActionInFlight`, `sandboxActionsAvailable` | PRESENT | |

## D. Activity view

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| D1 | Columns Time, Sandbox, glyph, Event + suffix "(u unblocks)" / "(unblocked)" / "(approved)" | `activityCard` | PARTIAL | "approved" lift never set (D4). |
| D2 | Glyphs: tool.blocked / hook.blocked `⊘` (SS:923) | `SandboxActivity.glyph` SM:382: tool.blocked `✗`, hook.blocked `·` | PARTIAL | Tool blocks look like unblockable destinations. |
| D3 | Summary: `tool.blocked`/`tool.asked` through `verdict_reason`/`verdict_subject`; `approval.requested` adds destination when the message does not name it (SS:965-1008) | `SandboxActivity.summary` SM:395: raw reason; message as is | PARTIAL | Agent-directed advice shown; an ask whose message is a bare triage reason shows no destination. |
| D4 | `approval.resolved` approved → earlier blocks of the host marked lifted (SS:1826) | `merge` only removes the ask | MISSING | Old blocks keep an Unblock button after the ask was approved. |
| D5 | Reason labels table (`REASON_LABELS` SS:177), SSH text, large upload, metadata text | `SandboxReasonLabels`, `why` | PRESENT | 36/36 labels identical (checked programmatically). |
| D6 | Activity detail (Enter): Time, Sandbox, Event, Summary, Destination, Category, Reason, "Decided by" for tool verdicts, Unblock status incl. "no unblock opens SSH…" / "not unblockable here…" (SS:2600-2633) | Inspector "Activity & Logs" row → message only | PARTIAL | No per-event explanation of why Unblock is not offered. |
| D7 | `u` on a tool block → `TOOL_BLOCK_HINT` | none | MISSING | Cosmetic. |

## E. Asks view

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| E1 | List pending asks; sorted by created_at, id | `asksCard`, `SandboxAskRow` (daemon order) | PRESENT | |
| E2 | `a` approve / `x` reject: REST `POST /approvals/{id}` | CLI `sandbox approve|reject NAME ID` | PRESENT | |
| E3 | `A` always: confirm "Always allow X? Every future sandbox may reach it too (sandbox.egress.unblocked)."; success "always allowed X (saved to sandbox.egress.unblocked)" | confirm + `sandbox approve NAME ID --always` | PRESENT | Key text via `unblockedConfigKey` (see I3). |
| E4 | `A` not offered for host-port, host-local, risky, IP-literal, allowed-IP asks (`always_refusal` SS:1086; `always_offered` SS:2230); hint "No always for X: …; press a to approve once." | "Always…" always shown (`SandboxAskRow` SV:554) | MISSING | The command is refused by the daemon after the user confirmed. `allowed_ips` not decoded. |
| E5 | `A` refused when `allow_unblock` false | none | MISSING | |
| E6 | Ask detail: Ask id, Kind, Destination, Opens, Binary, Risk text, Reason, Rationale, Notes (`security_notes`), Attempts (`hit_count`), Decide | row: sandbox, kind, opens, binary · reason, risky icon | PARTIAL | `rationale` decoded but not shown; `security_notes`, `hit_count` not decoded. |
| E7 | Empty text `NO_ASKS_TEXT` | `SandboxSnapshot.noAsksText` | PRESENT | Word for word. |

## F. Toasts / notifications

| # | TUI toast (`_notice_for` SS:1899) | Mac (`SandboxSnapshot.notification(for:)` SM:632) | Status |
|---|---|---|---|
| F1 | blocked destination, 60 s dedupe per sandbox+host | `.blocked`, 60 s | PRESENT |
| F2 | approval.requested | `.ask` | PRESENT |
| F3 | finding nested_repo | `.finding` | PRESENT |
| F4 | finding hooks_unreachable | `.finding` | PRESENT |
| F5 | finding hooks_restored (success) | none | MISSING |
| F6 | finding hook_tamper (error) | none | MISSING |

## G. Managed computers (status `managed`, `GET /policy/explain` → `managed`)

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| G1 | Decode status `managed`: profile, description, provisional, effective_digest, updated_at, request_access, install_mode, driver, openshell_version, pending_restart, unavailable, **account_denied** (`decode_managed` SS:1202) | `SandboxDecoding.status` reads no `managed` | MISSING | |
| G2 | `account_denied` → state unavailable (SS:2298) | none | MISSING (new) | Mac shows "ready" and live buttons. |
| G3 | `managed_off_text` ordering: account profile (unless reason is `ORGANIZATION_OFF_REASON`) → `unavailable` → gateway_elsewhere → setting; contact tail "Need an exception? Contact X" / help desk; no tail for `SETUP_CHANGING_NOTICE` (SS:2308) | none; off state shows "Open Setup" and `sandbox setup` advice | MISSING | Wrong advice on a managed host. |
| G4 | `off_hint` managed branch | none | MISSING | |
| G5 | Policy line "Your policy: P · updated X ago · ● policy changed: … · e explains" (`policy_line` SS:1756), chip 90 s | none | MISSING | |
| G6 | `e`: policy pairs Profile/Sandboxes/Required/Agents/Credentials/Egress/Approvals/MCP/Workspace/Hooks/Cleanup/Policy id (`managed_policy_pairs` SS:1382); **new "Required" line for no managed runtime** (SS:1427) | none | MISSING | |
| G7 | Admin switches from explain (`allow_unblock`, `allowed_harnesses`) | none | MISSING | |
| G8 | Managed wording of unblock / always dialogs | none | MISSING | |
| G9 | Vault card "managed" flag | `SandboxVaultCard.managed` = `status.adminConfigured` | PARTIAL | Wrong signal; should be `status.managed != nil`. |

## H. Backends (new in 1.0.12, unchanged in 1.0.13)

All MISSING at the start of the audit. The concurrent engineer began this work during the audit; "Status now" is the working
tree as last read (model side landed, UI partly wired).

| # | TUI capability | Mac counterpart (working tree) | Status now | Note |
|---|---|---|---|---|
| H1 | Status `backend`, `backends` (`decode_status` SS:1285-1286) | `SandboxStatus.backend/backends`, `SandboxDecoding.status` | PRESENT (in progress) | Daemon text is not passed through a `_safe`-style sanitizer (control and bidi characters). |
| H2 | Per-sandbox `backend` (`decode_sandbox` SS:797) | `SandboxRow.backend`, `SandboxDecoding.sandbox` | PRESENT (in progress) | |
| H3 | `backend_label` (SS:400); table from `sandbox_backends.py` | `SandboxBackend.label`, `.table` | PRESENT (in progress) | Same rule: empty → OpenShell, unknown name as is, "(preview)". |
| H4 | `launch_backends` (SS:407) + picker + `--backend` only when the pick differs from the configured one (SL:285-291) | `SandboxBackend.launchChoices` exists; no caller; no launch dialog | MISSING (UI) | Names come from gateway JSON: allowlist against `SandboxBackend.table` before any argv. |
| H5a | Runtime column when >1 backend; cell = raw name `sandbox.backend or "openshell"` (SS:2512) | `sandboxTable`: `TableColumn("Runtime") { SandboxBackend.label(row.backend) }` | PARTIAL | TUI cell is the raw name ("openshell", "box"), not the label. Cosmetic. |
| H5b | Detail "Backend" row after Harness (SS:2670) | `detailPairs`: `("Backend", SandboxBackend.label(row.backend))` | PRESENT (in progress) | |
| H6 | Sandbox wizard "Backends" read-only row from `sandbox backends --json` (`sandbox_backend_lines` setup.py:5355; row at setup.py:5718; `probe_sandbox_machine` SP:358) | `SandboxBackend.setupLines(report:)` exists; no caller | MISSING (UI) | Port matches `sandbox_backend_lines` line for line. Live output would read "OpenShell: not installed · sandboxes off" and "Strands Box (preview): not on this machine (Strands Box (preview) on macOS is not available in this build yet)". |
| H7 | Error codes `backend_unsupported`, `rule_unenforceable` (sandboxapi/errors.go:56,59) | `GatewayErrorBody.sandboxMessage` allowlist lacks them (also `unsynced`, `needs_copy`, `internal`) | PARTIAL | |
| H8 | Policy explain `backend` key | `SandboxInspectionDecoding.defensePolicy` key filter omits `backend` | PARTIAL | |
| H9 | Inspector reads `openshell policy get|list|logs` directly | `SandboxInspectionStore.refresh` | PARTIAL | Wrong tool for a sandbox whose `backend` is not openshell; `defenseclaw sandbox policy show --sandbox NAME --rendered` is the backend-neutral read. Not reachable on macOS today (box is `platform: refused`). |

## I. Config key namespace (`openshell.*` v9 on disk ↔ `sandbox.*` v10 / in memory)

At the start of the audit every row below was STALE. During the audit the concurrent engineer added
`SandboxConfigKeys.swift` / `SandboxConfigDocument.swift` (ports of `sandbox_keys.py`: `v9`, `v10`, `key(forConfigVersion:)`,
`displayKey`, `runtimeKey`, `canonical`, `versionShapeError`, `YAMLNode.sandboxValue`, `YAMLNode.catalogValue`) and moved the
call sites. Status is as re-read in the working tree at the end of the audit.

| # | Place | Status now | Note |
|---|---|---|---|
| I1 | `AppState.sandboxesWatched` | FIXED in working tree | `config.raw.sandboxValue("sandbox.enabled")`: v9 reads `openshell.enabled`, v10 `sandbox.enabled`. |
| I2 | `TUIWizards.sandboxLiveDefaults` | FIXED in working tree | `raw.sandboxValue("sandbox.harnesses")`. |
| I3 | `SandboxesView` always-allow / unblock-everywhere dialogs | FIXED, differs from TUI text | `unblockedConfigKey` = `displayKey(configVersion:, "sandbox.egress.unblocked")`: a v9 file shows `openshell.egress.unblocked`. TUI 1.0.13 prints the literal `sandbox.egress.unblocked` on every file (SP:993,1026,1060,1077). Cosmetic. |
| I4 | `SandboxAdminLocks.lockedConfigKeys` / `locks(admin:managed:keys:adminKey:)` | FIXED, differs from TUI text | Targets are `sandbox.*` as in `openshell_admin_locks` (setup.py:8703-8714). Reason is now "(`<adminKey>`.locked: X)"; TUI 1.0.13 still prints the literal `openshell.admin.locked` (setup.py:8718). Cosmetic. |
| I5 | `ConfigEditorCatalog.openShellSection(config:runtimeVersion:)` | FIXED in working tree | 42 keys, identical set to `_openshell_section` at 1.0.13 (compared programmatically); middleware removed, `sandbox.openshell.trusted_ca_bundle` added; `runtimeKey` spells `openshell.*` for runtime < 1.0.12. |
| I6 | `DynamicConfigCatalog.uncataloguedSection` | FIXED in working tree | Compares in canonical (v10) spelling, so a v9 file's `openshell.*` keys are not listed as uncatalogued under a 1.0.13 catalog. |
| I7 | `ConfigRestartPolicy.restartKeys` | FIXED in working tree | Has `enterprise.sandbox`, `sandbox.backend`, `sandbox.box` (config_writer.py RESTART_KEYS). |
| I8 | `RuntimeFeatureAction.configKey(_:runtimeVersion:)` (vault auto-capture setting) | FIXED in working tree | `sandbox.vault.auto_capture` for 1.0.12+, which `config set` takes for v9 and v10 files (`_sandbox_change` config_writer.py:1292); note `config get sandbox.vault.auto_capture` prints `null` when unset (the legacy spelling printed the default `true`). |
| I9 | Sandbox config validation (`0` allowed for `sandbox.ingress_port`, `sandbox.openshell.egress_port`) | FIXED in working tree | `validateSandboxField(SandboxConfigKeys.canonical(field.key), …)`. |
| I10 | TUI strings that still say `openshell.admin.*` at 1.0.13: `ADMIN_UNBLOCK_NEXT`, `ADMIN_UNBLOCK_IGNORED` (SS:148,150), locked reason (setup.py:8718) | n/a | Use these literals if the C15 hints are added. |

## J. Vault (no TUI change 1.0.11 → 1.0.13)

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| J1 | Load `defenseclaw sandbox vault list --json`; drop `value` | `SandboxVaultStore.refresh`, `SandboxVault.decodeList` | PRESENT | Keys match: entries[].name,target,status,source,kind,captured_from,last_used_at,last_used_by,use_count; path; storage. |
| J2 | Summary line | `SandboxVaultList.summary` | PRESENT | Mac adds an unconfirmed count. |
| J3 | Columns NAME, HOST, STATUS, SOURCE, LAST USED | Table + Uses | PRESENT | |
| J4 | Detail line | `SandboxVaultEntry.detailText` | PRESENT | Unknown `source`: TUI says captured, Mac says "added by you" (`sourceText`). |
| J5 | Empty text | `SandboxVault.emptyText` | PRESENT | |
| J6 | `a` add: `sandbox vault add --host H --value-stdin NAME` | `.add` | PRESENT | Same argv. |
| J7 | `c` confirm: `sandbox vault confirm --yes NAME` + consequence | `.confirm` | PRESENT | |
| J8 | `v` replace: `sandbox vault replace --value-stdin NAME` | `.replace` | PRESENT | |
| J9 | `e` set host: `sandbox vault bind --host H NAME` | `.bind` | PRESENT | |
| J10 | `n` rename: `sandbox vault rename NAME NEW` | `.rename` | PRESENT | |
| J11 | `d` delete: `sandbox vault remove --yes NAME` + consequence | `.remove` | PRESENT | |
| J12 | `Enter`: `sandbox vault show NAME` (read-only) | none | PARTIAL | List already shows the same fields; no way to run `show`. |
| J13 | `r` refresh; reload after any `sandbox vault …` command | Refresh; reload after each change | PRESENT | |
| J14 | Name / host validation hints | `nameProblem`, `hostProblem` | PRESENT | |
| J15 | Tab badge = entry count | none | MISSING | Cosmetic. |

## K. Agent Substrate

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| K1 | `defenseclaw substrate list --json` every ≤15 s while the panel is open (`load_substrate_list` SP:343) | `RuntimeFeaturesView.load` on open/refresh | PRESENT | |
| K2 | Parse `actors[]`: name, atespace, state, profile, connector, template, batch_id, unattended, created_at, deleted; name/atespace must match `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`; sorted by name, atespace; `ref` = `atespace/name` when a name repeats; first 50 + "+N more" (`parse_substrate_list` SUB:150) | `substrateContent`: name, state, connector, profile, atespace, template; drops deleted; first 50 | PARTIAL | No sort, no age ("up 3h05m"), no unattended, no ref, no name check. |
| K3 | Notes: exit 4 → "Agent Substrate: not signed in. Run: defenseclaw substrate login"; other failure → last stderr line; unreadable JSON | exit 4 → "Not signed in to Agent Substrate. Use Actions → Sign in."; else generic | PRESENT | |
| K4 | Row `c` → `substrate connect REF` on terminal | Actions → Connect to agent (typed name, copy for Terminal) | PARTIAL | Not row-bound. |
| K5 | Row `P` → `substrate pull REF` on terminal | Actions → Pull agent work (copy) | PARTIAL | Not row-bound. |
| K6 | Row `d` → consequence modal, then `defenseclaw substrate delete REF --yes`, drop the row (`_substrate_delete` SP:1451) | none | MISSING | No delete anywhere in the app (not in palette either; TUI palette has none too). |
| K7 | Row `Enter` → detail line | GroupBox | PRESENT | |
| K8 | Palette: substrate login/run/connect/pull need a terminal (`SUBSTRATE_TERMINAL_VERBS`) | `CommandRegistry` ids 138-145, `requiresTerminal` | PRESENT | Registry rows identical to `registry_data.py`. |
| K9 | (Mac extras) doctor, usage, approvals actions | `Runtime1010Features.substrate` | — | |

## L. CLI changes 1.0.11 → 1.0.13 (`cmd_sandbox.py` +98, `cmd_substrate.py` +61)

| Change | Mac impact | Status |
|---|---|---|
| `sandbox backends` (`--json`) | decoder ported, not called | MISSING (H6) |
| `sandbox run --backend` | no launch dialog | MISSING (H4) |
| `sandbox setup --install`, `--backend`, `--discard-recovery`; `--install-openshell` kept as alias | wizard uses `--install-openshell` (still valid; TUI wizard too) | PRESENT |
| `sandbox doctor --backend`, `--all` | wizard runs `sandbox doctor` | PRESENT |
| `sandbox connect --accept-policy-change DIGEST` (Box) | n/a | — |
| `sandbox policy show --backend --rendered`, `policy explain --backend`, `policy test --backend`, `pack validate --backend` | inspector uses `policy explain --sandbox NAME --json` (valid) | PRESENT |
| `sandbox stage-images --from DIR` | not in TUI palette either | — |
| `sandbox teardown --backend --all` | not used | — |
| help text `openshell.*` → `sandbox.*` | text only | see I3 |
| `cmd_substrate.py`: help text (doctor, migrate, setup `--namespace` default `defenseclaw-system`, template `--kit-version`), Windows exec | no argv change for list/login/run/connect/pull/doctor/usage/approvals | PRESENT |
| TUI command registry sandbox/substrate rows | unchanged; `CommandRegistry` matches | PRESENT |
| REST routes | unchanged (`/status`, `/sandboxes`, `/approvals`, `/activity`, `…/processes`, `…/logs`); new `status?backend=`, `/policy/rendered`, `/secret` unused by the TUI panel | PRESENT |

## M. JSON keys read by Swift vs emitted at 1.0.13

| Payload | Swift decoder | Result |
|---|---|---|
| `GET /status` | `SandboxDecoding.status` | All keys it reads exist. `backend`, `backends` added during the audit. Not read: `managed{…}` (also `ingress_addr`, `egress_addr`, `port_conflict`, which the TUI does not show). |
| `GET /sandboxes` | `SandboxDecoding.sandbox` | All keys exist (hooks.*, egress.*, snapshot.undone_at/accepted_at, repo_policy.tightened, nested_repos, violations, warnings, old_supervisor, image, created_at, process_tree). `backend` added during the audit. |
| `GET /approvals` | `SandboxDecoding.approvals` | Keys exist. Not read: `security_notes`, `hit_count`, `allowed_ips`. |
| `GET /activity` | `SandboxDecoding.event` | `ActivityEvent` keys unchanged 1.0.11 → 1.0.13. Not read: `bytes_up`. |
| `…/logs`, `…/processes` | `SandboxRunLog.decode`, `SandboxProcessTree` | OK. |
| `sandbox policy explain --sandbox N --json` | `SandboxInspectionDecoding.defensePolicy` | Requires `pack` + `settings[{key,value,source,origin}]`: OK. New `backend` filtered out. |
| `sandbox destinations N --json` | `SandboxInspectionDecoding.destinations` | Requires `name`, `destinations[].host`: OK. `models` ignored. |
| `sandbox vault list --json` | `SandboxVault.decodeList` | OK. New `sealed`, `storage_note` unused (TUI ignores them too). |
| `sandbox doctor --json` | `SetupDefinitions.sandboxMachineCheck` | `openshell_install`, `openshell_upgrade`, `openshell_install_version` present. New `backend` unused. |
| `substrate list --json` | `RuntimeFeaturesView.substrateContent` | `actors[]` keys OK; `created_at`, `unattended`, `batch_id` unused. |
| Sandbox API error body | `GatewayErrorBody.sandboxMessage` | Code allowlist lacks `backend_unsupported`, `rule_unenforceable`, `unsynced`, `needs_copy`, `internal`. |
