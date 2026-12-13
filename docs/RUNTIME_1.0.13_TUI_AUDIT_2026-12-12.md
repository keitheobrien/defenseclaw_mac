# Runtime 1.0.13 alignment and TUI capability audit — 12 December 2026

Branch `kobrien/runtime-1.0.13-parity`, on top of `acabf4d` (DefenseClawMac
1.1.40, last aligned to runtime 1.0.11). The work is versioned 1.1.41.

The app was compared with the runtime at tag `1.0.13` in two passes: every
change between 1.0.11 and 1.0.13, and every capability of `defenseclaw tui`,
panel by panel. Gaps were then closed in the Swift sources and checked with
unit tests, many of which compare the Swift port with the installed runtime's
own Python functions. **No panel was walked in a running app.** A Debug build
was launched once beside the installed app: its main window appeared and it
logged no errors or faults in its first seconds. Beyond that, every view
change is compile-checked only.

## Exact targets

| Target | Identity |
| --- | --- |
| Runtime source | tag `1.0.13` = `e25ca82175` (2026-12-12); `1.0.12` = `b27e7c6619` (2026-12-08) |
| Installed runtime | `defenseclaw, version 1.0.13`; gateway live on 127.0.0.1:18970; `config.yaml` is `config_version: 9` |
| Mac app starting point | `acabf4d` (1.1.40) |
| Upstream delta 1.0.11 → 1.0.13 | 90 files under `cli/defenseclaw`, 14 of them under `tui/` |
| Host | macOS 27.2.1, Xcode 27.2, Debug build, ad-hoc signing |

`~/.defenseclaw`, `~/.local/bin`, the gateway, credentials, hooks and
`config.yaml` were treated as read-only: `--help`, `list` / `status` / `show`
commands, gateway GETs and read-only imports of the runtime's Python only.

## What changed in the runtime, and what the app does now

| Runtime change | App |
| --- | --- |
| 1.0.12: sandbox settings moved from `openshell.*` to `sandbox.*` (config_version 10). A version 9 file keeps the old spelling, and the runtime refuses the wrong shape for a file's version. | `SandboxConfigKeys` / `SandboxConfigDocument` port `sandbox_keys.py`. Reads follow the file's version, writes use the name the installed runtime takes, texts show the file's own spelling. The Swift key table equals the installed runtime's. |
| 1.0.12: sandbox backends (`openshell`, `box`), `sandbox backends --json`, per-row backend, `sandbox run --backend` | Status and rows decode the backend; a Runtime column and detail row appear when more than one backend is set up; the New Run sheet offers a backend only then; the Sandbox wizard shows the backends report. |
| 1.0.12: `defenseclaw rollback`, `config migrate`, `RESTART_KEYS` changes | Rollback is a guarded action in Settings and a typed palette command; the restart-key list equals the installed runtime's; a saved config reports the runtime's own `restart_required`. |
| 1.0.13: registry entry `error`; agent identity `install_fp`, `install_hint`, `subagents_seen`, `dropped_roots` and a row key with the claimed root; managed sandbox `account_denied`; `sandbox.pack` wording; long-context price tier; Plane D runtime visibility | All decoded and shown. Agent rows no longer collide when one agent claims several roots. |
| Python whole-document writer emits indentless block sequences, folded scalars and `null` | The built-in YAML parser reads them. Before this, a `key:` followed by `- item` at the same indent dropped that list and every sibling key after it. |

## Gaps closed, by area

The audit's row-by-row tables (state **before** the fixes) are in
[`docs/runtime-1.0.13/coverage/`](runtime-1.0.13/coverage/).

### Shell: palette, Activity, Settings

- **Typed command line** (the TUI's `:`). The palette takes a raw
  `defenseclaw …` line. Shell operators are refused, the first word must be a
  root command the installed CLI lists, gateway commands must be
  registry-backed. Risk, restart effect and the Cancel-by-default rule are
  ports of the TUI's; 344 commands were compared with the installed runtime's
  `infer_command_risk`, `mask_argv`, `build_command_preview` and
  `wizard_secrets_to_env` with no difference.
- **Read-only gate.** A typed command is treated as a mutation unless it is
  provably a read. This is deliberately stricter than the TUI, whose risk
  model calls `config set` read-only.
- **Secrets.** Secret flags the CLI also reads from the environment leave
  argv; the Activity line and the pasteboard mask what remains.
- **Uninstall** (the TUI's Overview `X`): Preview plan, keep data, wipe data,
  everything, with `--keep-openclaw`, `--stop-sandboxes` and
  `--skip-sandbox-teardown`. The preview is the default; every other choice is
  confirmed with Cancel as the default button.
- **Roll Back Runtime** in Settings, shown only while the runtime keeps a
  previous install.
- **Toasts.** Copy / Export / Diagnose reported through system notifications,
  which macOS does not show for the frontmost app. They now report in the
  window.
- **Activity:** Run Again (only for runs that carried no stdin, environment
  value or secret-looking argument; a mutation is confirmed first) and Save
  Output for any entry.
- **Update notice** follows `update.check: false` and managed deployments.
- **Model suggestions** in the LLM and Guardrail wizards, read from the
  installed runtime's own model catalog.
- **`keys fill-missing`** is terminal-only, as in the TUI.

### Monitor: Overview, Alerts, Audit, Logs, Activity

- **Acknowledge and dismiss act on exact alerts** (`--id`, validated against
  the gateway's token rule, batched) instead of a whole severity class; Dismiss
  was missing.
- **Hook counters** come from the same rows the runtime counts. The live
  result equals the runtime's `connector_hook_event_stats()`.
- **Actionable alert lane**: on the live database it returns the same 500 IDs,
  order and severities as the runtime's reader; 86 of them were outside the
  CLI's newest-500 window and were previously invisible.
- **Audit**: native record body, structured facts, the six presets, related
  events, `field:value` search, an error state for an unreadable store.
- **Activity → Mutations** reads the TUI's mutation buckets with before/after
  lines.
- **Judge response history**, Logs severity chips and presets, doctor cache
  schema 2, Gateway and Sinks rows, more Overview notices.
- **Query cost.** `canonicalHistory` ordered by an aliased expression and
  sorted the whole table on every pulse (670 ms on the live database, 5 ms
  after the fix).
- **Stopped gateway.** macOS's libsqlite3 cannot read a WAL-mode `audit.db`
  through a plain read-only handle once the gateway has removed the `-wal` /
  `-shm` sidecars, so Alerts, Audit and the counters went blank whenever the
  gateway was stopped. The store now reads such a file with `immutable=1`,
  reopens when the file changes, and never opens it read-write. Reproduced on
  a scratch database; the new test fails without the fallback.

### Setup wizards and config editor

- **Untouched Apply is a no-op** for Gateway, Guardrail and Connector: fields
  seed from the live config and a flag is sent only when changed. Before, an
  untouched Gateway apply rewrote host and ports.
- **Guardrail wizard**: scope, approval, port, judge group and the rest of the
  TUI's fields. **LLM wizard**: instance, Bedrock, Vertex, Azure, TLS,
  inherit, ping. **Sandbox wizard**: all 10 harnesses, backends report,
  machine check, `--no-mounts`.
- **Config save** follows the TUI: refuses keys the runtime does not model,
  `check_saveable()`, `save(actor=…, reason=…)`, the runtime's
  `restart_required`, and the `config-update` audit record with masked values.
- **Setup centre** shows each task's status (a port of `task_status`; equal to
  the runtime's on the live config for the 19 tasks compared).
- **Pickers** for destination and webhook names; credentials remove and
  list-missing; Splunk options; notification toggles.
- 75 distinct wizard argv were accepted by the installed 1.0.13 parser.

### Sandboxes, Vault, Agent Substrate

- Managed policy (including `account_denied`), the "Your Policy" sheet, and
  organization refusal captions.
- Always-allow refusal, New Run sheet, wrappers ("Sandboxed by Default"),
  undo preview, substrate agent list with Delete, verdict rendering, two
  notifications, detail rows.

### Govern and Discover

- **Plugin Unblock ran `plugin allow`**, which allow-lists the plugin over
  later scan verdicts. It runs `plugin unblock` now.
- **Enable Runtime** omitted `--no-enable-host-plane` and could turn the
  privileged host plane back on.
- Global tool rules and globally blocked skills are unblocked globally; the
  skill menu follows `actions.install`.
- Set MCP no longer forces a transport and takes environment pairs through
  the child environment; the MCP Scan column reads the fields the CLI emits.
- Registries: entry errors, rejected state, confirmed Approve and Require
  with the TUI's enforcement text.
- Policies: live secret-flow summary, header and headline, custom pack
  folder, global pack toggle on single-connector installs.
- AI Discovery export, disable and header; Inventory fast scan and summary;
  catalog row detail with a jump to the registry entry; routing long-context
  prices, `--deny` / `--message`, per-row Remove.

## Verification

- **Build:** `xcodebuild … -configuration Debug … build` with ad-hoc signing:
  `** BUILD SUCCEEDED **`, no Swift warnings.
- **Tests:** all 57 `script/test_*.sh` pass with `DEFENSECLAW_RUNTIME_PYTHON`
  and `DEFENSECLAW_UPSTREAM_ROOT` set (50 existed before this work and passed
  on `acabf4d` too). In the full sweep 55 passed and the two new Monitor
  scripts failed only because they had lost their executable bit in the
  merge; both pass once restored. `test_inspector_native_layout` prints SKIP
  without `--run-gui`.
- **New test scripts:** `test_command_line_model`, `test_uninstall_plan`,
  `test_llm_model_catalog`, `test_sandbox_config_keys`, `test_mini_yaml_parser`,
  `test_monitor_audit_projection`, `test_doctor_cache`.
- **Repository compatibility audit**
  (`.codex/skills/defenseclaw-runtime-compat/scripts/audit_compatibility.py`
  against the 1.0.13 checkout): the command palette matches all 282 registry
  entries, the setup catalog exposes 28 sections, runtime dependencies are
  satisfied. Its two failures are the stored baseline, last written for
  release 1.1.30 in October; it was left as it is.

## Not verified

- **No UI was exercised by the audit.** Sheets, dialogs, inspectors, toolbar
  items, menus and toasts were not clicked; the one Debug launch only
  confirmed that the app starts and shows its window. The opt-in native GUI
  harness was not run.
- **No mutating command was run** against the live install: acknowledge,
  dismiss, uninstall, rollback, config save, registry, sandbox, substrate and
  notification commands are tested as argv only. The config-save script ran
  against stubs.
- **Data this Mac does not have:** sandboxes are off and OpenShell is not
  installed, there is no managed daemon, Substrate is signed out, runtime
  planes are disabled, and there are no registry sources, tool rules, price
  table or judge rows. Those paths rest on fixtures and the runtime source.
- **Older runtimes:** 0.8.x flags were not re-probed.

## Deliberate differences from the TUI

- The wipe-data and uninstall-everything choices run from the app. The TUI
  only names their terminal command, because an open TUI holds the data
  folder; the Mac app does not.
- Activity Run Again keeps no stdin and no environment values.
- Splunk `--show-credentials` and `sandbox vault show` are not offered:
  Activity would record the printed secrets.
- The Guardrail wizard sends approval only when changed, so an untouched
  Apply stays a no-op.
- `decision_model.block_risk_score` is validated 0–2 as `config.py` bounds it;
  the TUI's 0–1 would reject its documented default.

## Behaviour changes worth a second look

- **First run** now offers the proxy-backed connectors (`zeptoclaw`,
  `openclaw`) in the single-connector picker, as the TUI's first-run panel
  does. This reverses the app's earlier hook-only rule for that explicit
  choice; detection and `--observe-all` stay hook-only.
- **Opening Setup** runs `keys list --json` and
  `setup observability list --json` as unrecorded reads, like the catalog dump.

## Remaining gaps

- **Overview:** the RUNTIME box and full Cowork status, and four notices
  (runtime unobserved / watching, routing tile, elevated sidecar, history
  loading). They need a polled runtime snapshot the app state does not hold.
- **Setup centre:** readiness checks for Telemetry, Registry / Asset Policy
  and Restart Pending; the credential table; per-destination redaction rating;
  `observability_status` in the config editor.
- **Sandboxes:** the live-mount conflict is a blocking note rather than the
  TUI's three-way choice; a non-OpenShell sandbox's policy is named, not
  rendered; no sidebar badge.
- **Govern / Discover:** MCP Unset text naming the connector's config file,
  the `claude desktop:` detail line, runtime `plane_fix` /
  `health_explanation` / `next_action` hints, "+" on a truncated Agents tab,
  per-sub-tab Inventory columns.
- **Shell:** Gateway menu Start and Restart are not confirmed (Stop is).
