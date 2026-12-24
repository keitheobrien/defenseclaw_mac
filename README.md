# DefenseClaw for macOS

DefenseClawMac is a native SwiftUI companion for the [DefenseClaw runtime](https://github.com/cisco-ai-defense/defenseclaw). Monitor agent activity and findings, manage the gateway, review security policies, and configure the selected runtime from macOS.

![DefenseClawMac Overview with gateway status, enforcement counts, connectors, services, and scanners](images/overview.png)

The menu bar shield shows gateway and alert status while the main window is closed or minimized. Its popover shows active connectors, recent findings, and enforcement counts. **Acknowledge All…** asks for confirmation. Pause, Settings, and Quit are under **More (…)**.

<p align="center">
  <img src="images/menubar-popover.png" width="406" alt="DefenseClaw menu bar popover with gateway status, connector counts, and recent findings">
</p>

## Recent releases

- **1.1.46** adds Emergency Stop controls on supported standalone installations and shows AI Defense Agent Inspect v2 enrollment, inspection health and Splunk AO status on managed Macs. The unified installer includes DefenseClaw **1.0.14**. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.46)
- **1.1.45** checks GitHub’s public releases when the API rate limit is reached or a connection times out. The updater verifies the Mac ZIP against the SHA-256 checksum GitHub publishes for that exact file. Settings shows the available version and waits for you to choose **Install & Restart**. The unified installer includes DefenseClaw **1.0.13**. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.45)
- **1.1.44** aligns the Setup cards within each row, including the longer Sandbox card, while keeping descriptions fully visible as the window resizes. The unified installer includes DefenseClaw **1.0.13**. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.44)
- **1.1.43** shows when Runtime has limited visibility, flags missing credentials and failing exports in Setup, and explains what happens when you change gateway or sandbox settings. Inventory marks incomplete agent counts, and AI Discovery shows the reported Cowork state. The unified installer includes DefenseClaw **1.0.13**. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.43)
- **1.1.42** links the app to the DefenseClaw documentation. Every panel, setup wizard and Settings pane has the standard help button for its own page, the Help menu follows the panel on screen, and problems such as a stopped gateway or sandboxes that are off carry a Learn More link. Activity links each command to its reference, and documentation links in command output and logs are clickable. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.42)
- **1.1.41** aligns the app with runtime 1.0.13 and closes the gaps found in a panel-by-panel comparison with `defenseclaw tui`. It reads the `sandbox.*` configuration layout and sandbox backends from runtime 1.0.12, acknowledges and dismisses exact alerts, keeps Alerts and Audit readable while the gateway is stopped, and adds a typed command line in the palette, runtime rollback, a guarded uninstall, and Run Again in Activity. Plugin Unblock no longer allow-lists the plugin. The unified installer includes runtime **1.0.13**. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.41)
- **1.1.40** adds the sandbox credential vault and rich skill inventory for runtime 1.0.11. Manage host-bound credentials in Sandboxes, inspect skill hashes and plugin provenance in AI Discovery, and configure hashing, opt-in manifest sharing, and vault capture. The unified installer includes runtime **1.0.11**. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.40)
- **1.1.39** fixes upgrades blocked by OpenCode terminal sessions that restart the background server. The reviewed recovery action closes verified terminal clients before stopping the service and reports any remaining blockers by PID. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.39)
- **1.1.38** reorganized the sidebar, added Gateway and Actions menus, standardized detail panes, and improved keyboard navigation, text readability, and accessibility. Setup now groups its searchable wizards into Essentials, Protection, and Integrations. First run guides you through Agents, Protection, and Review. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.38)
- **1.1.37** added Model Routing, usage and pricing, guardrail cascade controls, and Agent Substrate access for runtime 1.0.10. It also added a reviewed recovery action when OpenCode's background service blocks an upgrade. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.37)
- **1.1.36** improved upgrades on Macs where an administrator gateway had left runtime state or connector settings owned by root. [Release notes](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.36)

## Install

Requires **Apple silicon (arm64) and macOS 14 or later**. Download the ZIP or DMG from the [latest release](https://github.com/keitheobrien/defenseclaw_mac/releases/latest). Both packages are signed with Developer ID, use the hardened runtime, and are notarized by Apple with stapled tickets.

| Package | Use when |
| --- | --- |
| **App-only ZIP** | DefenseClaw is already installed or managed separately. This is also the built-in app updater's download. |
| **Unified installer DMG** | Setting up a new Mac. Includes an authenticated DefenseClaw runtime payload for a fresh installation. |

1. Open the DMG or unzip the app, then move **DefenseClawMac.app** to **Applications**.
2. Open the app. If no runtime is installed, choose **Install DefenseClaw Runtime** from the unified build, then follow the Agents, Protection, and Review steps. Runtime installation uses the bundled payload and downloads Python dependencies, plus uv and Python 3.12 when needed.
3. Leave **Start gateway automatically** enabled. After successful setup, the app starts the gateway and checks its health. Results appear in **Activity**.

An existing runtime is preserved. For supported releases, **Upgrade Runtime** runs the selected runtime’s built-in authenticated updater inside the app, shows progress in Activity, and verifies the installed version afterward. Equal or newer installed runtimes remain unchanged; custom, partial, and source/development installations receive guidance instead of being overwritten by the bundled installer. A supported source build can explicitly **Switch to Published Runtime** after confirmation; the authenticated runtime updater changes the active installation while preserving the checkout. Updating the Mac app does not replace the installed runtime.

### Automatic gateway startup

**Start gateway automatically** defaults to on in first-run setup and **Settings → Connection**. Each app launch checks gateway health and starts an offline gateway, including when the app relaunches after an update or restores a minimized window. An already-running gateway stays in place.

Turning the setting off is remembered across launches and updates. Stopping the gateway manually keeps it stopped for the current app session; a new app launch checks again if automatic startup is enabled. Failed or canceled startup appears in Activity and can be retried from Overview. See [automatic startup behavior](docs/GATEWAY_AUTO_START.md) for details.

### Administrator mode

For a compatible runtime that needs machine-wide observation, enable **Run gateway as administrator** in **Settings → Connection** (Overview's Gateway menu opens it). Start, Stop, Restart, and automatic startup then use the signed background helper and macOS administrator authorization. Administrator mode is separate from automatic startup and is off by default.

macOS may require background-service approval. Runtime **agent actions** also require Full Disk Access for `/usr/bin/eslogger`; access granted to a terminal does not transfer to the background gateway. Follow [administrator gateway setup](docs/GATEWAY_ADMINISTRATOR.md) for the approval steps and compatible-runtime requirements.

### Updates

Choose **DefenseClawMac → Check for Updates…** or open **Settings → General** and select **Check Mac App**. Compare **Installed** with **Latest release** or **Available**. Checking for updates leaves the app and runtime running. To apply a newer Mac release, choose **Install & Restart**. The app verifies the app-only ZIP and its publisher before it relaunches.

The app checks on launch and every six hours while monitoring is active. If GitHub limits API requests, the app checks the public release page and requires the exact Mac ZIP and its SHA-256 checksum. A failed lookup retries after 15 minutes. You can also [review the latest Mac release](https://github.com/keitheobrien/defenseclaw_mac/releases/latest) or check again manually.

The DefenseClaw runtime has a separate update control in **Settings → General**. When OpenCode blocks an upgrade, **Stop OpenCode and Upgrade…** asks for confirmation before closing verified OpenCode terminal sessions and stopping the background service. Save your OpenCode work and close its windows first. Any processes still blocking the upgrade are shown by PID. If the runtime installer reports Amp is still running, quit Amp completely before retrying. If an update check is unavailable, check network access to GitHub and retry.

## Build & run

Requires macOS 14+ and Xcode 16+. Open `DefenseClawMac.xcodeproj` in Xcode and Run, or build and launch a local development app with:

```bash
./script/build_and_run.sh --verify
```

The script builds a Debug app and confirms that it remains running after launch. For a compile-only check without a distribution certificate:

```bash
xcodebuild -project DefenseClawMac.xcodeproj -scheme DefenseClawMac \
  -configuration Debug -destination 'generic/platform=macOS' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
```

The app uses the SDK's SQLite3 module and a built-in YAML parser. Generated build output is ignored by Git. Local development builds use ad-hoc signing; administrator gateway mode requires a signed packaged app.

## What it connects to

The selected local DefenseClaw installation supplies monitoring data. The app routes configuration and gateway controls through that installation:

| Source | Path / address |
|---|---|
| Go gateway REST API | `http://127.0.0.1:<gateway.api_port>` (default 18970) |
| Audit DB (read-only) | `~/.defenseclaw/audit.db` |
| Canonical event history | Read-only `audit_events` projections; `gateway.jsonl` fallback for older installations |
| Plain-text logs (tail) | `~/.defenseclaw/gateway.log`, `~/.defenseclaw/watchdog.log` |
| Doctor cache | `~/.defenseclaw/doctor_cache.json` |
| Config | `~/.defenseclaw/config.yaml` + `~/.defenseclaw/.env` |
| CLI (catalogs / actions) | `defenseclaw`, `defenseclaw-gateway` (path override in Settings ▸ Connection) |

Gateway health (`/health`) is unauthenticated. Authenticated API calls use the selected installation's gateway credential. The app watches `config.yaml` and `.env` for changes and resolves rotated credentials without a relaunch. Runtime 1.0.10 separates `DEFENSECLAW_GATEWAY_TOKEN` from the OpenClaw token. [Runtime migration notes](https://github.com/cisco-ai-defense/defenseclaw/releases/tag/1.0.10)

Runtime configuration changes run through `defenseclaw`. Activity shows the reviewed command and result, plus output when appropriate. Vault operations omit all command output, including partial credential hints. Credential entry uses hidden input. Administrator gateway actions use the signed helper.

## Panels

The sidebar starts with Overview and groups the remaining panels by purpose.

- **Monitor** — Alerts, Logs, Audit
- **Protect** — Policies, Sandboxes, Skills, MCP Servers, Plugins, Tools
- **Discover** — Inventory, AI Discovery, Runtime Sensors, Registries
- **System** — Setup, Model Routing, Agent Substrate, Activity

Use ⌘1–⌘9 and ⌘0 for the first ten panels in sidebar order, or use the **Go** menu to reach any panel. ⌘R refreshes and ⌘F searches. Open the command palette with ⌘⇧P or cycle the connector filter with ⌘⇧M. Use ⌘⇧C to copy output and ⌘⇧E to export it where available.

Alerts, Audit, Logs, and other list panels show the selected entry in a shared detail layout. Use the column header menu in Alerts and Audit to show, hide, or reorder columns.

### Overview

Overview brings gateway health, enforcement, and connector status into one dashboard. Expand Activity, Health Checks and Discovered Agents, Configuration, or Observability for more detail.

- **Status header** — the menu bar shield's state in words, with the gateway Start / Restart / Stop control (also in the Gateway menu).
- **What Needs Attention** — the runtime's notice rules (gateway offline, guardrail unconfigured, missing API keys, connector drift, silent LLM bypass, doctor findings, and more), each with a one-click remedy where one exists.
- **Services** — all nine subsystems (Gateway, Agent, Watchdog, Guardrail, API, Sinks, Telemetry, AI Discovery, Sandbox) with state and per-service detail.
- **Scanners**, **Enforcement** tiles (Hook Calls / Blocks / Findings / Guardrail), **Configuration**, **Connectors**, **Observability Destinations · Runtime** (loaded OTel exporters and audit sinks with delivery stats), **Doctor** (hydrated from the on-disk cache with staleness and live-health reconciliation), and **Discovered AI Agents**.

Select a connector (the roster chip, a Connectors-table row, or ⌘⇧M) and the Configuration, Enforcement, and Scanners boxes rescope to that connector — including per-connector AIBOM coverage.

### Policies, sandboxes, and inventory

**Policies** exposes posture, opt-in packs, chains, rule families, named policies, rule packs, and sandbox packs. Active-policy thresholds apply across tool calls, prompts, completions, and LLM traffic; edits to inactive policies remain saved until activation. Overview separates base configuration from the gateway’s applied policy identity and account profile.

**Sandboxes** shows status, instances, approval requests, and activity, with reviewed actions for approval, unblock, stop, undo, and workspace review. Unavailable or stale state is visible and cannot authorize changes.

Select a sandbox to inspect its health, OpenShell effective and base policies, DefenseClaw setting sources and organization constraints, and policy revision history. The Network tab connects observed destinations with policy permissions. Activity & Logs combines DefenseClaw events with bounded OpenShell logs, with search, source/severity/decision/time filters, pause/resume, and redacted diagnostic export. Inspection is read-only; unavailable data and retained snapshots are labeled explicitly.

### Credential vault and skill inventory

With runtime **1.0.11 or later**, **Sandboxes → Vault (Preview)** lists credential names, allowed hosts, capture status, usage, and storage protection. Add, replace, bind, rename, confirm captured credentials, or remove entries. Values use masked input and travel through stdin; Activity retains command status without credential output. Start a sandbox with `--vault NAME` to give its agent a placeholder bound to the selected host.

**AI Discovery → Skills** shows individual skill folders and plugin skills, including content SHA-256, read status, scope, home-relative location, version, author, plugin provenance, and discovery state. Search across products and metadata; select a row for details. Incomplete inventory is labeled, missing fields remain unknown, and manifest claims are marked unverified. Existing **Skills** catalog actions remain available separately. Advanced runtime settings include skill hashing, opt-in manifest sharing, and vault auto-capture. [Runtime 1.0.11 integration verification](docs/RUNTIME_1.0.11_FEATURE_VERIFICATION_2026-12-01.md)

The screenshots below use disposable demonstration data.

![Sandbox vault with host bindings, capture status, usage, and storage protection](images/runtime-1.0.11/vault-after.png)

![Discovered skills with content hashes, scope, plugin provenance, and incomplete-inventory warnings](images/runtime-1.0.11/skills-after.png)

### Connector inventory

**Inventory** combines per-connector assets with IDE extensions and stable agent identities. IDE inventory includes enablement, AI classification, user, scope, and remote location; observed agents include session counts and first/last-seen details. AI Discovery also separates discovered products from local models.

### Runtime Sensors

**Runtime Sensors** shows coverage for inference heartbeat, shadow egress, and agent actions, along with process and connection counts and reported findings. Use **Enable Runtime** when discovery monitoring is disabled and the selected runtime supports setup. **Permissions** shows required host access when coverage is partial or degraded.

**No findings** means nothing met the reporting floor in the returned snapshot. It is not a list of every observed process or connection. Check the coverage indicators as well: missing or stale coverage must not be treated as a clean result. **Refresh** reads the latest snapshot; **Poll now** requests a new scan when the runtime supports it.

### Model Routing and Agent Substrate

With runtime **1.0.10 or later**, **Model Routing** shows routing status, configured models, rules, and budgets. Review and apply changes to model aliases, defaults, rules, budgets, conversation context, and usage recording. The **Usage** and **Prices** tabs show token counts, reported costs, and price tables. Missing prices appear as unknown cost.

**Agent Substrate** shows agents in an existing cluster and exposes cluster diagnostics, usage, and approvals. The app provides commands for sign-in and interactive agent sessions in Terminal. Cluster deployment uses the runtime's Helm chart. [Runtime feature coverage](docs/RUNTIME_1.0.10_FEATURE_VERIFICATION_2026-11-24.md)

### Setup

Search the **Essentials**, **Protection**, and **Integrations** groups for connector and credential setup, guardrails and scanners, sandboxes, Cisco AI Defense, observability, registries, and other integrations. Wizards fill in current settings where available and show the proposed command for review before running it.

**Guardrail Cascade & Runtime Controls** adds cascade explanation and alignment settings, advanced runtime configuration, OpenClaw hook preflight, ACP refresh, and Cowork setup on runtime 1.0.10 or later.

**Config editor** — a typed, sectioned editor whose catalog comes from the installed runtime. A built-in catalog is the offline fallback. Uncatalogued keys remain read-only until the runtime exposes a supported writer. Edits are diff-reviewed with secrets masked and saved through the runtime's own config writer; a gateway restart is queued only when a changed key is one the gateway reads once at start (`config_writer.restart_required`; always on Secure Client hosts), so saves of hot-reloaded keys offer plain Save. An open draft survives changes to config.yaml, and keys another writer changed are marked in Review.

Use **Settings → General** to control Dock icon visibility and whether closing the window hides the app. Notification settings control native alerts for new high and critical findings.

## Runtime compatibility

See [DefenseClaw 1.0.14 support and verification](docs/RUNTIME_1.0.14_FEATURE_VERIFICATION_2026-12-23.md). Overview shows Emergency Stop on supported standalone installations. Setup identifies the AI Defense API selected by the gateway. Agent Inspect v2 requires a generation 2 Secure Client enrollment. Per-user API keys continue to use Chat Inspect v1 with a regional HTTPS origin. On managed installations, check Overview for reported inspection health and Splunk AO delivery status.

The app targets DefenseClaw's schema 9 and reads the schema 10 sandbox layout that runtime 1.0.12 introduced; it uses capabilities reported by the selected runtime. The verification reports cover tested runtime features, native UI behavior, and the scope of external integration testing. [Runtime 1.0.13 UX review and verification](docs/RUNTIME_1.0.13_UX_2026-12-16.md) · [Runtime 1.0.13 alignment and TUI capability audit](docs/RUNTIME_1.0.13_TUI_AUDIT_2026-12-12.md) · [Runtime 1.0.11 vault and skill inventory](docs/RUNTIME_1.0.11_FEATURE_VERIFICATION_2026-12-01.md) · [Runtime 1.0.10 feature matrix](docs/RUNTIME_1.0.10_FEATURE_VERIFICATION_2026-11-24.md) · [macOS interface verification](docs/UX_REDESIGN_VERIFICATION_2026-11-25.md)

- **Enforcement counts** — Hook Calls and Blocks use audit history. Findings use the audit alert queue; legacy installations also group file-backed scan blocks. Canonical findings are not counted again as legacy scan blocks. Per-connector totals can fall back to all-time aggregates.
- **Alerts** — the runtime’s canonical alert queue, including compatibility events, hook decisions, and user/agent/session attribution, with legacy scan/egress compatibility. Acknowledgement runs through the selected runtime's CLI; the runtime owns persistence. Stream-only entries can be hidden locally.
- **Logs** — Gateway and Watchdog read plain log files; Verdicts and Otel use bounded canonical audit-database projections, with legacy fallback for older schemas. Unavailable history is explicitly marked stale. Sensitive fields remain redacted; there is no RAW/redaction-off switch.
- **Runtime** — coverage planes, findings, provider attribution and inventory correlation from the Runtime API. Missing coverage is not a clean-host result. Unsupported gateways show upgrade guidance; CLI commands are exposed only when the selected runtime reports support.
- **Session-scoped** scans and alerts, silent-bypass counting, doctor cache staleness, connector-filter propagation, and the shared latest-500 / oldest-200 windowing all mirror the runtime.

## Known notes

- The legacy proxy routes `GET /skills`, `/mcps`, `/plugins` and `GET /tools/catalog` return **HTTP 404** on runtime 1.0.x (502 on 0.8.x without an OpenClaw agent); catalog panels read `defenseclaw <resource> list --json` instead. AI Discovery and other authenticated endpoints (`/api/v1/ai-usage`) require a valid gateway token — a stale token surfaces only there since `/health` is unauthenticated, and the app re-resolves it automatically when `config.yaml` / `.env` change.
- If you run a window manager with ⌘-number shortcuts (e.g. Magnet), those keys may never reach the app; use the sidebar or the Go menu instead.
- The Sandbox setup wizard checks dependencies with `sandbox doctor`. On macOS with runtime 1.0.10, use the Docker driver and enable host networking as described in the runtime requirements. [Sandbox limitations and requirements](https://github.com/cisco-ai-defense/defenseclaw/releases/tag/1.0.10#limits-worth-knowing)
