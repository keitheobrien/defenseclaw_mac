# Setup cluster audit — DefenseClawMac vs `defenseclaw tui` 1.0.13

Read-only audit. Mac base: `acabf4d` (app 1.1.40). Spec: runtime 1.0.13 source
(`dc-1.0.13/cli/defenseclaw/...`) + installed CLI `--help` (1.0.13).
TUI paths are relative to `cli/defenseclaw/`; Mac paths to `DefenseClawMac/`.
Mac line numbers are for the committed base unless marked (wt) = working tree.

**Concurrent edits:** during the audit another engineer's uncommitted changes
appeared in the working tree (`SandboxConfigKeys.swift`, `SandboxConfigDocument.swift`,
`ConfigEditorDefinitions.swift`, `DynamicConfigCatalog.swift`, `SetupDefinitions.swift`,
`SetupView.swift`, `Runtime1010Features.swift`, `AppState.swift`, `SandboxModels.swift`).
Rows marked **IN-FLIGHT** were stale at the base commit and had a fix visible in the
working tree when last checked; they still need review/commit.

Status: PRESENT / PARTIAL / MISSING / WRONG / N-A (not a TUI capability).

## A. Wizards (TUI `SetupWizard`, tui/panels/setup.py:139; groups tui/panels/setup_catalog.py:50)

| # | TUI wizard / capability | TUI symbol (file:line) → exact argv | Mac symbol (file:line) | Status | Note |
|---|---|---|---|---|---|
| 0 | Connector Setup — setup one | `connector_setup_wizard_fields` setup.py:6283, `_build_connector_setup_args` :7817 → `setup <alias> --yes --mode M [--no-restart] [--scanner-mode S \| --replace --workspace D --with-local-stack]` | `TUIWizards.connector` Features/SetupDefinitions.swift:121, `connectorCommands` :173 | PRESENT | argv identical; flags verified in `setup codex/openclaw --help` |
| 0 | — Scanner Mode seed (proxy connectors) | seeded from `guardrail.scanner_mode` (setup.py:6319) | field `scanner-mode` static `defaultValue: "local"` (:150); no liveDefaults | WRONG | untouched Run on openclaw/zeptoclaw sends `--scanner-mode local` whatever is configured |
| 0 | — Guardrail Mode seed | effective per-connector mode | `WizardSheet.seedConnectorGuardrailMode` Features/SetupView.swift:366 | PRESENT | |
| 0 | — batch | `setup --yes --connector … [--detected] [--all] --mode M [--no-restart]` | `connectorCommands` | PRESENT | |
| 0 | — remove | `setup remove <c> --yes [--no-restart] [--force]` | `connectorCommands` | PRESENT | |
| 0 | — cowork goal | `setup cowork --yes` (setup.py:7820) | `Runtime1010Features.guardrail` id `cowork` DataLayer/Runtime1010Features.swift:189 | PRESENT (elsewhere) | not in the Connector wizard |
| 0 | — goal menu (add / proxy-stack / bulk / rerun / remove / cowork) | `_connector_setup_goals` setup.py:3659 | — | PARTIAL | Mac has one flat form (all wizards); goal menus are not ported |
| 1 | Credentials — list / check / set | `_build_credentials_args` setup.py:7872 → `keys list`, `keys check`, `keys set ENV --value-stdin` | `TUIWizards.credentials` :230, `credentialCommands` :1107 (+`SecretStandardInputTransport`) | PRESENT | Mac lists with `--json` (raw JSON in output) |
| 1 | — remove | `keys remove ENV --yes` | CommandRegistry id 158 only | PARTIAL | not in the wizard |
| 1 | — fill-missing | `keys fill-missing --yes` | CommandRegistry id 159 only | PARTIAL | not in the wizard |
| 1 | — task-list keys `s` (set selected), `f`, `r` + credential snapshot | `SetupPanelModel.credential_action` setup.py:981 | — | MISSING | no credential table in Setup |
| 2 | LLM — core | `_llm_wizard_fields_for` setup.py:6773, `_build_llm_args` :6929 → `setup llm --non-interactive --role R --provider P --model M --api-key-env E --base-url U --timeout T --max-retries N` | `TUIWizards.llm` :303, `llmCommands` :1117 | PRESENT | key via `keys set` stdin instead of `DEFENSECLAW_SETUP_LLM_API_KEY` |
| 2 | — Instance Name `--instance-name` | setup.py:6815 | — | MISSING | |
| 2 | — Bedrock IAM/profile: `--bedrock-access-key-env --bedrock-secret-key-env --bedrock-session-token-env --bedrock-profile-name --bedrock-inference-profile --bedrock-deployment` | setup.py:6844-6852 | only `--bedrock-region`, `--bedrock-auth-mode` | PARTIAL | |
| 2 | — Vertex AI: `--vertex-project-id --vertex-region --vertex-auth-mode --vertex-service-account-json-env` | setup.py:6857-6863 | — | MISSING | provider `vertex_ai` selectable but unconfigurable |
| 2 | — Azure: `--azure-endpoint --azure-api-version --azure-auth-mode --azure-deployment-alias` | setup.py:6867-6874 | — | MISSING | |
| 2 | — TLS: `--tls-ca-cert-file`, `--insecure-skip-verify` | setup.py:6882-6896 | — | MISSING | |
| 2 | — `--inherit-from`, `--ping/--no-ping` | setup.py:6899, :6908 | — | MISSING | "Test my LLM connection" goal |
| 2 | — model picker | `picker="llm"`, screens/model_picker.py | free text | PARTIAL | |
| 3 | Local OTel | `_build_local_observability_args` setup.py:7903 | `localObservability` :347, `localObservabilityCommands` :1206 | PRESENT | `--follow` intentionally omitted |
| 4 | Token Rotation | `_build_token_rotation_args` setup.py:4934 → `setup rotate-token --yes [--connector C]` | `tokenRotation` :456, `tokenRotationCommands` :1331 | PRESENT | |
| 5 | Custom Providers | `_custom_providers_fields_for` setup.py:2474, `_build_custom_provider_args` :7942 | `customProviders` :465, `providerCommands` :1338 | PRESENT | all flags present |
| 6 | Skill Scanner | `wizard_form_defs` setup.py:3163 → `setup skill-scanner --non-interactive` + changed flags | `skillScanner` :603, `genericArguments` :1883 | PRESENT | |
| 7 | MCP Scanner | setup.py:3230 → `setup mcp-scanner --non-interactive` + changed flags | `mcpScanner` :669 | PRESENT | Mac adds `--llm-base-url` (valid flag) |
| 8 | Gateway — fields/flags | setup.py:3264 → untouched `setup gateway --non-interactive` | `gateway` :696, `gatewayCommands` :1154 | WRONG | see next row |
| 8 | — host/port seed + emit-only-on-change | seeded from loaded Config (`_cfg_str/_cfg_port`), unchanged field emits no flag | static defaults `localhost`/`9090`/`9099` (:711-713), liveDefaults read raw YAML only, flags always emitted | WRONG | untouched Run emits `--host localhost --port 9090 --api-port 9099` when config.yaml omits the keys (true on the audited machine; runtime defaults 127.0.0.1/18789/18970) |
| 8 | — token | `--token` → env `DEFENSECLAW_SETUP_GATEWAY_TOKEN` (`WIZARD_SECRET_ENV` setup.py:6167) | `keys set OPENCLAW_GATEWAY_TOKEN` (stdin) | PRESENT | equivalent (cmd_setup.py:5451) |
| 9 | Guardrail — scope (selected-connector / global-all-active) | `_guardrail_wizard_fields_for` setup.py:6964, `_build_guardrail_setup_args` :5095 (`_GUARDRAIL_CONNECTOR_SETUP_FLAGS` :5081) | `guardrail` :723 — no scope; connector always required and always sent | WRONG | global flags (`--scanner-mode`, `--detection-strategy`) ride along with `--connector`; cannot make a global (all active) change |
| 9 | — Mode / Rule Pack / Block Message seeded with the connector's effective value | `_effective_guardrail_value` setup.py:8027 | `guardrailLiveDefaults` :741 reads global `guardrail.mode` / `guardrail.rule_pack`; static fallbacks always emitted | WRONG | untouched Run writes `guardrail.connectors.<c>.mode/rule_pack` (cmd_setup.py:8102, :7396) from the global/static value; custom pack reset to `default` |
| 9 | — Strategy emit-only-on-change | setup.py:7003-7020 | `--detection-strategy=regex_only` always sent when key absent | WRONG | |
| 9 | — Proxy Port `--port` | setup.py:7163 | — | MISSING | |
| 9 | — LLM Judge group (provider, model picker, `--judge-api-key-env`, `--judge-api-base`, `--llm-role`, `--inherit-from`, Bedrock/Vertex/Azure/TLS `--judge-*`) | setup.py:7196-7330 | only free-text `judge-model` | PARTIAL | |
| 9 | — Cisco AI Defense (`--cisco-endpoint --cisco-api-key-env --cisco-timeout-ms`) | setup.py:7338-7352 | separate Mac wizard `aiDefense` :250 | PRESENT (elsewhere) | |
| 9 | — Human Approval `--human-approval/--no-human-approval`, `--hilt-min-severity` | setup.py:7357-7361 | Guardrail Actions `hilt` only | PARTIAL | |
| 9 | — Restart After `--restart/--no-restart` | setup.py:7367 | — | MISSING | |
| 9 | — Disable (`guardrail disable --yes [--connector C]`) | setup.py:5110 | Guardrail Actions `disable` | PRESENT (elsewhere) | |
| 9 | — focused mode switch `setup codex\|claude-code --yes --mode M` | `_connector_guardrail_mode_args` setup.py:5880 | Connector wizard | PRESENT (elsewhere) | |
| 10 | Splunk — o11y / local-docker / enterprise | `splunk_wizard_fields` setup.py:7406; generic builder :5935 | `splunk` :776, `splunkCommands` :1453 | PARTIAL | core argv matches |
| 10 | — `--app-name --index --source --sourcetype --show-credentials --disable`, Mode `custom`, "Apply Dashboards After" follow-up (`splunk_wizard_follow_up_intents` :7460) | setup.py:7440-7452 | — | MISSING | |
| 11 | Observability add/list/enable/disable/remove | `observability_wizard_fields` setup.py:7478, `_build_observability_args` :4954 | `observability` :823, `observabilityCommands` :1469 | PRESENT | Mac adds `test`; all 11 presets |
| 12 | Webhooks | `webhook_wizard_fields` setup.py:7640, `_build_webhook_args` :4997 | `webhooks` :875, `webhookCommands` :1607 | PRESENT | Mac adds show/test |
| 13 | Sandbox — setup argv | `_build_sandbox_args` setup.py:5836 → `sandbox setup [--install-openshell] --non-interactive --harness … [--no-mounts] [--upstream-telemetry] --wrappers\|--no-wrappers [--skip-images]` | `sandbox` :908, `sandboxCommands` :953 | PARTIAL | Mac always `--skip-images` then `sandbox image build …` + `sandbox doctor` (intentional) |
| 13 | — harness list (10: claudecode, codex, amp, antigravity, copilot, cursor, devin, hermes, kiro, opencode; admin `allowed_harnesses` filter) | `SANDBOX_HARNESS_SPECS` tui/services/sandbox_state.py:321, setup.py:5613 | only `harness-claudecode`, `harness-codex` | PARTIAL | 8 harnesses not selectable |
| 13 | — **Backends** section (new 1.0.13) | `sandbox_backend_lines` setup.py:5355, section :5720, `probe_sandbox_machine` tui/sandbox_panel.py:358 (`sandbox backends --json`) | — | MISSING | STALE-FOR-1.0.13 |
| 13 | — Compute Driver section + hint (changed 1.0.13) | setup.py:5755 (`_MICROVM_STARTS_ON_MAC_MIN` :5393) | wizard `blurb` :910 says MicroVMs / project copy | WRONG | text contradicts what `--non-interactive` does on a Mac (docker driver) |
| 13 | — This machine (doctor summary), Install OpenShell pre-check | `sandbox_machine_check` setup.py:5411 | `sandboxMachineCheck` :584, `WizardSheet.checkSandboxMachine` SetupView.swift:301 | PARTIAL | one-line note; `openshell_attention`/unmanaged/driver/Docker/Landlock lines not shown |
| 13 | — Credentials summary | `_sandbox_credential_summary` setup.py:5246 | — | MISSING | read-only info |
| 13 | — Mount Project Folder `--no-mounts` | setup.py:5774 | — | MISSING | |
| 13 | — `sandbox.harnesses` seed | setup.py:5612 (`sandbox.harnesses`) | `sandboxLiveDefaults` :979 read `openshell.harnesses` | IN-FLIGHT | (wt) now `raw.sandboxValue("sandbox.harnesses")` |
| 13 | — new CLI flags `--backend`, `--install`, `--discard-recovery` | `sandbox setup --help` | — | N-A | not in the TUI wizard; `--install-openshell` still accepted |
| 14 | Registries | `registry_wizard_fields` setup.py:7738, follow-ups :7771 | `registries` :990, `registryCommands` :1689 | PRESENT | Mac: `registry sync ID [--no-scan]`; TUI: `registry sync ID` then `skill scan --registry ID` |
| 15 | Notifications Routing | `notifications_routing_intents` setup.py:4902 | `notificationsRouting` :1009, `notificationCommands` :1717 | PARTIAL | argv matches; Mac shows unchanged/on/off, not the current state |
| 16 | AI Discovery | `ai_discovery_wizard_fields` setup.py:4563, `_build_ai_discovery_args` :4726 | `aiDiscovery` :1024, `aiDiscoveryCommands` :1731 | PARTIAL | missing `--lookup-model-provenance-online/--no-…` (in the config editor only) |
| 17 | Splunk Dashboards | `_build_splunk_dashboards_args` setup.py:4835 | `splunkDashboards` :1049, `splunkDashboardCommands` :1812 | PRESENT | token via `SFX_AUTH_TOKEN` env |
| 18 | Trusted Paths | `_build_trusted_paths_args` setup.py:4941 | `trustedPaths` :1067, `trustedPathCommands` :1823 | PRESENT | |
| 19 | Guardrail Actions | `_build_guardrail_actions_args` setup.py:5043 | `guardrailActions` :1085, `guardrailActionCommands` :1835 | PRESENT | scope expressed as connector `all` |
| 20 | Redaction (21 non-interactive actions) | `_build_redaction_args` setup.py:3063 | `RedactionCommandOptions.buildArguments` DataLayer/RedactionCommands.swift:142, Features/RedactionPolicyView.swift | PRESENT | `interactive` (terminal) not offered |
| 21 | ACP Guard | `_build_acp_args` setup.py:5856 | `acpGuard` :80, `acpCommands` :96 | PRESENT | |
| 22 | Semantic routing | `_build_routing_args` setup.py:2306 → `routing setup --yes --classifier C [--model A=P/M]` | `Runtime1010Features.routing` id `routing-setup` Runtime1010Features.swift:138 | PRESENT (elsewhere) | Routing panel, not a Setup tile |
| — | Required-field validation | `missing_required_fields` setup.py:6069 | per-wizard `validation` closures | PRESENT | |
| — | Secret transport (env/stdin, masked preview) | `WIZARD_SECRET_ENV` setup.py:6167, `mask_wizard_secret_values` :6209 | `secretInputField` / `secretEnvironment`, `SetupSecretTransportPolicy` | PRESENT | |
| — | Command preview before run | screens/command_preview.py | `WizardSheet.reviewBody` | PRESENT | `--value-stdin` is appended at run time and not shown in the review |

## B. Setup centre (tui/panels/setup_center.py, setup_catalog.py)

| Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|
| Task groups | `WIZARD_GROUPS` setup_catalog.py:50 (Get protected / Guardrail & scanning / Alerts & telemetry / Gateway & advanced) | `SetupView.groupOrder` SetupView.swift:114 (Essentials / Protection / Integrations) | PRESENT | different grouping, all wizards reachable |
| Status column (✓ ! ○ – + text per task) | `task_status` setup_catalog.py:480, `status_cell` setup_center.py:94 | `SetupView.wizardTile` SetupView.swift:143 (icon, title, blurb) | MISSING | incl. 1.0.13 `sandbox.enabled`/`sandbox.profile` text |
| Group attention marker / header counts | `task_nav` setup_center.py:143, `header_counts` :114 | — | MISSING | |
| Task detail (`i`): what it does, how, command, current state, problems + fix command | `setup_detail_pairs` setup_catalog.py:593, `task_detail` setup_center.py:258, `wizard_state_summary` setup.py:4508 | blurb only | PARTIAL | |
| Readiness checks (11) with fix intents | `build_readiness_checks` services/setup_state.py:327, `task_problems` setup_catalog.py:245 | — (Overview has partial health rows) | MISSING | in Setup |
| Run status badge per task (`running 12s…`, done, failed) | `_formatted_wizard_status` setup.py:837 | progress inside the sheet | PARTIAL | |
| Unavailable-on-this-OS tasks | `wizard_available` setup.py:872 | n/a on macOS | N-A | |
| Search tasks | — | `.searchable` | PRESENT (Mac extra) | |

## C. Config editor

| Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|
| Section catalog (28 sections, 371 fields at 1.0.13) | `build_setup_sections` setup.py:1792 | `DynamicConfigCatalog.load` DataLayer/DynamicConfigCatalog.swift:66 (venv dump) | PRESENT | dump verified against installed 1.0.13 |
| 1.0.11→1.0.13 catalog delta | only `OpenShell Sandboxes`: 41 keys renamed `openshell.*` → `sandbox.*` / `sandbox.openshell.*`; no fields added or removed | picked up automatically by the dump | PRESENT | |
| Sandbox key validation (0-port, int ≥0, max_mb cap, port lists, cpu, memory, harnesses, undo dirs) | `_validate_openshell_field` services/setup_state.py:1260 (now gated on `sandbox.`) | base: only `openshell.ingress_port/egress_port` + `hasPrefix("openshell.")` ConfigEditorDefinitions.swift:171-175 | IN-FLIGHT | (wt) `ConfigFieldValidation.validateSandboxField` + `SandboxConfigKeys.canonical` |
| "Other (uncatalogued)" vs v9 `openshell:` block | n/a (Mac-only section) | base: raw path compared verbatim `DynamicConfigCatalog.uncataloguedSection` :123 | IN-FLIGHT | (wt) compares canonical v10 spelling |
| Offline fallback catalog keys | — | base: `openShellSection` keys `openshell.*`, has retired `openshell.middleware.enabled`, lacks Trusted CA Bundle | IN-FLIGHT | base + 1.0.13: `apply_config_field("openshell.x")` sets an unmodelled attribute and `save()` drops it silently (verified in memory) |
| Offline fallback: other gaps vs 1.0.13 | sections Routing, Tokenomics, Admission Defaults/Skill/MCP/Plugin; fields `guardrail.block_at`, `guardrail.alert_at`, `decision_model.protocol`, `decision_model.block_risk_score`, `ai_discovery.lookup_model_provenance_online` | absent; has `decision_model.on_confident_block`, `scanners.*.binary` not in 1.0.13 | PARTIAL | fallback only |
| Admin-locked / read-only rows | `_openshell_section` setup.py:8786, `_lock_unmodeled_fields` :2078 (kind `header`, reason in `hint`) | dynamic rows arrive as headers; `ConfigEditorView.fieldRow` SetupView.swift:916 shows label+value, never `hint` | PARTIAL | lock reason invisible |
| Tri-state / inherit choices | options `inherit,true,false`; `_apply_openshell_field` | passed through unchanged | PRESENT | |
| Restart queuing | `restart_required` config_writer.py:274 (`RESTART_KEYS` :105), `save_label` screens/config_diff.py:63; TUI uses the save result's `restart_required` | base `ConfigRestartPolicy.restartKeys` had whole `routing`, lacked `enterprise.sandbox`, `sandbox.backend`, `sandbox.box`, `enterprise.cowork_vm_sensor`, `fleet.auto_register`, `fleet.verdict_cache_size` | IN-FLIGHT | (wt) list updated; still a hand copy |
| Float fields | `_FLOAT_FIELD_KEYS` services/setup_state.py:1628 (5 keys) | 3 keys (no `routing.min_confidence`, `decision_model.block_risk_score`) ConfigEditorDefinitions.swift `ConfigFieldValidation.validate` | PARTIAL | |
| "secret-like value will be saved inline" warning | setup_state.py:652 | — | MISSING | cosmetic |
| Diff review, secret masking | `config_diff` setup_state.py:657, screens/config_diff.py | `ConfigDiffSheet` SetupView.swift:1184 | PRESENT | |
| Draft rebase on disk change | `_rebase_config_draft` setup.py:710 | `ConfigDraftRebase.rebase` | PRESENT | |
| Save path | `_save_setup_config` tui/app.py:13506: `check_saveable()`, `save(actor="tui:<user>", reason=…)`, then `record_config_save` (services/config_audit.py:29) | `ConfigEditorView.applyScript` SetupView.swift:1101: `apply_config_field` + `cfg.save()` | PARTIAL | no actor/reason, no `config-update` audit event |
| Restart now / clear queue | `G` / `C` (tui/app.py:13259) | "Restart Gateway Now" / "Dismiss" | PRESENT | |
| Section list by group (`g`), field finder (`/`) | screens/setup_picker.py, `section_picker_rows` setup_catalog.py:717 | flat section list + search field | PARTIAL | no group headings / per-section change+error counts |
| List editors (`E`): Observability destinations, Webhooks, Trusted Paths | screens/setup_resource_editor.py, trusted_paths_editor.py, tui/app.py:13756 | read-only rows; wizards need the name typed | PARTIAL | |
| Observability section status row | `build_setup_sections(cfg, observability_status=…)` | dump passes `cfg` only | PARTIAL | cosmetic |
| Clear an inline secret (`ctrl+u`) | tui/app.py:13475 | password field: empty == unchanged | PARTIAL | |
| New 1.0.12/1.0.13 keys (`guardrail.profile_selection`, `guardrail.profiles.<p>.priority/machine_overlay`, `guardrail.detection_strategy_tool_result`, `guardrail.semantic_tool_result_threshold`, `ai_discovery.runtime.enable_file_drop_detection/file_drop_roots`, `sandbox.backend`, `enterprise.owner_selection`) | in `config.py` only; **not** in `build_setup_sections` nor any wizard at 1.0.13 | read-only in "Other (uncatalogued)" when present; not in `Runtime1010Features.configuration` list | N-A | no TUI capability to match |
| `sandbox.vault.auto_capture` via `config set` | CLI: v10 file refuses `openshell.vault.auto_capture` (config_writer.py:1302) | base `Runtime1010Features.configuration` listed `openshell.vault.auto_capture` | IN-FLIGHT | (wt) `configKey(_:runtimeVersion:)` |
| `sandbox.enabled` poll gate | — | base `AppState.sandboxesWatched` read `openshell.enabled` | IN-FLIGHT | |

## D. First run (tui/panels/first_run.py vs Features/FirstRunView.swift)

| Capability | TUI | Mac | Status | Note |
|---|---|---|---|---|
| `init --non-interactive --yes --json-summary --connector C --profile P --scanner-mode S --with-judge\|--no-judge [--fail-mode …] [--human-approval\|--no-human-approval] [--hilt-min-severity …] --start-gateway\|--no-start-gateway --verify\|--no-verify` | `FirstRunPanelModel.args` first_run.py:107 | `ConnectorOnboarding.initializationPlan` DataLayer/ConnectorOnboarding.swift:91 | PRESENT | Mac adds `--observe-all` / `--action-connectors` and per-connector follow-ups |
| Fail mode `policy` default, action-profile-only HITL | first_run.py:49, :119 | same | PRESENT | |
| Connector choices incl. `zeptoclaw`, `openclaw` | `CONNECTOR_CHOICES` first_run.py:24 | `ConnectorDiscoverySelection.onboardingConnectors` FirstRunView.swift:22 (hook connectors only); fallback maps a proxy to `codex` | PARTIAL | proxy connectors only via Setup → Connector afterwards |
| Pre-TUI "run `defenseclaw init`?" prompt | `decide_first_run_prompt` first_run.py:226 | n/a (GUI) | N-A | |

## E. 1.0.11..1.0.13 diff of cluster files

| File | Change | Mac | Status |
|---|---|---|---|
| tui/panels/setup.py | key rename to `sandbox.*`; `SandboxMachineCheck.backends` + `sandbox_backend_lines`; "Backends" section; Compute Driver hint | see A13, C | IN-FLIGHT (keys) / MISSING (Backends) / WRONG (driver text) |
| tui/panels/setup_catalog.py | `task_status` reads `sandbox.enabled`, `sandbox.profile` | no Status column | MISSING (B) |
| tui/services/setup_state.py | `SPECIAL_WRITER_PREFIXES`, `_OPENSHELL_*_KEYS`, validation gate → `sandbox.` | see C | IN-FLIGHT |
| tui/app.py | overview reads `config.sandbox.enabled` | other cluster | — |
| tui/screens/mode_picker.py | removed unused `choice_for_hotkey` | — | N-A |
| commands/cmd_setup.py | `setup hermes --profile NAME[=MODE]` / `--no-profiles` (Preview); OpenCode 2.2 text | not in TUI wizard | N-A |
| commands/cmd_guardrail.py | `guardrail semantic start [--model-dir --device --cpu-threads]` (foreground); gateway-owned rules cannot be disabled | not in TUI setup | N-A |
| commands/cmd_agent.py | `agent discovery runtime enable --enable-runtime-visibility/--no-…` (Plane D) | not in the TUI AI Discovery wizard | N-A (AI runtime cluster) |
| commands/cmd_config.py | `config migrate` → config_version 10; `config get guardrail.profile_selection`, `enterprise.kernel` | no wizard | N-A |
| commands/cmd_routing.py | `routing pricing list` alias; long-context tier kept on `pricing set` | routing cluster | — |
| commands/cmd_observability.py | `observability dashboards export OUTPUT` | no TUI wizard | N-A |
| commands/cmd_keys.py | refuses a mismatched sandbox block | — | N-A |
| commands/cmd_sandbox.py | `sandbox backends`; `setup --backend/--install/--discard-recovery`; `stage-images` | A13 | see A13 |
| config_writer.py | `RESTART_KEYS` +`enterprise.sandbox`, `sandbox.backend`, `sandbox.box`, `fleet.auto_register`, `fleet.verdict_cache_size`; `_sandbox_change` key translation | C | IN-FLIGHT |
| sandbox_keys.py (new) | v9↔v10 key table | `SandboxConfigKeys` (wt, untracked) | IN-FLIGHT |
