# Shell cluster coverage: `defenseclaw tui` 1.0.13 vs DefenseClawMac (acabf4d + working tree)

Paths: TUI = `<defenseclaw checkout at tag 1.0.13>/cli/defenseclaw/` (prefix `tui/` unless noted).
Mac = `<this repository>/DefenseClawMac/`.
Status: PRESENT / PARTIAL / MISSING. "n/a" = terminal-layout affordance with a native Mac convention (intentional).

## A. Global key bindings and actions

| # | TUI capability (symbol, file:line) | Mac counterpart (symbol, file:line) | Status | Note |
|---|---|---|---|---|
| 1 | Panel switch keys `1-9 0 A V N R P T M K` (`PANELS`/`OPTIONAL_PANELS` app.py:566-591, `on_key` app.py:2528, `action_switch_panel` :2949) | Sidebar + `CommandMenu("Go")` with Cmd-1..0 (`goButton`, App/DefenseClawApp.swift:41, :94) ; `MainWindow.panelView` Features/MainWindow.swift:232 | PRESENT | Mac has 18 panels (adds Substrate; Vault lives inside Sandboxes). Panels 11+ have no shortcut (layout). |
| 2 | `Tab`/`Shift+Tab` next/previous panel (`action_next_panel` :3787, `action_previous_panel` :3800) | Sidebar arrow keys / Go menu | PRESENT | n/a |
| 3 | `Ctrl+P` fuzzy panel jumper (`action_open_panel_jumper` :3842, screens/panel_jumper.py) | Go menu, sidebar | PRESENT | No fuzzy search; reachability equal. |
| 4 | `:` / `Ctrl+K` command drawer + palette (`action_open_command` :3810, `_render_command_palette` :4111, `_palette_matches` :4141) | `CommandPaletteView` Features/CommandPaletteView.swift:19, Cmd-Shift-P (DefenseClawApp.swift:79), toolbar button MainWindow.swift:89, Activity "Run Command" ActivityView.swift:89 | PARTIAL | See rows 20-29: no raw command line, no extra args on most entries, no MRU. |
| 5 | `?` help overlay (`action_toggle_help` :3902, `_help_sections` :5026) | Help menu link to docs (DefenseClawApp.swift:167), menu shortcuts, `dcQuickHelp` | PARTIAL | No in-app shortcut sheet; cosmetic. |
| 6 | `Ctrl+\` theme picker, persisted (`action_open_theme_picker` :3869, screens/theme_picker.py, `TUIState.theme`) | System light/dark (`CiscoTheme`, DesignSystem/CiscoTheme.swift:34) | n/a | Intentional Mac convention. |
| 7 | `Y` copy last command output (`action_yank_output` :6587, `_last_run_output_payload` :6558, `_clipboard_copy` :6503) | `AppState.copyLastCommandOutput` App/AppState.swift:1950; Actions menu Cmd-Shift-C | PARTIAL | Action works; its confirmation/warn toast is not presented while the app is frontmost (row 40). |
| 8 | `Ctrl+S` save last output to `<data_dir>/last-run.log` 0600 (`action_save_last_run_log` :6728) | `AppState.exportLastCommandOutput` AppState.swift:1967; Cmd-Shift-E | PARTIAL | Same file, header and mode; result toast (with path) suppressed in foreground (row 40). |
| 9 | `D` background doctor, 60 s budget, toast summary (`action_run_diagnose` :6615, `_run_diagnose_background`) | `AppState.runBackgroundDiagnose` AppState.swift:2000; Cmd-Shift-D | PARTIAL | Runs and reloads doctor cache, but the only output (toast) is suppressed in foreground (row 40). Mac does not refuse while another command runs (TUI does). Timeout text differs. |
| 10 | `Ctrl+C` cancel running command, else quit (`action_cancel_or_quit` :4071, `_cancel_running_command` :13835) | Activity inspector Cancel (`CommandActivityStore.cancel` DataLayer/CommandActivityStore.swift:168), Cmd-Q | PRESENT | |
| 11 | `q` close drawer/help/detail/strip, then quit (`action_local_close` :4029) | Esc / close buttons / Cmd-W / Cmd-Q | PRESENT | n/a |
| 12 | `m` connector filter picker in multi-connector installs (`_open_connector_filter_picker` :14553, services/connector_filter.py) | `AppState.cycleConnectorFilter` AppState.swift:2586, "Next Connector Filter" Cmd-Shift-M (DefenseClawApp.swift:85), `connectorFilterAllows` :2597 | PRESENT | Cycle instead of list; per-panel pickers exist. Session-scoped in both. |
| 13 | `m` on Overview, single connector: mode picker "Switch active claw connector" -> `setup <alias> --yes` with preview (`_open_mode_picker` :14521, screens/mode_picker.py:42, `connector_setup_command` panels/setup.py:2169) | Setup > Connector Setup wizard (`id: "connector"`, Features/SetupDefinitions.swift:122); palette `setup <connector>` entries | PRESENT | No dedicated switch sheet with per-connector taglines/preview text; same argv. |

## B. Command line, registry, palette

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| 20 | 282 registry entries (`GO_PARITY_REGISTRY` registry_data.py:21; `build_registry` registry.py:50) | `CommandRegistry.all` (282) DataLayer/CommandRegistry.swift:233, `paletteCommands` :521 | PRESENT | Script check: argv, binary, category, needs_arg all equal. Only `setup webhook add` usage hint differs (Mac text matches the real CLI; upstream hint is wrong). |
| 21 | Raw command line: `defenseclaw <any root click command> ...` (`_parse_raw_binary` command_line.py:118; root check `_root_click_commands`) | none | MISSING | Finding 1. Only way the TUI reaches `rollback`, `config migrate`, `guardrail semantic start`, `sandbox stage-images`, `sandbox backends`, `reset --yes`, `uninstall --all --binaries`, etc. |
| 22 | Alias + extra args on ANY entry (`match_command` registry.py:80 longest prefix; `_palette_command_with_args` app.py:4183) | Arguments field only when `requiresInput` (`commandDetail`, CommandPaletteView.swift:144) | PARTIAL | Finding 1. `executionPlan(extraArguments:)` already accepts extras for every entry; only the field is hidden. |
| 23 | Raw `defenseclaw-gateway ...` only when backed by a registry entry (command_line.py:140) | registry entries only | PRESENT | Same restriction; `enterprise owner status/reselect` is therefore NOT reachable from the TUI either. |
| 24 | Shell operators / env prefixes rejected (`SHELL_OPERATORS` command_line.py:13, `_is_env_prefix`) | argv arrays, never a shell (`CLIRunner`); `CommandArgumentParser` CommandRegistry.swift:570 | PRESENT | |
| 25 | `needs_arg` validation with `arg_hint` (command_line.py:102) | Run disabled when `requiresInput` and empty (CommandPaletteView.swift:227) | PRESENT | |
| 26 | Risk model `infer_command_risk` (command_line.py:177): read-only / setup / mutation / restart / destructive / secret; read-only runs at once, others preview | `CommandDefinition.isDestructive` :99, `changesState` :104, `requestRun` CommandPaletteView.swift:249 | PARTIAL | Mac is stricter for scans/doctor (fine). No restart/secret class; `uninstall --dry-run` and `connector teardown` styled destructive (TUI: setup / mutation). Finding 6. |
| 27 | Preview modal: masked argv, Origin/Risk/Restart line, tailored summaries, Cancel focused for destructive/secret/restart/upgrade/rollback/gateway stop/`registry require` (screens/command_preview.py:63, :87, :207, :246, :272) | `.confirmationDialog` showing the command (CommandPaletteView.swift:113) | PARTIAL | Finding 6: no restart effect, no tailored summary, Return runs restart-class commands. |
| 28 | Secret masking of argv in preview, Activity, status, MRU (`mask_argv` command_preview.py:154; `_masked_display` command_line.py:58); secret flags moved to env (`wizard_secrets_to_env` panels/setup.py:6177, `WIZARD_SECRET_ENV` :6167) | `CommandDefinition.displayCommand` :159, `CommandActivityStore.displayCommand` :208 (only `keys set` protected) | PARTIAL | Finding 3: palette extra args such as `--token <secret>` are shown and stored in clear. |
| 29 | Palette ordering: MRU (5, persisted) then `doctor, status, alerts, scan skill --all, setup codex, keys list` (app.py:4141-4165; `PALETTE_MRU_LIMIT` services/tui_state.py:35) | Registry order, first row `init` preselected (`selectedID`, CommandPaletteView.swift:25) | PARTIAL | Cosmetic; default selection is a setup mutation. |
| 30 | Bare `setup` (`setup connector`, `open setup` entries) intercepted -> Setup panel + Connector Setup wizard (`_submit_command_text` app.py:4365, intercept at :4415-4428) | Palette runs `defenseclaw setup` as a subprocess | PARTIAL | Finding 5: prints group help; never opens Setup. |
| 31 | Interactive commands run in a PTY; prompts answered from Activity (`CommandExecutor._run_pty` executor.py:257, `write_stdin` :116, `_on_activity_stdin_submitted` app.py:4218, `_forward_activity_stdin` :12701) | `requiresTerminal` -> "Copy it and run it in Terminal" (CommandRegistry.swift:115, CommandPaletteView.swift:179); no stdin channel | PARTIAL | 13 entries terminal-only on Mac (setup llm/skill-scanner/mcp-scanner/gateway/galileo, agent discovery setup, sandbox setup, substrate login/run/connect/pull, reset, uninstall). Wizards cover the setup ones. `fix credentials` (`keys fill-missing --yes`) is not flagged and aborts (Finding 5). |
| 32 | Substrate terminal verbs handed to a real terminal (`substrate_needs_terminal` services/substrate_state.py:65) | `requiresTerminal` substrate login/run/connect/pull | PRESENT | Same four verbs. |
| 33 | Result footer: `command_result_summary` / `suggested_next_action` (command_line.py:496, :355) | `suggestedNextAction`, `outputSummary`, `inferredEffects` (CommandActivityStore.swift:163, :217) | PARTIAL | Generic "Review the output, then run DefenseClaw Doctor." Cosmetic. |

## C. Screens

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| 40 | Toasts: info/success 4 s, warn 6 s, error 8 s, max 3 (widgets/toasts.py:31-36; `notify_toast` app.py:9117); every command finish toasts (`_strip_finished` :8998) | `AppState.notify` AppState.swift:2824 (UNUserNotificationCenter); `AppDelegate.userNotificationCenter(_:willPresent:)` DefenseClawApp.swift:287 returns `[]` for non-sandbox categories | PARTIAL | Finding 2: feedback is dropped whenever the app is frontmost. |
| 41 | Uninstall modal `X` (screens/uninstall.py:68): Preview plan `uninstall --dry-run`; Uninstall keep data `uninstall --yes` (danger, double confirm); wipe data / everything show terminal commands `defenseclaw uninstall --all` / `--all --binaries` | Palette entries `uninstall dry-run`, `uninstall --yes`, `uninstall --all --yes`, `uninstall` (terminal-only) CommandRegistry.swift:422-424, :480 | PARTIAL | Finding 4: no entry point outside the palette, no `--all --binaries`, no `--stop-sandboxes` / `--skip-sandbox-teardown` / `--keep-openclaw`. |
| 42 | Notifications toggle `b` (screens/notifications.py:46): current -> next state, `setup notifications on|off --yes` | Palette `setup notifications` + args (CommandRegistry id 24); config editor `notifications.enabled` (Features/ConfigEditorDefinitions.swift:434); routing wizard SetupDefinitions.swift:1008 | PRESENT | No one-click toggle with state preview (cosmetic). App-level notification toggles are separate (AppSettingsView.swift:411). |
| 43 | Model picker: curated per-provider catalog + free text (`_open_model_picker` app.py:13702, `llm_catalog_models` panels/setup.py:6454, screens/model_picker.py) | Plain text field `WizardField(key: "model", ... .text(placeholder: "claude-sonnet-4-6"))` SetupDefinitions.swift:313 | PARTIAL | Finding 9: no catalog suggestions. |
| 44 | Destructive consequence modal: safe default, danger row needs two confirms (`_destructive_intent_modal` app.py:14843, screens/consequence.py:342) | Destructive-role confirmation dialogs | PRESENT | Single confirm, Cancel default for destructive role. |
| 45 | Command preview modal | see row 27 | PARTIAL | |
| 46 | Detail / action-menu widgets (screens/detail.py, widgets/action_menu.py) | Inspectors, context menus | n/a | |

## D. Chrome and background services

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| 50 | Status strip (`status_segments` widgets/status_strip.py:61): Gateway, applied policy, Watchdog, Guardrail, missing Keys, N alerts, connector, redaction, posture, cmd count, running, stale, version | Overview services/configuration/notices (`AppState.services` AppState.swift:1817, `overviewNotices` :2151, `configurationRows` :2457), menu bar icon/popover (`menuBarState` :396, Features/MenuBarPopover.swift) | PRESENT | Not a persistent strip; all sources surfaced. Command count / stale / unfocused not shown (cosmetic). |
| 51 | Hint bar (widgets/hint_bar.py) | Menus, toolbar help | n/a | |
| 52 | Tab unread badges from `panel_seen_counts` (app.py:2784, :2961) | Alerts badge + Overview degraded mark (`badge(for:)` MainWindow.swift:206) | PARTIAL | Cosmetic. |
| 53 | Config auto-reload: 1 s poll, inode+mtime+ctime+size+SHA-256+`config.generation.json`, backoff, keep last valid snapshot, header error (services/config_watch.py:123; `_poll_config_once` app.py:13937; status "Configuration refreshed from disk.") | 5 s pulse: `InstallationContext.diskSignature` (mtime+size of config.yaml and .env) DataLayer/InstallationContext.swift:149; `AppState.pulse` AppState.swift:760-797 runs `config validate`, keeps last snapshot, `config.loadError` notice :2184 | PRESENT | Weaker signature, slower cadence; also covers .env. Cosmetic. |
| 54 | Reload after `setup/init/sandbox/registry/guardrail/settings` (`_refresh_cached_config` app.py:14012; `config_reloaded` :4700) | `runCommand(refreshOnSuccess:)` -> `reloadConfig()` AppState.swift:1061, :2738 | PRESENT | |
| 55 | Update notice once per session, toast + Activity line (`_check_for_update` app.py:2450; `available_message` update_notice.py:55); silent when `update.check: false`, `DEFENSECLAW_NO_UPDATE_CHECK`, `CI`, managed host (`_disabled` :77); 24 h cache | `runtimeUpdateBanner` MainWindow.swift:306; `AppState.checkForUpdates` AppState.swift:1369, `refreshRuntimeUpdate` :1516; 6 h throttle | PARTIAL | Finding 8: opt-outs and managed-host silence not honored. |
| 56 | Upgrade `u` -> `defenseclaw upgrade` with preview, Cancel default; palette `upgrade` (`upgrade --yes`); `--version X.Y.Z` via extra args (overview_state.py:667; command_preview.py:207) | `runRuntimeUpgradeIfAvailable` AppState.swift:1636 -> `RuntimeUpgradeResolverCommand.invocation` (`upgrade --yes --version X`, env `DEFENSECLAW_APP_PATH=none`) DataLayer/RuntimeInstaller.swift:353; palette `upgrade` | PRESENT | Only the latest published release can be chosen (no arbitrary `--version`). Banner button runs without a confirm. |
| 57 | Rollback: `defenseclaw rollback [--yes]` via raw command line; preview "Rollback command. Restores the previous release's binaries and restarts the gateway." (command_line.py:191, command_preview.py:231; commands/cmd_upgrade.py:72) | none | MISSING | Finding 1a. `~/.defenseclaw/previous/VERSION` exists on this machine (1.0.10). |
| 58 | Gateway `G`: `defenseclaw-gateway start` when down else `restart`, both previewed (app.py:12194); palette `start/stop/restart/gateway status/watchdog start/stop/status` (registry_data.py:196-202); stop summary command_preview.py:250 | `AppState.runGatewayLifecycle` AppState.swift:2118; Gateway menu DefenseClawApp.swift:104; Overview `gatewayControl` Features/OverviewView.swift:285; stop confirm MainWindow.swift:63; palette entries | PRESENT | Start/Restart run without a confirm (TUI previews, Cancel default for restart) - cosmetic; stop text omits the watchdog. Mac adds administrator mode and one auto-start per launch. |
| 59 | Session state `tui-state.json` (services/tui_state.py:40): palette MRU, panel last-seen + counts, theme; always starts on Overview | `@SceneStorage("main.selectedPanel")` MainWindow.swift:25; UserDefaults settings | PARTIAL | No MRU / seen counts. Cosmetic. |
| 60 | 1.0.11->1.0.13 diff, app.py:16770: Overview `sandbox_enabled` now reads `config.sandbox.enabled` (config_version 10) | `AppState.sandboxesWatched` AppState.swift:1198 reads `config.raw["openshell.enabled"]` only | PARTIAL | Finding 7 (STALE). Another engineer is adding `SandboxConfigKeys.swift` in the working tree. |
| 61 | 1.0.11->1.0.13 diff, update_notice.py:90: bad sandbox config shape no longer disables the notice | n/a (Mac never reads `update.check`) | n/a | Covered by Finding 8. |
| 62 | 1.0.11->1.0.13 diff, mode_picker.py: unused `choice_for_hotkey` removed | n/a | PRESENT | No behaviour change. |
| 63 | 1.0.11->1.0.13 diff, commands/cmd_uninstall.py (+208): data-folder removal retries, late-writer report, `cfg.sandbox`; options unchanged | n/a | PRESENT | CLI-internal; no new flags. Open-TUI refusal (`_open_tui_refusal` :4261) predates 1.0.11 and keys on the TUI lock, which the Mac app does not hold. |

## E. Executor

| # | TUI capability | Mac counterpart | Status | Note |
|---|---|---|---|---|
| 70 | Single-flight executor; second command rejected "A command is already running." (`CommandExecutor.run` executor.py:130, `CommandAlreadyRunningError`) | Concurrent runs allowed; exclusivity only for upgrades (`CLIRunner.beginExclusiveOperation`, DataLayer/CLIRunner.swift:538, :988) | PARTIAL | Semantic difference; CLI file locks still serialize writers. Low. |
| 71 | Cancel: close stdin, SIGINT, kill after 0.5 s grace, force 2 s; exit code 130 (executor.py:90) | `CLIRunner.cancel(runID:)` :1479 SIGINT -> 500 ms -> SIGTERM -> 1 s -> SIGKILL on the process group; exit 130 | PRESENT | |
| 72 | Secrets over stdin pipe / env, never argv (`stdin_input`, `env_overrides`, executor.py:130) | `standardInput`, `environment` (CLIRunner.swift:957; `SecretStandardInputTransport` CommandRegistry.swift:41) | PRESENT | Except palette free-form flags (row 28). |
| 73 | Output: fragments capped at 64 KiB per piece (executor.py:27), ANSI stripped for copy | 4 MiB result, 300 000 chars/4 096 lines streamed, 500 entries (`CLIOutputLimits` CLIRunner.swift:319; CommandActivityStore.swift:69-70); `NO_COLOR=1` | PRESENT | |
| 74 | Activity: Cancel, Clear history, Save entry output, Rerun last `!` (with stdin/env), stdin box, Commands/Mutations tabs (`_handle_activity_control` app.py:6445, `_handle_activity_key` :12664, `_save_activity_output_interactive` :6745) | `ActivityView` Features/ActivityView.swift: Run Command :89, Clear Completed :95, Cancel :215, Copy Output :258, Commands/Mutations tabs :19 | PARTIAL | Finding 10: no Rerun; per-entry save only for the last entry (menu); no stdin. |
| 75 | Refusals: managed host for upgrade/rollback (commands/cmd_upgrade.py:44) | `installationMutationsAllowed`, `CLIRunner` exit 77 (CLIRunner.swift:999) | PRESENT | |

## F. New 1.0.12/1.0.13 commands: reachability

| Command | TUI 1.0.13 | Mac | Status |
|---|---|---|---|
| `defenseclaw rollback [--yes]` | raw `:` line only; tailored preview | none | MISSING |
| `defenseclaw config migrate [--dry-run|--ack|--json]` | raw `:` line only; classified read-only (runs without preview) | none | MISSING |
| `defenseclaw guardrail semantic start [--model-dir|--device|--cpu-threads]` | raw `:` line only (foreground until Ctrl+C) | none | MISSING |
| `defenseclaw guardrail list-packs` / `validate-pack <path>` | registry entries (registry_data.py:186-187) | palette ids 164-165 | PRESENT |
| `defenseclaw sandbox stage-images --from DIR` | raw `:` line only | none | MISSING |
| `defenseclaw sandbox backends [--json]` | raw `:` line; Setup panel reads `backends` (panels/setup.py:5359) | none in this cluster | MISSING here (check Sandbox/Setup cluster) |
| `defenseclaw-gateway enterprise owner status|reselect` | NOT reachable (gateway raw commands must be registry-backed) | none | n/a |
| `agent discovery runtime enable --enable-runtime-visibility` | registry alias + typed extra arg only | palette entry has no argument field | MISSING |
