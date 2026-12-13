# Runtime documentation links — where the app can point to the docs

Analysis of DefenseClawMac 1.1.41 (`163ce9e`) against the DefenseClaw
documentation site, <https://cisco-ai-defense.github.io/defenseclaw/docs/>, as
published on 13 December 2026.

**Implemented** on branch `kobrien/docs-help-links`. The registry in
`DefenseClawMac/DataLayer/DocsLinks.swift` is now the source of truth and
`script/test_docs_links.sh` checks it; the tables below record the analysis it
started from. Changes made while building it:

- The Policies panel links each of its seven views to its own page instead of
  one secret-flow link.
- The Registries "require" link was dropped: that action lives in the
  toolbar and its confirmation dialog, and neither may hold a help link.
- Settings panes with no page of their own (Monitoring, Notifications) open
  the documentation's home page, as the HIG asks.
- The Skill and MCP install form, the MCP server form, the sandbox Undo and
  Your Policy sheets, and the command palette also got help buttons.

## What exists today

- **App:** one documentation link, Help ▸ DefenseClaw Help, which opens the
  docs home page (`App/DefenseClawApp.swift`). The app also has 107 tooltips,
  per-field help in the setup wizards and per-section help in the config
  editor. None of them links anywhere.
- **Docs site:** 204 pages, a static Fumadocs site built from `docs-site/` in
  the runtime repository. Page URLs are stable: `/defenseclaw/docs/<path>/`.
  Section headings carry anchors (3,085 in all). The site also publishes
  `sitemap.xml`, `llms.txt` and a Markdown copy of each page.
- **Runtime output:** the CLI and gateway already print docs URLs in a few
  messages, for example the renamed-connector notice, the decision model, the
  local semantic detector and the Docker VM sandbox check. Activity and Logs
  show them as plain, unclickable text.
- **TUI:** shows no documentation links. Adding them is a Mac-only change to
  layout and labels and does not touch runtime semantics.

## Recommended mechanism

1. **One registry.** Add a pure `DocsLinks` module in `DataLayer/` that holds the base
   URL and maps each app surface to a path and optional anchor: panel, wizard
   id, config section name, argv prefix and condition. Keep it free of UI so a
   `swiftc` test can check it.
2. **Help buttons.** SwiftUI's `HelpLink(destination:)` draws the standard
   round "?" button and is available from macOS 14.0, the app's deployment
   target (checked in the SDK interface). Put one in each wizard sheet and
   Settings pane (lower corner), and one in each panel header. Extend the Help
   menu with "Help for <panel>" that follows the selected panel, and a
   troubleshooting entry. Leave ⌘? alone: macOS uses it for Help menu search.
3. **"Learn more" beside a condition.** Banners, empty states and refusals
   (gateway down, token rejected, sandboxes off, managed refusal and so on) get
   a link to the troubleshooting section for that exact message.
4. **Auto-linking in Activity and Logs.**
   - Make the docs URLs the runtime already prints clickable.
   - Add "About this command" under each finished Activity entry, chosen by
     argv prefix.
   - Only link URLs on the docs host (`cisco-ai-defense.github.io/defenseclaw/`):
     Logs, Alerts and command output carry text an agent can influence, so an
     arbitrary URL there must never become a link. This follows the repo's
     static-allowlist rule for untrusted input.
5. **A link test.** A `script/test_docs_links.sh` checks every registry path
   and anchor against `$DEFENSECLAW_UPSTREAM_ROOT/docs-site/content/docs`, the
   same checkout the other parity tests use. An opt-in mode can check the live
   site. Docs pages move as the runtime evolves; this catches that before a
   release ships a dead link.

## Caveats

- **One version of the docs.** The site is built from the runtime's `main`
  branch, so it describes the latest release. The app also supports older
  runtimes. Either show the links only on 1.x runtimes, or say "for the latest
  DefenseClaw release" in the button's tooltip.
- **The docs' own Mac pages are out of date for 1.1.41.** [`macos-app`](https://cisco-ai-defense.github.io/defenseclaw/docs/macos-app/) and
  [`sandboxes/apps`](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/apps/) describe the app as the runtime repository imported it
  (1.1.38, on 1 December 2026, now under `macos/DefenseClawMac` there).
  - The sidebar groups are named Govern and Configure; the app uses Protect
    and System.
  - They describe **Copy run command**, which the New Run sheet replaced.
  - They say the app installs the runtime by downloading `install.sh`.
  - They name the sandbox admin keys `openshell.admin`.

  Don't make them the app's main help until they are updated upstream.
- **Unstable anchors.** Some pages carry React-generated ids such as
  `#scenario-_R_ud5fiv5u9fl9b_-title`. They change between builds; never link
  them. None is used below.
- **No dedicated page.** The docs have no page for:
  - the Firewall and Notifications config sections;
  - the Gateway and Notifications Routing wizards;
  - the app-only settings: launch at login, Dock icon and the administrator
    gateway mode.

  The map below falls back to the CLI or configuration reference for these.
- **Privacy.** Open plain URLs. Never add the runtime version, connector names
  or anything else about the user as query parameters.

## Verification

All 150 distinct links below (194 placements across 66 pages) were checked
against the live site's HTML on 13 December 2026; every page and every anchor
exists. All 12 connector ids the app offers have a page at `connectors/<id>/`.

## Panels

One help button per panel, in the panel header, plus a Help menu item that follows the selected panel. The `PanelID` cases live in `App/AppState.swift`.

| Panel (`PanelID`) | Primary page | Also useful |
| --- | --- | --- |
| Overview (`.overview`) | [get-started/what-is-defenseclaw/](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/what-is-defenseclaw/) | [guardrail/setup/#modes](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/setup/#modes)<br>[connectors/](https://cisco-ai-defense.github.io/defenseclaw/docs/connectors/)<br>[reference/fail-modes/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/fail-modes/) |
| Alerts (`.alerts`) | [guardrail/why-blocked/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/why-blocked/) | [guardrail/why-blocked/#fix-a-false-block](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/why-blocked/#fix-a-false-block)<br>[tui/#alerts](https://cisco-ai-defense.github.io/defenseclaw/docs/tui/#alerts) |
| Logs (`.logs`) | [observability/local-history/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/local-history/) | [observability/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/)<br>[guardrail/llm-judge/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/llm-judge/) |
| Audit (`.audit`) | [observability/local-history/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/local-history/) | [tui/#audit](https://cisco-ai-defense.github.io/defenseclaw/docs/tui/#audit)<br>[observability/local-history/#audit-database-size](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/local-history/#audit-database-size) |
| Policies (`.policies`) | [guardrail/rules/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/rules/) | [guardrail/defaults/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/defaults/)<br>[guardrail/thresholds/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/thresholds/)<br>[guardrail/secret-flow-tracking/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/secret-flow-tracking/)<br>[tui/#policies-panel-protection-center](https://cisco-ai-defense.github.io/defenseclaw/docs/tui/#policies-panel-protection-center) |
| Sandboxes (`.sandboxes`) | [sandboxes/](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/) | [sandboxes/macos/](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/macos/)<br>[sandboxes/network/](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/network/)<br>[sandboxes/vault/](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/vault/)<br>[sandboxes/troubleshooting/](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/troubleshooting/) |
| Skills (`.skills`) | [scanning/skill-scanner/](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/skill-scanner/) | [scanning/admission/#the-blockallow-list](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/admission/#the-blockallow-list)<br>[scanning/skill-scanner/#release-a-quarantined-skill](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/skill-scanner/#release-a-quarantined-skill) |
| MCP Servers (`.mcps`) | [scanning/mcp-scanner/](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/mcp-scanner/) | [scanning/mcp-scanner/#block--allow-individual-servers](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/mcp-scanner/#block--allow-individual-servers)<br>[scanning/admission/#mcp-servers](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/admission/#mcp-servers) |
| Plugins (`.plugins`) | [scanning/#plugins](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/#plugins) | [scanning/admission/](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/admission/) |
| Tools (`.tools`) | [scanning/admission/#tool-lists](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/admission/#tool-lists) | [guardrail/tool-call-state/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/tool-call-state/) |
| Inventory (`.inventory`) | [ai-discovery/inventory/#aibom-ai-bill-of-materials](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#aibom-ai-bill-of-materials) | [ai-discovery/inventory/#tui-and-macos-app](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#tui-and-macos-app) |
| AI Discovery (`.aiDiscovery`) | [ai-discovery/](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/) | [ai-discovery/#privacy-in-short](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/#privacy-in-short)<br>[ai-discovery/export/](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/export/)<br>[ai-discovery/ide-plugins/](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/ide-plugins/) |
| Runtime Sensors (`.aiRuntime`) | [ai-discovery/runtime/](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/) | [ai-discovery/runtime/#what-to-grant-per-os](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/#what-to-grant-per-os)<br>[ai-discovery/runtime/#tui-and-macos-app](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/#tui-and-macos-app) |
| Registries (`.registries`) | [scanning/registries/](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/registries/) | [scanning/registries/#the-lifecycle-of-an-entry](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/registries/#the-lifecycle-of-an-entry)<br>[scanning/registries/#troubleshooting](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/registries/#troubleshooting) |
| Setup (`.setup`) | [reference/setup-commands/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/setup-commands/) | [tui/#setup-panel](https://cisco-ai-defense.github.io/defenseclaw/docs/tui/#setup-panel)<br>[tui/#the-config-editor](https://cisco-ai-defense.github.io/defenseclaw/docs/tui/#the-config-editor)<br>[reference/configuration/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/) |
| Model Routing (`.routing`) | [routing/](https://cisco-ai-defense.github.io/defenseclaw/docs/routing/) | [routing/routing-budgets/](https://cisco-ai-defense.github.io/defenseclaw/docs/routing/routing-budgets/)<br>[observability/tokenomics/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/tokenomics/) |
| Agent Substrate (`.substrate`) | [substrate/](https://cisco-ai-defense.github.io/defenseclaw/docs/substrate/) | [substrate/reference/](https://cisco-ai-defense.github.io/defenseclaw/docs/substrate/reference/)<br>[substrate/troubleshooting/](https://cisco-ai-defense.github.io/defenseclaw/docs/substrate/troubleshooting/) |
| Activity (`.activity`) | [reference/cli/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/) | — |

## Setup wizards

A help button in each wizard sheet's lower-left corner. Wizard ids are in `Features/SetupDefinitions.swift`. On the Connector wizard, the second link follows the selected connector: every connector id the app offers has a page at `connectors/<id>/`.

| Wizard (id) | Primary page | Also useful |
| --- | --- | --- |
| Connector Setup (`connector`) | [connectors/switching-connectors/](https://cisco-ai-defense.github.io/defenseclaw/docs/connectors/switching-connectors/) | `connectors/<selected connector>/`<br>[connectors/capability-matrix/](https://cisco-ai-defense.github.io/defenseclaw/docs/connectors/capability-matrix/) |
| Guardrail (`guardrail`) | [guardrail/setup/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/setup/) | [reference/setup-guardrail/#every-flag](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/setup-guardrail/#every-flag)<br>[guardrail/setup/#modes](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/setup/#modes)<br>[reference/fail-modes/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/fail-modes/)<br>[guardrail/human-approval/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/human-approval/)<br>[guardrail/llm-judge/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/llm-judge/) |
| Guardrail Actions (`guardrail-actions`) | [reference/cli/#guardrail](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#guardrail) | — |
| LLM (`llm`) | [get-started/unified-llm-key/](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/unified-llm-key/) | [get-started/unified-llm-key/#regional-providers-bedrock-vertex-ai-azure-openai](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/unified-llm-key/#regional-providers-bedrock-vertex-ai-azure-openai)<br>[get-started/unified-llm-key/#reachability-ping](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/unified-llm-key/#reachability-ping) |
| Custom Providers (`custom-providers`) | [get-started/unified-llm-key/#custom-providers-for-internal-or-self-hosted-endpoints](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/unified-llm-key/#custom-providers-for-internal-or-self-hosted-endpoints) | [reference/configuration/#custom-llm-providers-llm_providerscustom](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#custom-llm-providers-llm_providerscustom) |
| Credentials (`credentials`) | [reference/keys/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/keys/) | [reference/keys/#keys-subcommands](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/keys/#keys-subcommands)<br>[reference/keys/#troubleshooting](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/keys/#troubleshooting) |
| Token Rotation (`token-rotation`) | [reference/keys/#gateway-and-connector-scoped-tokens](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/keys/#gateway-and-connector-scoped-tokens) | — |
| Gateway (`gateway`) | [reference/cli/#gateway-daemon](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#gateway-daemon) | [reference/setup-commands/#auxiliary-configuration-commands](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/setup-commands/#auxiliary-configuration-commands) |
| Cisco AI Defense (`ai-defense`) | [enterprise/ai-defense-key/](https://cisco-ai-defense.github.io/defenseclaw/docs/enterprise/ai-defense-key/) | [reference/configuration/#cisco-ai-defense-api-key-rule-selection](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#cisco-ai-defense-api-key-rule-selection) |
| Skill Scanner (`skill-scanner`) | [scanning/skill-scanner/#the-setup-wizard](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/skill-scanner/#the-setup-wizard) | [scanning/scanner-settings/](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/scanner-settings/) |
| MCP Scanner (`mcp-scanner`) | [scanning/mcp-scanner/#the-setup-wizard](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/mcp-scanner/#the-setup-wizard) | [scanning/scanner-settings/](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/scanner-settings/) |
| Registries (`registries`) | [scanning/registries/#subscribe-to-a-registry](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/registries/#subscribe-to-a-registry) | [scanning/registries/#require-the-registry](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/registries/#require-the-registry) |
| Trusted Paths (`trusted-paths`) | [ai-discovery/inventory/#trusted-binary-paths](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#trusted-binary-paths) | — |
| AI Discovery (`ai-discovery`) | [ai-discovery/#turn-on-continuous-discovery-and-scan-now](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/#turn-on-continuous-discovery-and-scan-now) | [ai-discovery/#privacy-in-short](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/#privacy-in-short)<br>[ai-discovery/inventory/#scan-settings](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#scan-settings) |
| ACP Guard (`acp-guard`) | [acp-guard/#add-a-guarded-entry](https://cisco-ai-defense.github.io/defenseclaw/docs/acp-guard/#add-a-guarded-entry) | [acp-guard/reference/](https://cisco-ai-defense.github.io/defenseclaw/docs/acp-guard/reference/) |
| Sandbox (`sandbox`) | [sandboxes/macos/#set-up](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/macos/#set-up) | [tui/sandboxes/#sandbox-wizard](https://cisco-ai-defense.github.io/defenseclaw/docs/tui/sandboxes/#sandbox-wizard)<br>[sandboxes/macos/#common-problems](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/macos/#common-problems)<br>[sandboxes/box/](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/box/) |
| Observability (`observability`) | [observability/destinations/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/destinations/) | [observability/redaction/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/redaction/) |
| Local OTel (`local-observability`) | [observability/local-observability/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/local-observability/) | — |
| Splunk (`splunk`) | [observability/splunk/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/splunk/) | — |
| Splunk Dashboards (`splunk-dashboards`) | [observability/splunk/#splunk-observability-dashboards-and-detectors](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/splunk/#splunk-observability-dashboards-and-detectors) | — |
| Galileo (`galileo`) | [observability/galileo/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/galileo/) | — |
| Webhooks (`webhooks`) | [observability/webhooks/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/webhooks/) | [observability/webhooks/#verifying-a-webhook-with-test](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/webhooks/#verifying-a-webhook-with-test) |
| Notifications Routing (`notification-routing`) | [reference/setup-commands/#auxiliary-configuration-commands](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/setup-commands/#auxiliary-configuration-commands) | — |

## Config editor sections

The section list comes from the installed runtime (`build_setup_sections`), so key the map by section name and fall back to the configuration reference for a section the map does not know. The docs anchor at section level, not per key.

| Section | Primary page | Also useful |
| --- | --- | --- |
| General | [reference/configuration/#configyaml-schema](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#configyaml-schema) | [reference/configuration/#on-disk-layout](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#on-disk-layout) |
| Agent | [reference/configuration/#other-top-level-keys](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#other-top-level-keys) | — |
| Notifications | [reference/configuration/#configyaml-schema](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#configyaml-schema) | — |
| Claw | [guardrail/multi-connector/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/multi-connector/) | — |
| Agent Hooks | [reference/fail-modes/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/fail-modes/) | — |
| Connector Hooks | [reference/fail-modes/#persisted-fail-mode](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/fail-modes/#persisted-fail-mode) | — |
| Gateway | [reference/cli/#gateway-daemon](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#gateway-daemon) | — |
| Guardrail | [reference/configuration/#rule-packs-rules-and-thresholds](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#rule-packs-rules-and-thresholds) | [guardrail/thresholds/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/thresholds/) |
| Scanners | [scanning/scanner-settings/](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/scanner-settings/) | [reference/configuration/#scanners](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#scanners) |
| Asset Policy | [scanning/admission/#the-blockallow-list](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/admission/#the-blockallow-list) | [reference/configuration/#block-and-allow-lists](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#block-and-allow-lists) |
| AI Discovery | [ai-discovery/inventory/#scan-settings](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#scan-settings) | — |
| Gateway Watcher | [scanning/skill-scanner/#continuous-protection-the-install-watcher](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/skill-scanner/#continuous-protection-the-install-watcher) | — |
| Gateway Watchdog | [reference/cli/#gateway-daemon](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#gateway-daemon) | — |
| Observability | [observability/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/) | [reference/configuration/#routing-and-observability-behavior](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#routing-and-observability-behavior) |
| Routing | [routing/](https://cisco-ai-defense.github.io/defenseclaw/docs/routing/) | — |
| Tokenomics | [observability/tokenomics/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/tokenomics/) | [reference/configuration/#tokenomics-and-pricing](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#tokenomics-and-pricing) |
| Webhooks | [observability/webhooks/](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/webhooks/) | — |
| Admission Defaults / Skill / MCP / Plugin Admission | [scanning/admission/#the-admission-block](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/admission/#the-admission-block) | [reference/configuration/#admission](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#admission) |
| Watch | [scanning/skill-scanner/#continuous-protection-the-install-watcher](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/skill-scanner/#continuous-protection-the-install-watcher) | — |
| OpenShell Sandboxes | [reference/configuration/#openshell-sandbox-settings](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#openshell-sandbox-settings) | [tui/sandboxes/#sandbox-settings-in-the-config-editor](https://cisco-ai-defense.github.io/defenseclaw/docs/tui/sandboxes/#sandbox-settings-in-the-config-editor)<br>[sandboxes/policy-packs/#admin-constraints](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/policy-packs/#admin-constraints) |
| Inspect LLM (legacy) | [get-started/unified-llm-key/](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/unified-llm-key/) | — |
| Decision Model | [guardrail/decision-model/#settings](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/decision-model/#settings) | — |
| Cisco AI Defense | [reference/configuration/#cisco-ai-defense-api-key-rule-selection](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/#cisco-ai-defense-api-key-rule-selection) | [enterprise/ai-defense-key/](https://cisco-ai-defense.github.io/defenseclaw/docs/enterprise/ai-defense-key/) |
| Firewall | [reference/configuration/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/configuration/) | — |
| Trusted Paths | [ai-discovery/inventory/#trusted-binary-paths](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#trusted-binary-paths) | — |

## States, banners and errors

A "Learn more" link beside the message, shown only while the condition holds.

| Where | Condition | Page |
| --- | --- | --- |
| Main window banner | Gateway unreachable or stopped | [guardrail/setup-problems/#gateway-down](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/setup-problems/#gateway-down) |
| Main window banner | Gateway token rejected (401) | [reference/keys/#gateway-and-connector-scoped-tokens](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/keys/#gateway-and-connector-scoped-tokens) |
| Main window banner, Settings | Runtime update available / update notices | [get-started/upgrade/#update-notices](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/upgrade/#update-notices) |
| Activity, Settings | Runtime upgrade failed | [get-started/upgrade/#an-upgrade-failed](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/upgrade/#an-upgrade-failed) |
| Settings, Roll Back button | Roll back the runtime | [get-started/upgrade/#rollback](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/upgrade/#rollback) |
| Settings, Uninstall sheet | Uninstall choices | [get-started/uninstall/](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/uninstall/) |
| First-run sheet | Install and first setup | [reference/first-run/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/first-run/) |
| First-run sheet | Observe or action mode | [guardrail/setup/#modes](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/setup/#modes) |
| First-run sheet, Guardrail wizard | Fail mode | [reference/fail-modes/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/fail-modes/) |
| Settings, any panel | Read-only (managed) installation | [enterprise/managed-policy-changes/#what-refuses-a-local-change](https://cisco-ai-defense.github.io/defenseclaw/docs/enterprise/managed-policy-changes/#what-refuses-a-local-change) |
| Activity | Exit code 3 (managed refusal) | [reference/cli/#managed-devices-and-exit-code-3](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#managed-devices-and-exit-code-3) |
| Setup, config save | Restart required | [reference/cli/#restart-required-keys](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#restart-required-keys) |
| Sandboxes | Sandboxes are off | [sandboxes/troubleshooting/#sandboxes-are-off](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/troubleshooting/#sandboxes-are-off) |
| Sandboxes | Sandboxes unavailable | [sandboxes/troubleshooting/#sandboxes-are-unavailable](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/troubleshooting/#sandboxes-are-unavailable) |
| Sandboxes | Daemon not running | [sandboxes/troubleshooting/#the-daemon-is-not-running](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/troubleshooting/#the-daemon-is-not-running) |
| Sandboxes | Organization does not allow sandboxes (account_denied) | [sandboxes/troubleshooting/#your-organization-does-not-allow-sandboxes-for-your-account](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/troubleshooting/#your-organization-does-not-allow-sandboxes-for-your-account) |
| Sandboxes, notifications | Hook tamper or silence | [sandboxes/troubleshooting/#a-hook-tamper-or-silence-alert](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/troubleshooting/#a-hook-tamper-or-silence-alert) |
| Sandboxes, menu bar | Blocked destination / Unblock / asks | [sandboxes/network/#unblock-a-site](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/network/#unblock-a-site) |
| Sandboxes | Locked by your organization | [sandboxes/policy-packs/#admin-constraints](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/policy-packs/#admin-constraints) |
| Sandboxes, New Run sheet | Run needs a terminal | [sandboxes/troubleshooting/#sandbox-run-needs-a-terminal](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/troubleshooting/#sandbox-run-needs-a-terminal) |
| Sandboxes, Vault tab | Credential vault | [sandboxes/vault/](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/vault/) |
| Alerts inspector | Which rule decided | [guardrail/why-blocked/#read-the-rule-id](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/why-blocked/#read-the-rule-id) |
| Alerts inspector | False block | [guardrail/why-blocked/#fix-a-false-block](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/why-blocked/#fix-a-false-block) |
| Menu bar, Alerts | Human approval ask | [guardrail/human-approval/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/human-approval/) |
| Policies, Chains view | Secret flow summary | [guardrail/secret-flow-tracking/](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/secret-flow-tracking/) |
| Policies | Custom rule pack folder | [guardrail/rules/#add-your-own-pack](https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/rules/#add-your-own-pack) |
| Registries | Require a registry | [scanning/registries/#require-the-registry](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/registries/#require-the-registry) |
| Runtime Sensors | Missing OS grants | [ai-discovery/runtime/#ask-the-host-what-is-missing](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/#ask-the-host-what-is-missing) |
| Runtime Sensors | Plane D runtime visibility | [ai-discovery/runtime/#plane-d-agent-runtime-visibility-preview](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/#plane-d-agent-runtime-visibility-preview) |
| AI Discovery | Privacy toggles | [ai-discovery/#privacy-in-short](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/#privacy-in-short) |
| Agent Substrate | Signed out / sign-in | [substrate/troubleshooting/#sign-in](https://cisco-ai-defense.github.io/defenseclaw/docs/substrate/troubleshooting/#sign-in) |
| Overview, connector rows | Each connector | `connectors/<connector id>/` |
| Skills, MCPs | Scanner missing or damaged | [scanning/scanner-settings/#if-a-scanner-is-missing-or-damaged](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/scanner-settings/#if-a-scanner-is-missing-or-damaged) |
| Logs, Overview | Known limits on macOS scanners | [known-limits/#scanners-on-macos](https://cisco-ai-defense.github.io/defenseclaw/docs/known-limits/#scanners-on-macos) |

## Activity: command to reference page

Matched on the argv after the binary, longest prefix first. Shown under a finished entry as "About this command". The same table can label the review step of every setup wizard, which already shows the exact command.

| argv prefix | Page |
| --- | --- |
| `setup guardrail` | [reference/setup-guardrail/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/setup-guardrail/) |
| `setup <anything else>` | [reference/setup-commands/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/setup-commands/) |
| `init, quickstart` | [reference/first-run/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/first-run/) |
| `keys` | [reference/keys/#keys-subcommands](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/keys/#keys-subcommands) |
| `guardrail` | [reference/cli/#guardrail](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#guardrail) |
| `alerts` | [reference/cli/#audit--alerts](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#audit--alerts) |
| `doctor` | [reference/cli/#doctor](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#doctor) |
| `config, settings` | [reference/cli/#configuration](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#configuration) |
| `skill` | [scanning/skill-scanner/#manage-individual-skills](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/skill-scanner/#manage-individual-skills) |
| `mcp` | [scanning/mcp-scanner/#block--allow-individual-servers](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/mcp-scanner/#block--allow-individual-servers) |
| `plugin, tool` | [scanning/admission/#change-the-lists](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/admission/#change-the-lists) |
| `registry` | [scanning/registries/#subcommands](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/registries/#subcommands) |
| `agent discovery runtime` | [ai-discovery/runtime/](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/) |
| `agent discovery, agent usage, aibom` | [ai-discovery/](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/) |
| `routing` | [routing/#the-commands](https://cisco-ai-defense.github.io/defenseclaw/docs/routing/#the-commands) |
| `sandbox` | [reference/sandbox-cli/](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/sandbox-cli/) |
| `substrate` | [substrate/reference/#commands](https://cisco-ai-defense.github.io/defenseclaw/docs/substrate/reference/#commands) |
| `acp` | [acp-guard/reference/#commands](https://cisco-ai-defense.github.io/defenseclaw/docs/acp-guard/reference/#commands) |
| `upgrade, rollback` | [get-started/upgrade/](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/upgrade/) |
| `uninstall, reset` | [get-started/uninstall/](https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/uninstall/) |
| `defenseclaw-gateway …` | [reference/cli/#gateway-daemon](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/cli/#gateway-daemon) |
