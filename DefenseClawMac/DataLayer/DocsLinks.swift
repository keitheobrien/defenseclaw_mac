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

// Links from the app to the DefenseClaw documentation site
// (https://cisco-ai-defense.github.io/defenseclaw/docs/). One registry maps
// each place in the app to the page, and where it helps the section, that
// explains it. `script/test_docs_links.sh` checks every page, anchor and
// title here against the docs site's source, so a page that moves upstream
// fails the test instead of shipping a dead link.
//
// The TUI shows no documentation links; these are a Mac addition (help
// buttons, the Help menu, Learn More links). They change no runtime behavior.

import Foundation

/// One page of the documentation, optionally a section of it.
struct DocsLink: Hashable, Sendable {
    /// Relative to /defenseclaw/docs/: "" for the home page, otherwise a
    /// path ending in "/" (the site is exported with trailing slashes).
    let path: String
    /// A heading id on that page. Never a React-generated one
    /// ("scenario-_R_…"): those change between builds.
    let anchor: String?
    /// The page's title on the docs site.
    let title: String

    var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = DocsLinks.host
        components.path = DocsLinks.docsPath + path
        components.fragment = anchor
        return components.url!
    }

    /// Tooltip and accessibility text: where the link goes.
    var tooltip: String { "DefenseClaw documentation: \(title)" }
}

enum DocsLinks {
    static let host = "cisco-ai-defense.github.io"
    static let sitePath = "/defenseclaw/"
    static let docsPath = "/defenseclaw/docs/"

    /// Titles of every page the registry links, as the docs site gives them
    /// (each page's front-matter `title`).
    static let pageTitles: [String: String] = [
        "": "Overview",
        "get-started/what-is-defenseclaw/": "What is DefenseClaw?",
        "get-started/unified-llm-key/": "Unified LLM key",
        "get-started/upgrade/": "Upgrade DefenseClaw",
        "get-started/uninstall/": "Uninstall",
        "guardrail/emergency-stop/": "Emergency Stop",
        "guardrail/why-blocked/": "Why was this blocked?",
        "guardrail/rules/": "Packs and rules",
        "guardrail/setup/": "Guardrail setup and modes",
        "guardrail/setup-problems/": "Fix setup problems",
        "guardrail/multi-connector/": "Guard several agents",
        "guardrail/decision-model/": "Decision model",
        "guardrail/secret-flow-tracking/": "Secret flow tracking",
        "guardrail/thresholds/": "Block and alert levels",
        "guardrail/deterministic-rules/": "Deterministic rules",
        "observability/": "Observability",
        "observability/local-history/": "Local history",
        "observability/destinations/": "Destinations and delivery",
        "observability/local-observability/": "Local observability stack",
        "observability/splunk/": "Splunk",
        "observability/galileo/": "Galileo",
        "observability/webhooks/": "Webhook alerts",
        "observability/tokenomics/": "Tokenomics",
        "scanning/": "Scanning and admission",
        "scanning/admission/": "Admission and the block/allow list",
        "scanning/skill-scanner/": "Skill scanner",
        "scanning/mcp-scanner/": "MCP scanner",
        "scanning/scanner-settings/": "Scanner settings",
        "scanning/registries/": "Registries",
        "ai-discovery/": "AI Discovery",
        "ai-discovery/inventory/": "AI Discovery inventory",
        "ai-discovery/runtime/": "AI Discovery runtime planes",
        "sandboxes/": "Sandboxes",
        "sandboxes/macos/": "Sandboxes on macOS",
        "sandboxes/first-session/": "Your first sandboxed session",
        "sandboxes/network/": "Network and egress",
        "sandboxes/policy-packs/": "Policy packs and admin controls",
        "sandboxes/troubleshooting/": "Sandbox troubleshooting",
        "sandboxes/vault/": "Credential vault (Preview)",
        "routing/": "Model routing",
        "substrate/": "How Agent Substrate works",
        "substrate/reference/": "defenseclaw substrate reference",
        "substrate/troubleshooting/": "Troubleshooting Agent Substrate",
        "acp-guard/": "ACP guard",
        "acp-guard/reference/": "ACP guard reference",
        "connectors/switching-connectors/": "Set up and change connectors",
        "connectors/amp/": "Amp",
        "connectors/antigravity/": "Antigravity",
        "connectors/claudecode/": "Claude Code",
        "connectors/codex/": "Codex",
        "connectors/copilot/": "GitHub Copilot CLI",
        "connectors/cursor/": "Cursor",
        "connectors/devin/": "Devin",
        "connectors/hermes/": "Hermes",
        "connectors/kiro/": "Kiro",
        "connectors/openclaw/": "OpenClaw",
        "connectors/opencode/": "OpenCode",
        "connectors/zeptoclaw/": "ZeptoClaw",
        "enterprise/ai-defense-key/": "AI Defense key",
        "enterprise/managed-policy-changes/": "Policy changes on a managed host",
        "reference/cli/": "CLI commands",
        "reference/configuration/": "Configuration",
        "reference/fail-modes/": "Fail modes",
        "reference/first-run/": "init and quickstart",
        "reference/keys/": "Keys",
        "reference/sandbox-cli/": "Sandbox CLI",
        "reference/setup-commands/": "Setup commands",
        "reference/setup-guardrail/": "Setup guardrail: every flag and recipe",
        "known-limits/": "Known limits",
    ]

    static func page(_ path: String, _ anchor: String? = nil) -> DocsLink {
        DocsLink(path: path, anchor: anchor, title: pageTitles[path] ?? "DefenseClaw documentation")
    }

    /// The documentation's home page: the Help menu's first item, and the
    /// help button of a view with no more specific topic.
    static let home = page("")

    // MARK: - Panels

    /// Keyed by `PanelID.rawValue`: the page that explains what the panel
    /// shows and how to act on it.
    static let panels: [String: DocsLink] = [
        "overview": page("get-started/what-is-defenseclaw/"),
        "alerts": page("guardrail/why-blocked/"),
        "logs": page("observability/local-history/"),
        "audit": page("observability/local-history/"),
        "activity": page("reference/cli/"),
        "skills": page("scanning/skill-scanner/"),
        "mcps": page("scanning/mcp-scanner/"),
        "plugins": page("scanning/", "plugins"),
        "tools": page("scanning/admission/", "tool-lists"),
        "inventory": page("ai-discovery/inventory/", "aibom-ai-bill-of-materials"),
        "aiDiscovery": page("ai-discovery/"),
        "aiRuntime": page("ai-discovery/runtime/"),
        "registries": page("scanning/registries/"),
        "setup": page("reference/setup-commands/"),
        "sandboxes": page("sandboxes/"),
        "policies": page("guardrail/rules/"),
        "routing": page("routing/"),
        "substrate": page("substrate/"),
    ]

    static func panel(_ rawValue: String) -> DocsLink { panels[rawValue] ?? home }

    // MARK: - Policies views

    /// Keyed by PolicyCatalogView identifier: each view of the Policies
    /// panel explains a different part of the guardrail.
    static let policyViews: [String: DocsLink] = [
        "posture": page("guardrail/thresholds/"),
        "optin": page("reference/cli/", "opt-in-protection-packs"),
        "chains": page("guardrail/secret-flow-tracking/"),
        "families": page("guardrail/deterministic-rules/"),
        "policies": page("reference/cli/", "policies"),
        "packs": page("guardrail/rules/"),
        "sandbox_packs": page("sandboxes/policy-packs/"),
    ]

    // MARK: - Setup wizards

    /// Keyed by wizard id (SetupDefinitions).
    static let wizards: [String: DocsLink] = [
        "connector": page("connectors/switching-connectors/"),
        "guardrail": page("guardrail/setup/"),
        "guardrail-actions": page("reference/cli/", "guardrail"),
        "llm": page("get-started/unified-llm-key/"),
        "custom-providers": page("get-started/unified-llm-key/", "custom-providers-for-internal-or-self-hosted-endpoints"),
        "credentials": page("reference/keys/"),
        "token-rotation": page("reference/keys/", "gateway-and-connector-scoped-tokens"),
        "gateway": page("reference/cli/", "gateway-daemon"),
        "ai-defense": page("enterprise/ai-defense-key/"),
        "skill-scanner": page("scanning/skill-scanner/", "the-setup-wizard"),
        "mcp-scanner": page("scanning/mcp-scanner/", "the-setup-wizard"),
        "registries": page("scanning/registries/", "subscribe-to-a-registry"),
        "trusted-paths": page("ai-discovery/inventory/", "trusted-binary-paths"),
        "ai-discovery": page("ai-discovery/", "turn-on-continuous-discovery-and-scan-now"),
        "acp-guard": page("acp-guard/", "add-a-guarded-entry"),
        "sandbox": page("sandboxes/macos/", "set-up"),
        "observability": page("observability/destinations/"),
        "local-observability": page("observability/local-observability/"),
        "splunk": page("observability/splunk/"),
        "splunk-dashboards": page("observability/splunk/", "splunk-observability-dashboards-and-detectors"),
        "galileo": page("observability/galileo/"),
        "webhooks": page("observability/webhooks/"),
        "notification-routing": page("reference/setup-commands/", "auxiliary-configuration-commands"),
    ]

    /// The wizard's help topic. The Connector wizard follows the connector
    /// chosen in the form, since each one has its own page.
    static func wizard(_ id: String, values: [String: String] = [:]) -> DocsLink {
        if id == "connector", let chosen = values["connector"], let page = connector(chosen) { return page }
        return wizards[id] ?? home
    }

    // MARK: - Connectors

    /// Connector ids with a page at connectors/<id>/. Names arrive from
    /// gateway JSON and config files, so only these ever become a link.
    static let connectorPages: Set<String> = [
        "amp", "antigravity", "claudecode", "codex", "copilot", "cursor",
        "devin", "hermes", "kiro", "openclaw", "opencode", "zeptoclaw",
    ]

    static func connector(_ id: String) -> DocsLink? {
        let name = id.trimmingCharacters(in: .whitespaces).lowercased()
        return connectorPages.contains(name) ? page("connectors/\(name)/") : nil
    }

    // MARK: - Config editor

    /// Keyed by the runtime's config section name (build_setup_sections).
    /// The docs anchor whole sections, never single keys.
    static let configSections: [String: DocsLink] = [
        "General": page("reference/configuration/", "configyaml-schema"),
        "Agent": page("reference/configuration/", "other-top-level-keys"),
        "Notifications": page("reference/configuration/", "configyaml-schema"),
        "Claw": page("guardrail/multi-connector/"),
        "Agent Hooks": page("reference/fail-modes/"),
        "Connector Hooks": page("reference/fail-modes/", "persisted-fail-mode"),
        "Gateway": page("reference/cli/", "gateway-daemon"),
        "Guardrail": page("reference/configuration/", "rule-packs-rules-and-thresholds"),
        "Scanners": page("scanning/scanner-settings/"),
        "Asset Policy": page("scanning/admission/", "the-blockallow-list"),
        "AI Discovery": page("ai-discovery/inventory/", "scan-settings"),
        "Gateway Watcher": page("scanning/skill-scanner/", "continuous-protection-the-install-watcher"),
        "Gateway Watchdog": page("reference/cli/", "gateway-daemon"),
        "Observability": page("observability/"),
        "Routing": page("routing/"),
        "Tokenomics": page("observability/tokenomics/"),
        "Webhooks": page("observability/webhooks/"),
        "Admission Defaults": page("scanning/admission/", "the-admission-block"),
        "Skill Admission": page("scanning/admission/", "the-admission-block"),
        "MCP Admission": page("scanning/admission/", "the-admission-block"),
        "Plugin Admission": page("scanning/admission/", "the-admission-block"),
        "Watch": page("scanning/skill-scanner/", "continuous-protection-the-install-watcher"),
        "OpenShell Sandboxes": page("reference/configuration/", "openshell-sandbox-settings"),
        "Decision Model": page("guardrail/decision-model/", "settings"),
        "Cisco AI Defense": page("reference/configuration/", "cisco-ai-defense-api-key-rule-selection"),
        "Trusted Paths": page("ai-discovery/inventory/", "trusted-binary-paths"),
    ]

    /// A section this table does not know (a newer runtime's, or a legacy
    /// one) opens the configuration reference.
    static func configSection(_ name: String) -> DocsLink {
        if let known = configSections[name] { return known }
        if name.hasPrefix("Inspect LLM") { return page("get-started/unified-llm-key/") }
        return page("reference/configuration/")
    }

    // MARK: - Settings panes

    /// Keyed by AppSettingsTab case name. A pane with no page of its own
    /// opens the documentation's home page, as the HIG asks.
    static let settingsPanes: [String: DocsLink] = [
        "general": page("get-started/upgrade/", "update-settings"),
        "connection": page("reference/configuration/", "on-disk-layout"),
    ]

    static func settingsPane(_ name: String) -> DocsLink { settingsPanes[name] ?? home }

    // MARK: - Conditions

    /// A state, refusal or choice that gets a Learn More link beside it.
    enum Topic: String, CaseIterable, Sendable {
        case gatewayDown, gatewayToken, upgradeGuide, rollback, uninstall
        case firstRun, guardrailModes, failModes, managedInstallation, managedRefusal, restartRequired
        case sandboxesOff, sandboxesUnavailable, sandboxAccountDenied, sandboxAdminControls
        case sandboxNetwork, sandboxFirstSession, sandboxVault
        case alertRule, alertFalseBlock, customRulePack
        case claudeDesktop, runtimeCoverage, runtimeCorrelation, runtimeGrants, runtimePlaneD, substrateSignIn, setupProblems, knownLimits
        case emergencyStop, commandReference, sandboxUndo, mcpServers, installScan
    }

    static func topic(_ topic: Topic) -> DocsLink {
        switch topic {
        case .emergencyStop: page("guardrail/emergency-stop/")
        case .gatewayDown: page("guardrail/setup-problems/", "gateway-down")
        case .gatewayToken: page("reference/keys/", "gateway-and-connector-scoped-tokens")
        case .upgradeGuide: page("get-started/upgrade/")
        case .rollback: page("get-started/upgrade/", "rollback")
        case .uninstall: page("get-started/uninstall/")
        case .firstRun: page("reference/first-run/")
        case .guardrailModes: page("guardrail/setup/", "modes")
        case .failModes: page("reference/fail-modes/")
        case .managedInstallation: page("enterprise/managed-policy-changes/", "what-refuses-a-local-change")
        case .managedRefusal: page("reference/cli/", "managed-devices-and-exit-code-3")
        case .restartRequired: page("reference/cli/", "restart-required-keys")
        case .sandboxesOff: page("sandboxes/troubleshooting/", "sandboxes-are-off")
        case .sandboxesUnavailable: page("sandboxes/troubleshooting/", "sandboxes-are-unavailable")
        case .sandboxAccountDenied: page("sandboxes/troubleshooting/", "your-organization-does-not-allow-sandboxes-for-your-account")
        case .sandboxAdminControls: page("sandboxes/policy-packs/", "admin-constraints")
        case .sandboxNetwork: page("sandboxes/network/", "unblock-a-site")
        case .sandboxFirstSession: page("sandboxes/first-session/")
        case .sandboxVault: page("sandboxes/vault/")
        case .alertRule: page("guardrail/why-blocked/", "read-the-rule-id")
        case .alertFalseBlock: page("guardrail/why-blocked/", "fix-a-false-block")
        case .customRulePack: page("guardrail/rules/", "add-your-own-pack")
        case .claudeDesktop: page("ai-discovery/inventory/", "claude-desktop-and-cowork")
        case .runtimeCoverage: page("ai-discovery/runtime/", "coverage-is-reported-never-implied")
        case .runtimeCorrelation: page("ai-discovery/runtime/", "correlation-with-the-inventory")
        case .runtimeGrants: page("ai-discovery/runtime/", "ask-the-host-what-is-missing")
        case .runtimePlaneD: page("ai-discovery/runtime/", "plane-d-agent-runtime-visibility-preview")
        case .substrateSignIn: page("substrate/troubleshooting/", "sign-in")
        case .setupProblems: page("guardrail/setup-problems/")
        case .knownLimits: page("known-limits/")
        case .commandReference: page("reference/cli/")
        case .sandboxUndo: page("reference/sandbox-cli/", "sandbox-undo")
        case .mcpServers: page("scanning/mcp-scanner/", "where-defenseclaw-finds-your-servers")
        case .installScan: page("scanning/", "how-a-decision-is-made")
        }
    }

    // MARK: - Commands

    /// Section ids of reference/sandbox-cli/ for `sandbox` subcommands
    /// ("sandbox-run", "sandbox-policy-show", …).
    static let sandboxCommandAnchors: Set<String> = [
        "sandbox-setup", "sandbox-doctor", "sandbox-backends", "sandbox-image", "sandbox-image-build",
        "sandbox-image-list", "sandbox-image-prune", "sandbox-image-rm", "sandbox-stage-images",
        "sandbox-enable", "sandbox-disable", "sandbox-teardown", "sandbox-kernel-feed",
        "sandbox-kernel-feed-install", "sandbox-kernel-feed-status", "sandbox-kernel-feed-uninstall",
        "sandbox-run", "sandbox-connect", "sandbox-exec", "sandbox-logs", "sandbox-list", "sandbox-status",
        "sandbox-stop", "sandbox-start", "sandbox-delete", "sandbox-activity", "sandbox-destinations",
        "sandbox-approvals", "sandbox-approve", "sandbox-reject", "sandbox-unblock", "sandbox-review",
        "sandbox-undo", "sandbox-pull", "sandbox-discover", "sandbox-ps", "sandbox-policy",
        "sandbox-policy-show", "sandbox-policy-explain", "sandbox-policy-suggest", "sandbox-policy-test",
        "sandbox-policy-allow", "sandbox-policy-block", "sandbox-pack", "sandbox-pack-list",
        "sandbox-pack-show", "sandbox-pack-validate", "sandbox-vault", "sandbox-vault-list",
        "sandbox-vault-show", "sandbox-vault-add", "sandbox-vault-replace", "sandbox-vault-confirm",
        "sandbox-vault-bind", "sandbox-vault-rename", "sandbox-vault-remove",
    ]

    /// argv prefixes after `defenseclaw`, longest first.
    static let commandPrefixes: [(prefix: [String], link: DocsLink)] = [
        (["agent", "discovery", "runtime"], page("ai-discovery/runtime/")),
        (["setup", "guardrail"], page("reference/setup-guardrail/")),
        (["agent", "discovery"], page("ai-discovery/")),
        (["agent", "usage"], page("ai-discovery/")),
        (["setup"], page("reference/setup-commands/")),
        (["init"], page("reference/first-run/")),
        (["quickstart"], page("reference/first-run/")),
        (["keys"], page("reference/keys/", "keys-subcommands")),
        (["guardrail"], page("reference/cli/", "guardrail")),
        (["alerts"], page("reference/cli/", "audit--alerts")),
        (["emergency-stop"], topic(.emergencyStop)),
        (["doctor"], page("reference/cli/", "doctor")),
        (["config"], page("reference/cli/", "configuration")),
        (["skill"], page("scanning/skill-scanner/", "manage-individual-skills")),
        (["mcp"], page("scanning/mcp-scanner/", "block--allow-individual-servers")),
        (["plugin"], page("scanning/admission/", "change-the-lists")),
        (["tool"], page("scanning/admission/", "change-the-lists")),
        (["registry"], page("scanning/registries/", "subcommands")),
        (["aibom"], page("ai-discovery/inventory/", "aibom-ai-bill-of-materials")),
        (["routing"], page("routing/")),
        (["substrate"], page("substrate/reference/", "commands")),
        (["acp"], page("acp-guard/reference/", "commands")),
        (["rollback"], page("get-started/upgrade/", "rollback")),
        (["upgrade"], page("get-started/upgrade/")),
        (["uninstall"], page("get-started/uninstall/")),
        (["reset"], page("get-started/uninstall/")),
    ]

    /// The reference for a command, from its argv: only the command words,
    /// never an argument value, decide it.
    static func command(binary: String, arguments: [String]) -> DocsLink? {
        let name = (binary as NSString).lastPathComponent
        if name == "defenseclaw-gateway" { return page("reference/cli/", "gateway-daemon") }
        guard name == "defenseclaw" else { return nil }
        let words = arguments.prefix { !$0.hasPrefix("-") }.map { $0.lowercased() }
        if words.first == "sandbox" {
            // The deepest documented subcommand: sandbox-policy-show, then
            // sandbox-policy, then the page itself.
            for depth in stride(from: min(words.count, 3), through: 2, by: -1) {
                let anchor = words.prefix(depth).joined(separator: "-")
                if sandboxCommandAnchors.contains(anchor) { return page("reference/sandbox-cli/", anchor) }
            }
            return page("reference/sandbox-cli/")
        }
        return commandPrefixes.first { words.starts(with: $0.prefix) }?.link
    }

    // MARK: - Registry contents (for the link test)

    static var registered: [DocsLink] {
        var links = [home] + Array(panels.values) + Array(wizards.values) + Array(configSections.values)
        links += Array(policyViews.values)
        links += Array(settingsPanes.values) + Topic.allCases.map(topic) + commandPrefixes.map(\.link)
        links += connectorPages.compactMap(connector)
        links += sandboxCommandAnchors.map { page("reference/sandbox-cli/", $0) }
        links += [page("reference/configuration/"), page("get-started/unified-llm-key/"), page("reference/sandbox-cli/")]
        return Array(Set(links)).sorted { ($0.path, $0.anchor ?? "") < ($1.path, $1.anchor ?? "") }
    }

    // MARK: - Runtime version

    /// The site documents the latest DefenseClaw release. A 0.x runtime
    /// works differently enough that its pages would mislead, so no help
    /// links show for one. An unknown version (no runtime yet) keeps them:
    /// first-run help is for exactly that case.
    static func applies(toRuntimeVersion version: String?) -> Bool {
        guard let version, let major = Int(version.split(separator: ".").first ?? "") else { return true }
        return major >= 1
    }

    // MARK: - Links in command output and logs

    /// A URL string that may become a clickable link: https on the docs host,
    /// under /defenseclaw/, with nothing that could carry it elsewhere (no
    /// user, password, port or query). Logs and command output include text
    /// an agent can influence, so any other URL stays plain text.
    static func linkableURL(_ text: String) -> URL? {
        guard let components = URLComponents(string: text),
              components.scheme == "https", components.host == host,
              components.user == nil, components.password == nil, components.port == nil,
              components.query == nil, components.path.hasPrefix(sitePath),
              !components.path.contains(".."), let url = components.url else { return nil }
        return url
    }

    private static let candidatePattern = try! NSRegularExpression(
        pattern: #"https://cisco-ai-defense\.github\.io/defenseclaw/[A-Za-z0-9\-._~/#%]*"#
    )

    /// The docs links in `text`, with their ranges, in order. Trailing
    /// sentence punctuation is not part of a link.
    static func linkRanges(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        guard text.contains("cisco-ai-defense.github.io") else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return candidatePattern.matches(in: text, range: whole).compactMap { match in
            guard var range = Range(match.range, in: text) else { return nil }
            while let last = text[range].last, ".,;:".contains(last) {
                range = range.lowerBound..<text.index(before: range.upperBound)
            }
            return linkableURL(String(text[range])).map { (range, $0) }
        }
    }
}
