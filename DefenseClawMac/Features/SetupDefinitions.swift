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

import Foundation

enum SetupSecretTransportPolicy {
    static func validationMessage(
        wizard: WizardDefinition,
        values: [String: String],
        visibleFields: [WizardField]
    ) -> String? {
        let environmentValues = Set<String>((wizard.secretEnvironment?(values) ?? [:]).values)
        guard let field = visibleFields.first(where: { field in
            guard case .secure = field.kind else { return false }
            let secret = values[field.key] ?? ""
            return !secret.isEmpty
                && wizard.secretInputField != field.key
                && !environmentValues.contains(secret)
        }) else { return nil }
        return "\(field.label) cannot be submitted securely by the installed DefenseClaw runtime. "
            + "Leave it blank to use an existing credential, or save it separately in Setup > Credentials."
    }
}

/// Setup areas exposed by the DefenseClaw TUI. Definitions stay
/// data-driven so the native form, command review, and CLI execution use one
/// source of truth.
enum TUIWizards {
    static let connectors = ["openclaw", "zeptoclaw", "codex", "claudecode", "hermes",
                             "cursor", "devin", "copilot",
                             "antigravity", "opencode", "amp", "kiro"]
    static let proxyConnectors = ["openclaw", "zeptoclaw"]
    static let hookConnectors = connectors.filter { !proxyConnectors.contains($0) }
    static let llmProviders = ["anthropic", "openai", "openrouter", "azure", "gemini",
                               "gemini-openai", "groq", "mistral", "cohere", "deepseek",
                               "xai", "bedrock", "vertex_ai", "fireworks_ai", "perplexity",
                               "huggingface", "replicate", "together_ai", "cerebras",
                               "ollama", "vllm", "lm_studio", "custom"]
    static let needsBaseURL = ["azure", "ollama", "vllm", "lm_studio", "custom", "openrouter"]

    static let all: [WizardDefinition] = [
        connector,
        credentials,
        aiDefense,
        llm,
        localObservability,
        galileo,
        tokenRotation,
        customProviders,
        skillScanner,
        mcpScanner,
        gateway,
        guardrail,
        splunk,
        observability,
        webhooks,
        sandbox,
        registries,
        notificationsRouting,
        aiDiscovery,
        splunkDashboards,
        trustedPaths,
        guardrailActions,
        acpGuard,
    ]

    private static let acpGuard = WizardDefinition(
        id: "acp-guard", title: "ACP Guard", icon: "lock.shield",
        blurb: "Observe or enforce policy on editor-to-agent ACP traffic, or enroll with administrator-provisioned policy and token files.",
        baseArgs: ["acp", "setup"], commandBuilder: acpCommands,
        validation: acpValidation,
        fields: [
            WizardField(key: "client", label: "Client", kind: .choice(options: ["jetbrains", "zed"]), defaultValue: "zed"),
            WizardField(key: "agent", label: "Agent", kind: .choice(options: ["copilot", "cursor", "devin", "hermes", "kiro", "opencode"]), defaultValue: "kiro"),
            WizardField(key: "profile", label: "Profile", kind: .text(placeholder: "default"), defaultValue: "default"),
            WizardField(key: "activate", label: "Action mode (block denied operations)", kind: .bool, defaultValue: "no"),
            WizardField(key: "managed", label: "Managed enrollment", kind: .bool, defaultValue: "no"),
            WizardField(key: "runtime-data-dir", label: "Runtime data directory", kind: .text(placeholder: "/absolute/path"), visibleWhen: (key: "managed", equals: ["yes"])),
            WizardField(key: "token-file", label: "Administrator-provisioned token file", kind: .text(placeholder: "/absolute/path/acp/client-agent.token"), visibleWhen: (key: "managed", equals: ["yes"]), help: "Select a file path, never paste a token value."),
        ]
    )

    static func acpCommands(_ values: [String: String], _ mask: Bool) -> [[String]] {
        var args = ["acp", "setup", "--client", value(values, "client", "zed"),
                    "--agent", value(values, "agent", "kiro"), "--profile", value(values, "profile", "default")]
        if value(values, "activate", "no") == "yes" { args.append("--activate") }
        if value(values, "managed", "no") == "yes" {
            args += ["--managed", "--runtime-data-dir", value(values, "runtime-data-dir"),
                     "--token-file", value(values, "token-file")]
        }
        return [args]
    }

    static func acpValidation(_ values: [String: String]) -> String? {
        guard !value(values, "profile", "default").isEmpty else { return "Choose an ACP policy profile." }
        if value(values, "managed", "no") == "yes" {
            for key in ["runtime-data-dir", "token-file"] where !value(values, key).hasPrefix("/") {
                return "Managed enrollment requires absolute runtime directory and token file paths."
            }
        }
        return nil
    }

    /// TUI connector wizard (setup / batch / remove). The argv builder mirrors
    /// `_build_connector_setup_args` byte-for-byte: `setup <alias> --yes …`,
    /// bare `setup --yes --connector … [--detected] [--all] …` for batch, and
    /// `setup remove <name> --yes [--no-restart] [--force]`.
    private static let connector = WizardDefinition(
        id: "connector", title: "Connector Setup", icon: "cable.connector",
        blurb: "Add or re-run a connector, choose the active hook connector set (batch), or remove one.",
        baseArgs: ["setup"], // unused — the builder supplies the full argv

        validation: connectorValidation,
        liveDefaults: connectorLiveDefaults,
        baselineCommandBuilder: connectorCommands,
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["setup", "batch", "remove"]),
                        defaultValue: "setup",
                        help: "Set up/add one connector, choose the active connector set, or remove one."),
            // 1.0.7: no connector is preselected; an empty or unsupported
            // choice runs nothing (the configured claw.mode still seeds it).
            WizardField(key: "connector", label: "Framework", kind: .choice(options: connectors),
                        defaultValue: "",
                        visibleWhen: (key: "action", equals: ["setup", "remove"])),
            WizardField(key: "connectors-csv", label: "Connectors (CSV)",
                        kind: .text(placeholder: "codex,hermes,antigravity"),
                        visibleWhen: (key: "action", equals: ["batch"]),
                        help: "Batch setup only: comma-separated hook connector names. Batch REPLACES the active hook set."),
            WizardField(key: "detected", label: "Detected connectors", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "action", equals: ["batch"]),
                        help: "Include every locally detected hook connector."),
            WizardField(key: "all", label: "All supported connectors", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "action", equals: ["batch"]),
                        help: "Include every supported hook connector."),
            WizardField(key: "mode", label: "Guardrail mode", kind: .choice(options: ["observe", "action"]),
                        defaultValue: "observe",
                        visibleWhen: (key: "action", equals: ["setup", "batch"])),
            // Seeded from guardrail.scanner_mode (connectorLiveDefaults) and
            // sent only when changed: `setup openclaw` keeps the configured
            // scanner mode when the flag is omitted.
            WizardField(key: "scanner-mode", label: "Scanner mode", kind: .choice(options: ["local", "remote", "both"]),
                        defaultValue: guardrailRuntimeDefaults.scannerMode,
                        visibleWhen: (key: "action", equals: ["setup"]),
                        visibleWhen2: (key: "connector", equals: proxyConnectors),
                        help: "Where scans run: on this machine, in the Cisco AI Defense cloud, or both."),
            WizardField(key: "replace", label: "Replace existing", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "action", equals: ["setup"]),
                        visibleWhen2: (key: "connector", equals: hookConnectors),
                        help: "Replace the configured connector set instead of adding this connector as a peer."),
            WizardField(key: "workspace", label: "Workspace dir", kind: .text(placeholder: "Optional"),
                        visibleWhen: (key: "action", equals: ["setup"]),
                        visibleWhen2: (key: "connector", equals: hookConnectors),
                        help: "Optional workspace-scoped connector config directory."),
            WizardField(key: "local-stack", label: "Local stack", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "action", equals: ["setup"]),
                        visibleWhen2: (key: "connector", equals: hookConnectors)),
            WizardField(key: "restart", label: "Restart gateway", kind: .bool, defaultValue: "yes"),
            WizardField(key: "force", label: "Force last connector removal", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "action", equals: ["remove"]),
                        help: "Allow removing the final connector and fully unconfiguring enforcement."),
        ]
    )

    /// tui/panels/setup.py connector_setup_wizard_fields: Scanner Mode opens
    /// on guardrail.scanner_mode (the loader default where config.yaml has
    /// none), not on a fixed "local".
    static func connectorLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        ["scanner-mode": configuredScannerMode(raw)]
    }

    /// guardrail.scanner_mode as the runtime loads it (config.py
    /// _merge_guardrail: "both" when unset).
    static func configuredScannerMode(_ raw: YAMLNode) -> String {
        let configured = raw["guardrail.scanner_mode"]?.string?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return ["local", "remote", "both"].contains(configured) ? configured : guardrailRuntimeDefaults.scannerMode
    }

    /// Mirrors the TUI connector-wizard argv builder (`_build_connector_setup_args`).
    /// `opened` is what the form opened on: Scanner Mode is sent only when
    /// the operator changed it, so re-running setup for a proxy connector
    /// never resets a configured `both` / `remote` to the form's default.
    static func connectorCommands(_ v: [String: String], _ opened: [String: String]) -> [[String]] {
        let action = value(v, "action", "setup")
        let restartOff = value(v, "restart", "yes") == "no"

        if action == "batch" {
            var args = ["setup", "--yes"]
            appendCSV(v, "connectors-csv", flag: "--connector", to: &args)
            flag(v, "detected", "--detected", to: &args)
            flag(v, "all", "--all", to: &args)
            append(v, "mode", flag: "--mode", to: &args)
            if restartOff { args.append("--no-restart") }
            return [args]
        }

        let connector = value(v, "connector")
        guard connectors.contains(connector) else { return [] }
        if action == "remove" {
            var args = ["setup", "remove", connector, "--yes"]
            if restartOff { args.append("--no-restart") }
            flag(v, "force", "--force", to: &args)
            return [args]
        }

        // setup — subcommand alias: claudecode → claude-code, else identity.
        let alias = connector == "claudecode" ? "claude-code" : connector
        var args = ["setup", alias, "--yes"]
        append(v, "mode", flag: "--mode", to: &args)
        if restartOff { args.append("--no-restart") }
        if proxyConnectors.contains(connector) {
            appendChanged(v, opened, "scanner-mode", flag: "--scanner-mode", to: &args,
                          fallback: guardrailRuntimeDefaults.scannerMode)
            return [args]
        }
        flag(v, "replace", "--replace", to: &args)
        append(v, "workspace", flag: "--workspace", to: &args)
        flag(v, "local-stack", "--with-local-stack", to: &args)
        return [args]
    }

    /// Batch requires a target set: CSV names, detected, or all (TUI
    /// missing_required_fields connector branch).
    private static func connectorValidation(_ v: [String: String]) -> String? {
        guard value(v, "action", "setup") == "batch" else {
            return connectors.contains(value(v, "connector")) ? nil : "Choose a connector."
        }
        let csv = value(v, "connectors-csv")
        if csv.isEmpty, !yes(v, "detected"), !yes(v, "all") {
            return "Missing required field(s): Connectors (CSV) or Detected/All"
        }
        let invalid = csv.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && !hookConnectors.contains($0) }
        if !invalid.isEmpty {
            return "Not hook-enforced connector(s): \(invalid.joined(separator: ", ")). Proxy connectors (openclaw/zeptoclaw) use their own setup."
        }
        return nil
    }

    private static let credentials = WizardDefinition(
        id: "credentials", title: "Credentials", icon: "key.horizontal",
        blurb: "List, validate, or securely set env-backed credentials.",
        baseArgs: ["keys"],
        commandBuilder: credentialCommands,
        secretInputField: "secret",
        validation: credentialValidation,
        fields: [
            // fill-missing is terminal-only: it prompts per missing key with
            // no non-interactive path and would hang a GUI-spawned process.
            // list-missing names the unset required keys, to set one by one.
            WizardField(key: "action", label: "Action", kind: .choice(options: ["list", "list-missing", "check", "set", "remove"]),
                        defaultValue: "list",
                        help: "list / check show which keys are set; list-missing the required ones that are not; set stores one key; "
                            + "remove deletes one from the .env file. To be asked for every missing key in turn, run "
                            + "`defenseclaw keys fill-missing` in a terminal.",
                        legacyKind: .choice(options: ["list", "check", "set"])),
            WizardField(key: "env", label: "Environment variable", kind: .text(placeholder: "OPENAI_API_KEY"),
                        visibleWhen: (key: "action", equals: ["set", "remove"])),
            WizardField(key: "secret", label: "Secret value", kind: .secure(placeholder: "Written through hidden stdin"),
                        visibleWhen: (key: "action", equals: ["set"]),
                        help: "The value is never placed in argv or the command preview."),
        ]
    )

    private static let aiDefense = WizardDefinition(
        id: "ai-defense", title: "Cisco AI Defense", icon: "shield.lefthalf.filled",
        blurb: "Configure the cloud inspection endpoint, credential and scanner mode. Check the result with `defenseclaw doctor`.",
        baseArgs: ["setup", "guardrail"],
        commandBuilder: aiDefenseCommands,
        secretInputField: "secret",
        validation: aiDefenseValidation,
        liveDefaults: aiDefenseDefaults,
        fields: [
            WizardField(
                key: "endpoint",
                label: "Endpoint",
                kind: .text(placeholder: "https://us.api.inspect.aidefense.security.cisco.com"),
                defaultValue: "https://us.api.inspect.aidefense.security.cisco.com",
                help: "Enter the regional HTTPS origin only. The gateway adds the inspection path."
            ),
            WizardField(
                key: "api-key-env",
                label: "API key environment variable",
                kind: .text(placeholder: "CISCO_AI_DEFENSE_API_KEY"),
                defaultValue: "CISCO_AI_DEFENSE_API_KEY",
                help: "Only this variable name is stored in config.yaml."
            ),
            WizardField(
                key: "secret",
                label: "API key",
                kind: .secure(placeholder: "Leave blank to keep the existing key"),
                help: "When supplied, the key is written to the selected installation's .env through hidden stdin and never placed in argv."
            ),
            WizardField(
                key: "scanner-mode",
                label: "Guardrail scanner mode",
                kind: .choice(options: ["remote", "both"]),
                defaultValue: "both",
                help: "Remote uses Cisco AI Defense; both also retains local scanning."
            ),
            WizardField(
                key: "timeout-ms",
                label: "Request timeout (ms)",
                kind: .text(placeholder: "3000"),
                defaultValue: "3000"
            ),
            WizardField(
                key: "skill-scanner",
                label: "Use Cisco AI Defense for skill scans",
                kind: .flagOnly,
                defaultValue: "no"
            ),
            WizardField(key: "restart", label: "Restart gateway", kind: .bool, defaultValue: "yes"),
            WizardField(key: "verify", label: "Verify the skill scanner", kind: .bool, defaultValue: "yes",
                        visibleWhen: (key: "skill-scanner", equals: ["yes"]),
                        help: "Checks the skill scanner after saving. Check the guardrail with `defenseclaw doctor`."),
        ]
    )

    private static let llm = WizardDefinition(
        id: "llm", title: "LLM", icon: "brain",
        blurb: "Configure the unified analyzer and guardrail model.",
        baseArgs: ["setup", "llm"],
        commandBuilder: llmCommands,
        secretInputField: "api-key",
        validation: llmValidation,
        liveDefaults: llmLiveDefaults,
        fields: [
            WizardField(key: "provider", label: "Provider", kind: .choice(options: llmProviders), defaultValue: "anthropic"),
            WizardField(key: "model", label: "Model", kind: .text(placeholder: "claude-sonnet-4-6")),
            WizardField(key: "role", label: "Role", kind: .choice(options: ["unified", "agent", "judge"]), defaultValue: "unified"),
            WizardField(key: "api-key", label: "API key", kind: .secure(placeholder: "Stored via hidden stdin, never argv"),
                        help: "When supplied, the key is written with `keys set` through stdin; only the env var name reaches setup llm."),
            WizardField(key: "api-key-env", label: "API key env var", kind: .text(placeholder: "DEFENSECLAW_LLM_KEY"), defaultValue: "DEFENSECLAW_LLM_KEY"),
            WizardField(key: "base-url", label: "Base URL", kind: .text(placeholder: "optional provider endpoint"),
                        help: "Optional for every provider; local and custom providers commonly require it."),
            WizardField(key: "timeout", label: "Timeout (seconds)", kind: .text(placeholder: "30"), defaultValue: "30"),
            WizardField(key: "max-retries", label: "Max retries", kind: .text(placeholder: "2"), defaultValue: "2"),
            WizardField(key: "instance-name", label: "Instance name", kind: .text(placeholder: "optional"),
                        help: "Custom-provider instance from `setup provider add` (optional).", minimumRuntimeMajor: 1),
            WizardField(key: "bedrock-region", label: "AWS region", kind: .text(placeholder: "us-east-1"),
                        visibleWhen: (key: "provider", equals: ["bedrock"])),
            WizardField(key: "bedrock-auth-mode", label: "Bedrock auth", kind: .choice(options: bedrockAuthModes),
                        defaultValue: "api_key", visibleWhen: (key: "provider", equals: ["bedrock"]),
                        help: "api_key: a Bedrock API key; iam_credentials: access key env vars; profile: an AWS profile; instance_role: the host's IAM role."),
        ]
        // The provider groups of the TUI form (setup.py _llm_wizard_fields_for):
        // each shows for its provider only, so a stale value never rides along.
        + llmProviderGroupFields
    )

    private static let llmProviderGroupFields: [WizardField] = {
        typealias Rule = (key: String, equals: [String])
        let bedrock: Rule = (key: "provider", equals: ["bedrock"])
        let vertex: Rule = (key: "provider", equals: ["vertex_ai"])
        let azure: Rule = (key: "provider", equals: ["azure"])
        let tls: Rule = (key: "provider", equals: regionalOrCustomProviders)
        func text(_ key: String, _ label: String, _ placeholder: String, when: Rule, when2: Rule? = nil, help: String = "") -> WizardField {
            WizardField(key: key, label: label, kind: .text(placeholder: placeholder), visibleWhen: when, visibleWhen2: when2,
                        help: help, minimumRuntimeMajor: 1)
        }
        return [
            text("bedrock-access-key-env", "AWS access-key env", "AWS_ACCESS_KEY_ID", when: bedrock,
                 when2: (key: "bedrock-auth-mode", equals: ["iam_credentials"]), help: "Env var holding the AWS access key ID."),
            text("bedrock-secret-key-env", "AWS secret-key env", "AWS_SECRET_ACCESS_KEY", when: bedrock,
                 when2: (key: "bedrock-auth-mode", equals: ["iam_credentials"]), help: "Env var holding the AWS secret access key."),
            text("bedrock-session-token-env", "AWS session-token env", "AWS_SESSION_TOKEN", when: bedrock,
                 when2: (key: "bedrock-auth-mode", equals: ["iam_credentials"]),
                 help: "Env var holding the AWS session token (temporary credentials)."),
            text("bedrock-profile-name", "AWS profile name", "default", when: bedrock,
                 when2: (key: "bedrock-auth-mode", equals: ["profile"]), help: "AWS profile name from ~/.aws/config."),
            text("bedrock-inference-profile", "Inference profile prefix", "us.", when: bedrock,
                 help: "Inference-profile prefix for cross-region models, e.g. us."),
            text("bedrock-deployment", "Bedrock aliases", "alias=model-id,fast=model-id", when: bedrock,
                 help: "alias=model-id pairs, comma-separated."),

            text("vertex-project-id", "Vertex project ID", "gcp-project", when: vertex, help: "GCP project that hosts Vertex AI."),
            text("vertex-region", "Vertex region", "us-central1", when: vertex, help: "GCP location, e.g. us-central1."),
            WizardField(key: "vertex-auth-mode", label: "Vertex auth", kind: .choice(options: [""] + vertexAuthModes), visibleWhen: vertex,
                        help: "service_account: a key file; adc: gcloud application-default credentials; workload_identity: the workload's own identity.",
                        minimumRuntimeMajor: 1),
            text("vertex-service-account-json-env", "Service-account JSON env", "GOOGLE_APPLICATION_CREDENTIALS", when: vertex,
                 help: "Env var holding the path to the service-account JSON file."),

            text("azure-endpoint", "Azure endpoint", "https://name.openai.azure.com", when: azure),
            text("azure-api-version", "Azure API version", "2024-10-21", when: azure),
            WizardField(key: "azure-auth-mode", label: "Azure auth", kind: .choice(options: [""] + azureAuthModes), visibleWhen: azure,
                        help: "api_key: an Azure OpenAI key; managed_identity: the host's managed identity.", minimumRuntimeMajor: 1),
            text("azure-deployment-alias", "Azure deployment aliases", "model=deployment", when: azure,
                 help: "model=deployment pairs, comma-separated."),

            text("tls-ca-cert-file", "TLS CA cert file", "/path/to/ca.pem", when: tls, help: "PEM CA bundle for self-signed endpoints."),
            WizardField(key: "insecure-skip-verify", label: "Disable TLS verification", kind: .flagOnly, defaultValue: "no",
                        visibleWhen: tls, help: "Lab use only.", minimumRuntimeMajor: 1),

            WizardField(key: "inherit-from", label: "Inherit from", kind: .choice(options: [""] + llmInheritPaths),
                        help: "Copy a sibling LLM block before applying flags (optional).", minimumRuntimeMajor: 1),
            WizardField(key: "ping", label: "Ping after save", kind: .bool, defaultValue: "no",
                        help: "Send a one-shot reachability probe after saving (tests the model and its key).", minimumRuntimeMajor: 1),
        ]
    }()

    /// cli_choices.LLM_INHERIT_PATHS (`setup llm --inherit-from`).
    static let llmInheritPaths = ["guardrail", "guardrail.judge", "scanners.skill", "scanners.mcp", "scanners.plugin"]

    static func llmLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        var out: [String: String] = [:]
        if let provider = raw["llm.provider"]?.string, llmProviders.contains(provider) {
            out["provider"] = provider
        }
        if let model = raw["llm.model"]?.string { out["model"] = model }
        if let env = raw["llm.api_key_env"]?.string { out["api-key-env"] = env }
        if let baseURL = raw["llm.base_url"]?.string { out["base-url"] = baseURL }
        if let timeout = raw["llm.timeout"]?.int { out["timeout"] = String(timeout) }
        if let retries = raw["llm.max_retries"]?.int { out["max-retries"] = String(retries) }
        if let region = raw["llm.bedrock.region"]?.string { out["bedrock-region"] = region }
        if let auth = raw["llm.bedrock.auth_mode"]?.string,
           ["api_key", "iam_credentials", "profile", "instance_role"].contains(auth) {
            out["bedrock-auth-mode"] = auth
        }
        return out
    }

    private static let localObservability = WizardDefinition(
        id: "local-observability", title: "Local OTel", icon: "chart.bar.xaxis",
        blurb: "Manage the bundled Prometheus, Loki, Tempo, and Grafana stack.",
        baseArgs: ["setup", "local-observability"], commandBuilder: localObservabilityCommands,
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["status", "url", "up", "logs", "down", "reset"]), defaultValue: "status"),
            WizardField(key: "timeout", label: "Startup timeout", kind: .text(placeholder: "180"), defaultValue: "180", visibleWhen: (key: "action", equals: ["up"])),
            WizardField(key: "signals", label: "Signals", kind: .text(placeholder: "traces,metrics,logs"), defaultValue: "traces,metrics,logs", visibleWhen: (key: "action", equals: ["up"])),
            WizardField(key: "service-name", label: "Service name", kind: .text(placeholder: "defenseclaw"), defaultValue: "defenseclaw", visibleWhen: (key: "action", equals: ["up"])),
            WizardField(key: "no-wait", label: "Do not wait for readiness", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["up"])),
            WizardField(key: "no-config", label: "Do not update config", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["up"])),
            // --follow streams forever and would hang the wizard's apply
            // loop; the GUI always fetches a bounded snapshot.
            WizardField(key: "service", label: "Log service", kind: .text(placeholder: "optional service"), visibleWhen: (key: "action", equals: ["logs"])),
            WizardField(key: "json", label: "JSON output", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["url"])),
            WizardField(key: "confirm", label: "Confirm destructive reset", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["reset"])),
        ]
    )

    private static let galileo = WizardDefinition(
        id: "galileo", title: "Galileo", icon: "chart.xyaxis.line",
        blurb: "Send GenAI traces to Galileo Cloud or self-hosted Galileo without replacing local observability.",
        baseArgs: ["setup", "galileo"],
        commandBuilder: galileoCommands,
        secretInputField: "secret",
        validation: galileoValidation,
        fields: [
            WizardField(
                key: "action",
                label: "Action",
                kind: .choice(options: ["cloud", "self-hosted", "status", "test", "enable", "disable", "remove"]),
                defaultValue: "cloud",
                help: "Cloud and self-hosted configure the named Galileo destination; other actions manage the existing destination."
            ),
            WizardField(
                key: "project",
                label: "Project",
                kind: .text(placeholder: "Galileo project name or ID"),
                defaultValue: "defenseclaw",
                visibleWhen: (key: "action", equals: ["cloud", "self-hosted"])
            ),
            WizardField(
                key: "logstream",
                label: "Log stream",
                kind: .text(placeholder: "Galileo Log stream name or ID"),
                defaultValue: "production",
                visibleWhen: (key: "action", equals: ["cloud", "self-hosted"])
            ),
            WizardField(
                key: "console-url",
                label: "Console URL",
                kind: .text(placeholder: "https://console.galileo.example.com"),
                visibleWhen: (key: "action", equals: ["self-hosted"]),
                help: "DefenseClaw derives the API hostname and appends /otel/traces."
            ),
            WizardField(
                key: "trace-endpoint",
                label: "Exact trace endpoint",
                kind: .text(placeholder: "https://api.example.com/galileo/otel/traces"),
                visibleWhen: (key: "action", equals: ["self-hosted"]),
                help: "Optional override for custom self-hosted hostname or path conventions."
            ),
            WizardField(
                key: "secret",
                label: "API key",
                kind: .secure(placeholder: "Leave blank to use the existing GALILEO_API_KEY"),
                visibleWhen: (key: "action", equals: ["cloud", "self-hosted"]),
                help: "When supplied, the key is saved through hidden stdin and never included in command arguments or config.yaml."
            ),
            WizardField(
                key: "persist-api-key",
                label: "Persist inherited API key",
                kind: .flagOnly,
                defaultValue: "no",
                visibleWhen: (key: "action", equals: ["cloud", "self-hosted"]),
                help: "Copies GALILEO_API_KEY from the app environment into the owner-only DefenseClaw .env file."
            ),
            WizardField(
                key: "enabled",
                label: "Enable destination",
                kind: .bool,
                defaultValue: "yes",
                visibleWhen: (key: "action", equals: ["cloud", "self-hosted"])
            ),
            WizardField(
                key: "test-after",
                label: "Test after setup",
                kind: .bool,
                defaultValue: "yes",
                visibleWhen: (key: "action", equals: ["cloud", "self-hosted"]),
                help: "Sends a canonical trace through the running gateway and waits for Galileo's OTLP acknowledgement."
            ),
            WizardField(
                key: "json",
                label: "JSON output",
                kind: .flagOnly,
                defaultValue: "no",
                visibleWhen: (key: "action", equals: ["status"])
            ),
            WizardField(
                key: "timeout",
                label: "Test timeout (seconds)",
                kind: .text(placeholder: "15"),
                defaultValue: "15",
                visibleWhen: (key: "action", equals: ["test"])
            ),
        ]
    )

    private static let tokenRotation = WizardDefinition(
        id: "token-rotation", title: "Token Rotation", icon: "arrow.triangle.2.circlepath",
        blurb: "Rotate the gateway token and refresh connector hooks.",
        baseArgs: ["setup", "rotate-token"], commandBuilder: tokenRotationCommands,
        fields: [
            WizardField(key: "connector", label: "Connector", kind: .choice(options: ["auto"] + connectors), defaultValue: "auto"),
        ]
    )

    private static let customProviders = WizardDefinition(
        id: "custom-providers", title: "Custom Providers", icon: "point.3.connected.trianglepath.dotted",
        blurb: "List, add, inspect, or remove custom LLM provider overlays.",
        baseArgs: ["setup", "provider"], commandBuilder: providerCommands,
        validation: providerValidation,
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["list", "show", "add", "remove"]), defaultValue: "list"),
            WizardField(key: "name", label: "Provider name", kind: .text(placeholder: "internal-llm"), visibleWhen: (key: "action", equals: ["add", "remove"])),
            WizardField(key: "base-provider-type", label: "Provider family", kind: .choice(options: [""] + llmProviders.filter { $0 != "custom" }), visibleWhen: (key: "action", equals: ["add"]), help: "Blank lets the runtime infer the upstream family."),
            WizardField(key: "base-url", label: "Base URL", kind: .text(placeholder: "https://llm.internal:8443"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "domain", label: "Domains", kind: .text(placeholder: "comma-separated domains"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "env-key", label: "API key env vars", kind: .text(placeholder: "comma-separated names"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "profile-id", label: "OpenClaw profile ID", kind: .text(placeholder: "optional auth profile"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "ollama-port", label: "Ollama ports", kind: .text(placeholder: "11434,11435"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "allowed-request", label: "Allowed request types", kind: .text(placeholder: "chat,embedding,responses"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "available-model", label: "Available models", kind: .text(placeholder: "comma-separated model ids"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "request-path-override", label: "Request path overrides", kind: .text(placeholder: "chat=/v1/chat/completions"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "ca-cert-file", label: "CA certificate file", kind: .text(placeholder: "/path/to/ca.pem"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "insecure-skip-verify", label: "Disable TLS verification", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["add"]), help: "Trusted labs only. Mutually exclusive with a CA certificate."),

            WizardField(key: "bedrock-region", label: "Bedrock region", kind: .text(placeholder: "us-east-1"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"])),
            WizardField(key: "bedrock-auth-mode", label: "Bedrock auth", kind: .choice(options: ["", "api_key", "iam_credentials", "profile", "instance_role"]), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"])),
            WizardField(key: "bedrock-access-key-env", label: "AWS access-key env", kind: .text(placeholder: "AWS_ACCESS_KEY_ID"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"]), visibleWhen3: (key: "bedrock-auth-mode", equals: ["iam_credentials"])),
            WizardField(key: "bedrock-secret-key-env", label: "AWS secret-key env", kind: .text(placeholder: "AWS_SECRET_ACCESS_KEY"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"]), visibleWhen3: (key: "bedrock-auth-mode", equals: ["iam_credentials"])),
            WizardField(key: "bedrock-session-token-env", label: "AWS session-token env", kind: .text(placeholder: "AWS_SESSION_TOKEN"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"]), visibleWhen3: (key: "bedrock-auth-mode", equals: ["iam_credentials"])),
            WizardField(key: "bedrock-profile-name", label: "AWS profile name", kind: .text(placeholder: "default"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"]), visibleWhen3: (key: "bedrock-auth-mode", equals: ["profile"])),
            WizardField(key: "bedrock-inference-profile", label: "Inference profile prefix", kind: .text(placeholder: "us."), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"])),
            WizardField(key: "bedrock-deployment", label: "Bedrock aliases", kind: .text(placeholder: "alias=model-id,fast=model-id"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["bedrock"])),

            WizardField(key: "vertex-project-id", label: "Vertex project ID", kind: .text(placeholder: "gcp-project"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["vertex_ai"])),
            WizardField(key: "vertex-region", label: "Vertex region", kind: .text(placeholder: "us-central1"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["vertex_ai"])),
            WizardField(key: "vertex-auth-mode", label: "Vertex auth", kind: .choice(options: ["", "service_account", "adc", "workload_identity"]), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["vertex_ai"])),
            WizardField(key: "vertex-service-account-json-env", label: "Service-account JSON env", kind: .text(placeholder: "GOOGLE_APPLICATION_CREDENTIALS"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["vertex_ai"]), visibleWhen3: (key: "vertex-auth-mode", equals: ["service_account"])),

            WizardField(key: "azure-endpoint", label: "Azure endpoint", kind: .text(placeholder: "https://name.openai.azure.com"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["azure"])),
            WizardField(key: "azure-api-version", label: "Azure API version", kind: .text(placeholder: "2024-10-21"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["azure"])),
            WizardField(key: "azure-auth-mode", label: "Azure auth", kind: .choice(options: ["", "api_key", "managed_identity"]), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["azure"])),
            WizardField(key: "azure-deployment-alias", label: "Azure deployment aliases", kind: .text(placeholder: "model=deployment"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "base-provider-type", equals: ["azure"])),
            WizardField(key: "reload", label: "Reload sidecar", kind: .bool, defaultValue: "yes", visibleWhen: (key: "action", equals: ["add", "remove"])),
        ]
    )

    /// `setup skill-scanner` / `setup mcp-scanner --llm-provider` choices
    /// (cmd_setup.py _SCANNER_LLM_PROVIDERS = WIZARD_LLM_PROVIDERS +
    /// "openai-compatible"; WIZARD_LLM_PROVIDERS has no "custom").
    static let scannerLLMProviders = llmProviders.filter { $0 != "custom" } + ["openai-compatible"]
    /// scanner/settings.py POLICY_PRESETS; "none" was retired in 1.0.0 and
    /// click rejects it. Quiet is the recommended default.
    static let skillScannerPolicies = ["strict", "balanced", "permissive", "low-noise", "quiet"]
    static let scannerSeverities = ["CRITICAL", "HIGH", "MEDIUM", "LOW", "INFO"]

    /// A yes/no field that opens on the configured value and can turn it
    /// off (tui/panels/setup.py _cfg_bool_field, GAP-2571): an unchanged
    /// field emits no flag; a change emits --key or --no-key.
    private static func configuredToggle(_ key: String, label: String, defaultValue: String = "no", help: String = "") -> WizardField {
        // 0.8.x declares these `is_flag` (no --no- form): a bare flag there.
        WizardField(key: key, label: label, kind: .bool, defaultValue: defaultValue, help: help, emitsOnlyOnChange: true,
                    legacyKind: .flagOnly, legacyDefault: "no")
    }
    /// setup skill-scanner / mcp-scanner --llm-provider on 0.8.x: anthropic or openai.
    static let legacyScannerLLMProviders = ["anthropic", "openai"]
    /// setup skill-scanner --policy on 0.8.x.
    static let legacySkillScannerPolicies = ["strict", "balanced", "permissive", "none"]

    private static func configuredFlag(_ raw: YAMLNode, _ path: String) -> String? {
        guard let node = raw[path] else { return nil }
        if let flag = node.bool { return flag ? "yes" : "no" }
        guard let text = node.string?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        return ["1", "true", "yes", "on"].contains(text) ? "yes" : "no"
    }

    /// Skill-scanner judge/analyzer defaults the TUI form opens on
    /// (setup.py _skill_scanner_policy_values, _cfg_bool_field): the
    /// effective config, so an untouched Run keeps the current posture.
    static func skillScannerLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        var out: [String: String] = [:]
        if let policy = raw["scanners.skill_scanner.policy"]?.string?.trimmingCharacters(in: .whitespaces),
           !policy.isEmpty {
            out["policy"] = policy
        }
        if let provider = raw["scanners.skill_scanner.llm.provider"]?.string ?? raw["llm.provider"]?.string,
           scannerLLMProviders.contains(provider) { out["llm-provider"] = provider }
        if let runs = raw["scanners.skill_scanner.llm_consensus_runs"]?.int { out["llm-consensus-runs"] = String(runs) }
        for (key, path) in [("fail-on-severity", "scanners.skill_scanner.fail_on_severity"),
                            ("review-queue-min", "scanners.skill_scanner.review_queue_min")] {
            if let severity = raw[path]?.string?.trimmingCharacters(in: .whitespaces).uppercased(),
               scannerSeverities.contains(severity) { out[key] = severity }
        }
        for (key, path) in [("use-llm", "scanners.skill_scanner.use_llm"),
                            ("use-behavioral", "scanners.skill_scanner.use_behavioral"),
                            ("enable-meta", "scanners.skill_scanner.enable_meta"),
                            ("use-trigger", "scanners.skill_scanner.use_trigger"),
                            ("use-virustotal", "scanners.skill_scanner.analyzers.virustotal.enabled"),
                            ("use-aidefense", "scanners.skill_scanner.analyzers.aidefense.enabled"),
                            ("use-osv", "scanners.skill_scanner.analyzers.osv.enabled"),
                            ("lenient", "scanners.skill_scanner.lenient")] {
            if let flag = configuredFlag(raw, path) { out[key] = flag }
        }
        // A config_version 8 file (0.8.x, or a 1.0.x upgrade before `defenseclaw
        // migrate`) carries the analyzer switches as use_virustotal /
        // use_aidefense; the loader folds them into analyzers.* (config.py).
        for (key, path) in [("use-virustotal", "scanners.skill_scanner.use_virustotal"),
                            ("use-aidefense", "scanners.skill_scanner.use_aidefense")] where out[key] == nil {
            if let flag = configuredFlag(raw, path) { out[key] = flag }
        }
        return out
    }

    /// What `defenseclaw sandbox doctor --json` says about this machine for
    /// the Sandbox wizard (tui/panels/setup.py SandboxMachineCheck).
    struct SandboxMachineCheck: Equatable {
        /// Setup must install OpenShell (openshell_install, or on an older
        /// doctor a failed openshell-cli check).
        var openshellNeeded = false
        /// A supported release older than the one setup installs, which it
        /// upgrades in place with the install's consent.
        var openshellUpgrade = false
        /// The release setup installs, as the doctor names it.
        var release = ""
        /// One doctor check per line: Docker, Landlock, OpenShell, bind mounts.
        var summary = ""
        /// What the doctor says about OpenShell (the Install OpenShell hint).
        var openshellDetail = ""
        /// DoctorReport.GatewayUnmanaged: an OpenShell installed another way
        /// than the Homebrew formula whose service DefenseClaw restarts the
        /// gateway through; setup cannot restart it or change its telemetry.
        var unmanaged = false
        /// The first failing check setup stops on with OpenShell installed.
        var attention = ""
        /// openshell.MicroVMStartsOnMac: this OpenShell (the one setup
        /// installs when none is) starts MicroVMs on a Mac.
        var microvmStarts = false
    }

    /// openshell.MicroVMStartsOnMacMin (setup.py _MICROVM_STARTS_ON_MAC_MIN).
    static let sandboxMicroVMStartsOnMacMinimum = [0, 1, 9]

    /// setup.py microvm_starts_on_mac: whether OpenShell `version` (a
    /// prerelease is before its release) starts MicroVMs on a Mac.
    static func microVMStartsOnMac(_ version: String) -> Bool {
        let text = version.trimmingCharacters(in: .whitespaces)
        guard let match = text.range(of: #"^v?\d+\.\d+\.\d+"#, options: .regularExpression) else { return false }
        let found = text[match].drop { $0 == "v" }.split(separator: ".").compactMap { Int($0) }
        guard found.count == 3 else { return false }
        if found == sandboxMicroVMStartsOnMacMinimum {
            let rest = text[match.upperBound...]
            return !(rest.hasPrefix("-") || rest.hasPrefix("~"))
        }
        return sandboxMicroVMStartsOnMacMinimum.lexicographicallyPrecedes(found)
    }

    /// The checks setup stops on, in its order, when it does not install
    /// OpenShell (setup.py _SETUP_STOPS).
    private static let sandboxSetupStops = ["openshell-cli", "gateway-registration", "mtls-permissions", "gateway-version", "gateway-service"]

    /// setup.py sandbox_machine_check: summarize a `sandbox doctor --json`
    /// report. OpenShell counts as needed exactly when `sandbox setup` offers
    /// to install it; with OpenShell installed, the first failing check setup
    /// stops on is shown with the doctor's fix (installing would change
    /// nothing). An OpenShell installed another way than the Homebrew formula
    /// is marked: setup uses its gateway but cannot restart it.
    static func sandboxMachineCheck(from output: String) -> SandboxMachineCheck? {
        guard let start = output.firstIndex(of: "{"),
              let data = String(output[start...]).data(using: .utf8),
              let report = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        var checks: [String: [String: Any]] = [:]
        for case let item as [String: Any] in (report["checks"] as? [Any]) ?? [] {
            if let id = item["id"] as? String, !id.isEmpty { checks[id] = item }
        }
        func text(_ value: Any?) -> String { ((value as? String) ?? "").trimmingCharacters(in: .whitespaces) }
        func status(_ id: String) -> String { text(checks[id]?["status"]).lowercased() }
        func detail(_ id: String) -> String { text(checks[id]?["detail"]) }
        /// The doctor's fix of a check, as setup prints it, else its detail.
        func fix(_ id: String) -> String {
            let fix = checks[id]?["fix"] as? [String: Any] ?? [:]
            let summary = text(fix["summary"])
            let command = text(fix["command"])
            guard !summary.isEmpty else { return detail(id) }
            return summary + (command.isEmpty ? "" : " (`\(command)`)")
        }
        let glyphs = ["pass": "✓", "warn": "⚠", "fail": "✗"]

        // The driver the gateway runs, else the one its files configure. On a
        // Mac setup's MicroVM question defaults to no, which --non-interactive
        // takes: the docker driver's needs count there, bind mounts included.
        let driver = text(report["driver"]).nonEmpty ?? text(report["configured_driver"])
        let onMicroVM = !(driver.isEmpty || driver == "docker")
        let mac = detail("platform").hasPrefix("darwin/")
        let microvm = onMicroVM && !mac
        var parts: [String] = []
        let docker = status("docker")
        if !docker.isEmpty {
            let version = text(report["docker_version"])
            let line = docker == "pass"
                ? "Docker \(version)".trimmingCharacters(in: .whitespaces)
                : "Docker: \(detail("docker").nonEmpty ?? docker)"
            parts.append("\(glyphs[docker] ?? "·") \(line)")
        }
        let landlock = status("landlock")
        if let glyph = glyphs[landlock] {
            // The MicroVM's own kernel enforces it (sandboxcli.machineLine).
            parts.append(onMicroVM ? "\(glyph) Landlock (MicroVM)"
                         : "\(glyph) Landlock" + (landlock == "pass" ? " \(detail("landlock"))" : ""))
        }

        let cli = status("openshell-cli")
        let service = report["service"] as? [String: Any] ?? [:]
        let withoutService = !["", "fail"].contains(cli) && (service["installed"] as? Bool) != true
        let manager = text(service["manager"])
        let unmanaged = withoutService && ["systemd", "brew"].contains(manager)
        // A doctor older than openshell_install: a failed CLI check.
        let needed = !unmanaged && ((report["openshell_install"] as? Bool) ?? ["", "fail"].contains(cli))
        // Else the first failing check setup stops on, with the doctor's fix.
        var attention = needed ? "" : (sandboxSetupStops.first { status($0) == "fail" } ?? "")
        let version = text(report["cli_version"])
        let name = version.isEmpty ? "OpenShell" : "OpenShell \(version)"
        let release = text(report["openshell_install_version"])
        let upgrade = !needed && !unmanaged && attention.isEmpty && (report["openshell_upgrade"] as? Bool) == true

        var openshell = ""
        if unmanaged {
            let location = text(report["cli_path"])
            let how: String
            if manager == "systemd" {
                parts.append("⚠ \(name) has no openshell-gateway user service")
                how = ", without the openshell-gateway user service DefenseClaw starts and restarts the gateway through on Linux"
            } else {
                parts.append("⚠ \(name) is not from Homebrew's nvidia/openshell formula")
                how = " than the nvidia/openshell/openshell Homebrew formula, whose service DefenseClaw starts and restarts the gateway through"
            }
            openshell = "\(name)\(location.isEmpty ? "" : " at \(location)") was installed another way\(how): setup uses its gateway "
                + "as it runs, but DefenseClaw cannot start or restart it; after a gateway change, restart it yourself, the way you started it"
        }
        if attention == "openshell-cli" {
            // One newer than supported, which the install step does not downgrade.
            openshell = "OpenShell needs attention: \(fix(attention).nonEmpty ?? "not supported")"
            parts.append("✗ OpenShell " + (detail("openshell-cli").nonEmpty ?? "not supported"))
        } else if !attention.isEmpty {
            openshell = "the OpenShell gateway needs attention: \(fix(attention).nonEmpty ?? "not answering")"
            let gateway = text(report["gateway_version"])
            if attention == "gateway-version", !gateway.isEmpty, gateway != version {
                parts.append("✗ \(name), but the gateway runs \(gateway)")
            } else if status("gateway-service") == "fail" {
                parts.append(gateway.isEmpty ? "✗ OpenShell gateway not running" : "✗ OpenShell gateway service stopped")
            } else {
                parts.append("✗ OpenShell gateway needs attention")
            }
        } else if unmanaged {
            // Described above.
        } else if !needed {
            openshell = "\(name) is installed"
            if upgrade {
                // The CLI check says what the newer release fixes.
                let why = detail("openshell-cli").components(separatedBy: "; ").dropFirst().joined(separator: "; ")
                if !why.isEmpty { openshell += "; \(why)" }
                parts.append(release.isEmpty ? "⚠ \(name): an upgrade is available" : "⚠ \(name) (\(release) available)")
            }
            if status("gateway-service") == "warn" {
                parts.append("⚠ \(name): \(detail("gateway-service").nonEmpty ?? "gateway service needs attention")")
            } else if !upgrade {
                parts.append("✓ \(name)")
            }
        } else if detail("openshell-cli").contains("not on PATH") {
            openshell = "OpenShell is not installed"
            parts.append("✗ OpenShell not installed")
        } else {
            openshell = "OpenShell needs attention: \(detail("openshell-cli").nonEmpty ?? "not found")"
            parts.append("✗ OpenShell " + (detail("openshell-cli").nonEmpty ?? "not found"))
        }

        let vmDriver = microvm ? status("vm-driver") : ""
        if vmDriver == "pass" {
            parts.append("✓ MicroVM driver")
        } else if let glyph = glyphs[vmDriver] {
            parts.append("\(glyph) MicroVM driver: \(detail("vm-driver").nonEmpty ?? vmDriver)")
        }
        // Setup gets to the MicroVM driver past the gateway checks only.
        if vmDriver == "fail", !needed, attention.isEmpty {
            attention = "vm-driver"
            openshell = "the MicroVM driver needs attention: \(fix("vm-driver").nonEmpty ?? "not ready")"
        }
        let mounts = microvm ? "" : status("bind-mounts")
        if mounts == "pass" {
            parts.append("✓ bind mounts")
        } else if ["warn", "fail"].contains(mounts) {
            parts.append(detail("bind-mounts").hasPrefix("disabled") ? "✗ bind mounts off" : "✗ bind mounts: " + detail("bind-mounts"))
        }
        // No version at all is no OpenShell yet, which setup installs as its
        // own release (openshell.MicroVMStartsOnMac, GAP-1786).
        let vmVersion = version.nonEmpty ?? release
        return SandboxMachineCheck(
            openshellNeeded: needed,
            openshellUpgrade: upgrade,
            release: release,
            summary: parts.joined(separator: "\n"),
            openshellDetail: openshell,
            unmanaged: unmanaged,
            attention: attention,
            microvmStarts: mac && (vmVersion.isEmpty || microVMStartsOnMac(vmVersion))
        )
    }

    /// On macOS the installer installs a Homebrew formula, without sudo.
    static let sandboxInstaller = "NVIDIA's pinned, sha256-verified installer (it installs the nvidia/openshell Homebrew formula; no sudo)"

    /// The "This machine" line of the Sandbox form (setup.py
    /// sandbox_wizard_fields): the doctor's checks, or why there are none.
    static func sandboxMachineLine(_ check: SandboxMachineCheck?, failed: Bool) -> String {
        if let check { return check.summary.isEmpty ? "checked" : check.summary }
        return failed ? "not checked: the sandbox doctor did not answer" : "Checking this machine… (defenseclaw sandbox doctor)"
    }

    /// The Install OpenShell hint for the machine check, as the TUI words it
    /// for a Mac: what yes does here, or why it would do nothing.
    static func sandboxInstallHint(_ check: SandboxMachineCheck?, failed: Bool) -> String {
        guard let check else {
            return failed ? "Could not check this machine; yes installs OpenShell with \(sandboxInstaller)."
                : "Install OpenShell with \(sandboxInstaller) if it is missing."
        }
        let release = check.release.isEmpty ? "OpenShell" : "OpenShell \(check.release)"
        if check.openshellNeeded {
            return "\(check.openshellDetail): yes installs \(release) with \(sandboxInstaller)."
        }
        if check.openshellUpgrade {
            // The consequence leads: the upgrade restarts the shared gateway.
            return "Yes upgrades in place to \(release) (Homebrew), only while no MicroVM sandbox runs. "
                + "\(check.openshellDetail). It runs \(sandboxInstaller)."
        }
        if !check.attention.isEmpty {
            return "\(check.openshellDetail); installing OpenShell would change nothing."
        }
        return "\(check.openshellDetail); nothing to install."
    }

    /// setup.py sandbox_wizard_fields "Compute Driver" (macOS): setup's
    /// MicroVM question defaults to no on a Mac, which --non-interactive
    /// takes — the docker driver, also for a gateway on vm, which it moves
    /// (sandboxcli/setup.go, GAP-1704).
    static let sandboxComputeDriverValue = "docker (Docker Desktop 29.8 or newer)"
    static func sandboxComputeDriverHint(microvmStarts: Bool, unmanaged: Bool) -> String {
        let minimum = sandboxMicroVMStartsOnMacMinimum.map(String.init).joined(separator: ".")
        return (microvmStarts
            ? "This OpenShell starts MicroVMs on a Mac: run `defenseclaw sandbox setup` and answer yes to its MicroVM question to use them. "
            : "MicroVMs need OpenShell \(minimum) or later. ")
            + "This form keeps sandboxes on the docker driver and moves a gateway on the MicroVM driver to it (compute_driver = \"docker\""
            + (unmanaged ? "; you restart the gateway yourself, the way you started it" : ", which restarts it once")
            + "; sandboxes made on the MicroVM driver cannot start after the switch). Setup first checks Docker "
            + "Desktop's Landlock, host networking and file sharing."
    }

    private static let skillScanner = WizardDefinition(
        id: "skill-scanner", title: "Skill Scanner", icon: "wand.and.rays.inverse",
        blurb: "Configure skill analyzers, policy, severity gates, and optional cloud checks.",
        baseArgs: ["setup", "skill-scanner"], appendNonInteractive: true,
        liveDefaults: skillScannerLiveDefaults,
        fields: [
            // SkillScannerConfig.use_llm defaults to true: the TUI reads the
            // loaded Config, so a file without the key opens on "yes".
            configuredToggle("use-llm", label: "LLM judge", defaultValue: "yes",
                             help: "Have an LLM review each skill's instructions, with the LLM provider and model below."),
            WizardField(key: "llm-provider", label: "LLM provider", kind: .choice(options: scannerLLMProviders),
                        defaultValue: "anthropic", emitsOnlyOnChange: true,
                        legacyKind: .choice(options: legacyScannerLLMProviders)),
            WizardField(key: "llm-model", label: "LLM model", kind: .text(placeholder: "optional model")),
            WizardField(key: "llm-base-url", label: "LLM base URL", kind: .text(placeholder: "http://127.0.0.1:8000/v1"),
                        help: "Endpoint of an openai-compatible or vllm judge.", minimumRuntimeMajor: 1),
            WizardField(key: "llm-consensus-runs", label: "Consensus runs", kind: .text(placeholder: "0"), defaultValue: "0",
                        help: "LLM reviews per skill; only findings most runs agree on are kept. 0 = one review.",
                        emitsOnlyOnChange: true),
            // 0.8.x: strict|balanced|permissive|none, SkillScannerConfig.policy = permissive.
            WizardField(key: "policy", label: "Scan policy", kind: .choice(options: skillScannerPolicies), defaultValue: "quiet",
                        help: "quiet (recommended, with the LLM judge): fewest false positives; low-noise and balanced report more for review; strict: fewest exceptions; permissive: trusted skills.",
                        emitsOnlyOnChange: true,
                        legacyKind: .choice(options: legacySkillScannerPolicies), legacyDefault: "permissive"),
            WizardField(key: "fail-on-severity", label: "Block at", kind: .choice(options: scannerSeverities), defaultValue: "HIGH",
                        help: "Findings at or above this severity block the skill (recommended: HIGH).",
                        emitsOnlyOnChange: true, minimumRuntimeMajor: 1),
            WizardField(key: "review-queue-min", label: "Review from", kind: .choice(options: scannerSeverities), defaultValue: "MEDIUM",
                        help: "Findings from this severity up to the block level are flagged for review (MEDIUM).",
                        emitsOnlyOnChange: true, minimumRuntimeMajor: 1),
            configuredToggle("use-behavioral", label: "Behavioral analyzer",
                             help: "Follow data through the skill's scripts to catch behavior its description hides."),
            configuredToggle("enable-meta", label: "Meta analyzer",
                             help: "A second LLM pass over all findings that drops false positives and ranks the rest."),
            configuredToggle("use-trigger", label: "Trigger analyzer",
                             help: "Flag skill descriptions so broad that they would trigger on almost any request."),
            configuredToggle("use-virustotal", label: "VirusTotal scanner",
                             help: "Optional: look up the skill's files on VirusTotal; needs VIRUSTOTAL_API_KEY."),
            configuredToggle("use-aidefense", label: "AI Defense analyzer",
                             help: "Optional: send skill content to Cisco AI Defense; needs an AI Defense API key."),
            WizardField(key: "use-osv", label: "OSV dependency checks", kind: .bool, defaultValue: "no",
                        help: "Optional: check the skill's declared dependencies against OSV.dev (needs network).",
                        emitsOnlyOnChange: true, minimumRuntimeMajor: 1),
            WizardField(key: "lenient", label: "Lenient parsing", kind: .bool, defaultValue: "yes",
                        help: "yes (the default): scan skills with malformed front matter or missing fields; no: fail them.",
                        emitsOnlyOnChange: true, legacyKind: .flagOnly, legacyDefault: "no"),
            WizardField(key: "verify", label: "Verify after setup", kind: .bool, defaultValue: "yes"),
        ]
    )

    static func mcpScannerLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        var out: [String: String] = [:]
        if let analyzers = raw["scanners.mcp_scanner.analyzers"]?.string { out["analyzers"] = analyzers }
        if case .sequence(let items)? = raw["scanners.mcp_scanner.analyzers"] {
            out["analyzers"] = items.compactMap(\.string).joined(separator: ",")
        }
        if let provider = raw["scanners.mcp_scanner.llm.provider"]?.string ?? raw["llm.provider"]?.string,
           scannerLLMProviders.contains(provider) { out["llm-provider"] = provider }
        for (key, path) in [("scan-prompts", "scanners.mcp_scanner.scan_prompts"),
                            ("scan-resources", "scanners.mcp_scanner.scan_resources"),
                            ("scan-instructions", "scanners.mcp_scanner.scan_instructions")] {
            if let flag = configuredFlag(raw, path) { out[key] = flag }
        }
        return out
    }

    private static let mcpScanner = WizardDefinition(
        id: "mcp-scanner", title: "MCP Scanner", icon: "server.rack",
        blurb: "Configure MCP analyzers and prompt, resource, and instruction scanning.",
        baseArgs: ["setup", "mcp-scanner"], appendNonInteractive: true,
        liveDefaults: mcpScannerLiveDefaults,
        fields: [
            WizardField(key: "analyzers", label: "Analyzers", kind: .text(placeholder: "auto"), defaultValue: "auto",
                        help: "CSV of analyzer IDs (yara, api, llm, behavioral, readiness); auto: YARA plus a ready LLM.",
                        emitsOnlyOnChange: true),
            WizardField(key: "llm-provider", label: "LLM provider", kind: .choice(options: scannerLLMProviders),
                        defaultValue: "anthropic", emitsOnlyOnChange: true,
                        legacyKind: .choice(options: legacyScannerLLMProviders)),
            WizardField(key: "llm-model", label: "LLM model", kind: .text(placeholder: "optional model")),
            WizardField(key: "llm-base-url", label: "LLM base URL", kind: .text(placeholder: "http://127.0.0.1:8000/v1"),
                        help: "Endpoint of an openai-compatible or vllm judge.", minimumRuntimeMajor: 1),
            WizardField(key: "api-endpoint", label: "API endpoint", kind: .text(placeholder: "Cisco AI Defense API URL"),
                        help: "Cisco AI Defense API URL for the api analyzer.", minimumRuntimeMajor: 1),
            WizardField(key: "api-key-env", label: "API key env", kind: .text(placeholder: "AI_DEFENSE_API_KEY"),
                        help: "Env var NAME holding the Cisco AI Defense API key; store it with Setup > Credentials.", minimumRuntimeMajor: 1),
            WizardField(key: "api-timeout-ms", label: "API timeout (ms)", kind: .text(placeholder: "optional"), minimumRuntimeMajor: 1),
            configuredToggle("scan-prompts", label: "Scan prompts"),
            configuredToggle("scan-resources", label: "Scan resources"),
            configuredToggle("scan-instructions", label: "Scan instructions"),
            WizardField(key: "verify", label: "Verify after setup", kind: .bool, defaultValue: "yes"),
        ]
    )

    /// config.py GatewayConfig defaults: what a config.yaml without the keys
    /// runs on (gateway host, WebSocket port, sidecar REST API port).
    static let gatewayRuntimeDefaults = (host: "127.0.0.1", port: "18789", apiPort: "18970")
    /// config.py _merge_guardrail defaults for keys config.yaml leaves out.
    static let guardrailRuntimeDefaults = (
        mode: "observe", scannerMode: "both", port: "4000", detectionStrategy: "regex_judge"
    )

    private static let gateway = WizardDefinition(
        id: "gateway", title: "Gateway", icon: "network",
        blurb: "Configure gateway host, ports, TLS posture, and authentication.",
        baseArgs: ["setup", "gateway"],
        secretInputField: "token",
        validation: gatewayValidation,
        liveDefaults: gatewayLiveDefaults,
        baselineCommandBuilder: gatewayCommands,
        fields: [
            WizardField(key: "remote", label: "Remote mode", kind: .flagOnly, defaultValue: "no"),
            // Host and ports open on the configured gateway and are sent
            // only when changed (setup.py wizard_form_defs, GAP-1473).
            WizardField(key: "host", label: "Host", kind: .text(placeholder: gatewayRuntimeDefaults.host),
                        defaultValue: gatewayRuntimeDefaults.host, help: "Address of the gateway to connect to."),
            WizardField(key: "port", label: "WebSocket port", kind: .text(placeholder: gatewayRuntimeDefaults.port),
                        defaultValue: gatewayRuntimeDefaults.port, help: "The gateway's WebSocket port."),
            WizardField(key: "api-port", label: "REST API port", kind: .text(placeholder: gatewayRuntimeDefaults.apiPort),
                        defaultValue: gatewayRuntimeDefaults.apiPort,
                        help: "The gateway's REST API port, which hooks and this app call."),
            WizardField(key: "token", label: "Auth token", kind: .secure(placeholder: "Stored via hidden stdin, never argv"),
                        help: "When supplied, the token is persisted with `keys set OPENCLAW_GATEWAY_TOKEN` through stdin."),
            WizardField(key: "ssm-param", label: "SSM parameter", kind: .text(placeholder: "optional parameter")),
            WizardField(key: "ssm-region", label: "SSM region", kind: .text(placeholder: "us-east-1")),
            WizardField(key: "ssm-profile", label: "SSM profile", kind: .text(placeholder: "optional profile")),
            WizardField(key: "verify", label: "Verify after setup", kind: .bool, defaultValue: "yes"),
        ]
    )

    /// tui/panels/setup.py wizard_form_defs (GATEWAY, GAP-1473): the form
    /// starts from the configured gateway — gateway.host / gateway.port /
    /// gateway.api_port, or the loader default where config.yaml omits the
    /// key — never from a fixed localhost / 9090 / 9099. A port of 0 is unset
    /// (_cfg_port).
    static func gatewayLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        var out = [
            "host": gatewayRuntimeDefaults.host,
            "port": gatewayRuntimeDefaults.port,
            "api-port": gatewayRuntimeDefaults.apiPort,
        ]
        if let host = raw["gateway.host"]?.string?.trimmingCharacters(in: .whitespaces), !host.isEmpty {
            out["host"] = host
        }
        for (field, path) in [("port", "gateway.port"), ("api-port", "gateway.api_port")] {
            guard let configured = raw[path]?.string?.trimmingCharacters(in: .whitespaces), !configured.isEmpty else { continue }
            if configured != "0" { out[field] = configured }
        }
        return out
    }

    static func gatewayValidation(_ v: [String: String]) -> String? {
        for (key, label) in [("port", "WebSocket port"), ("api-port", "REST API port")] {
            let text = value(v, key)
            if !text.isEmpty, Int(text).map({ (1...65535).contains($0) }) != true {
                return "\(label) must be a port between 1 and 65535."
            }
        }
        return nil
    }

    // MARK: Guardrail wizard (tui/panels/setup.py _guardrail_wizard_fields_for)

    static let guardrailScopeConnector = "selected-connector"
    static let guardrailScopeGlobal = "global-all-active"
    static let guardrailRulePacks = ["default", "strict", "permissive"]
    /// The detection strategies that turn the LLM judge on.
    static let guardrailJudgeStrategies = ["regex_judge", "judge_first"]
    /// cli_choices.REGIONAL_PROVIDERS plus "custom": the providers whose form
    /// shows the TLS group (setup.py _provider_regional_or_custom).
    static let regionalOrCustomProviders = ["bedrock", "vertex_ai", "azure", "custom"]
    /// cli_choices.BEDROCK_AUTH_MODES / VERTEX_AUTH_MODES / AZURE_AUTH_MODES.
    static let bedrockAuthModes = ["api_key", "iam_credentials", "profile", "instance_role"]
    static let vertexAuthModes = ["service_account", "adc", "workload_identity"]
    static let azureAuthModes = ["api_key", "managed_identity"]
    /// cli_choices.GUARDRAIL_JUDGE_INHERIT_PATHS (`setup guardrail --inherit-from`).
    static let guardrailJudgeInheritPaths = ["", "guardrail", "scanners.skill", "scanners.mcp", "scanners.plugin"]
    static let hiltSeverities = ["HIGH", "MEDIUM", "LOW", "CRITICAL"]

    /// The TUI Guardrail form. Scope decides what a Run may touch:
    /// selected-connector changes one connector's policy (mode, rule pack,
    /// block message, approval), global-all-active the settings every active
    /// connector shares. Every field opens on the configured value and is
    /// sent only when changed, so an untouched Run rewrites nothing.
    private static let guardrail = WizardDefinition(
        id: "guardrail", title: "Guardrail", icon: "shield.checkered",
        blurb: "Configure guardrail mode, scanners, detection strategy, judge, and human approval — for one connector or for every active connector.",
        baseArgs: ["setup", "guardrail"], // unused — the builder supplies the full argv
        validation: guardrailValidation,
        liveDefaults: guardrailLiveDefaults,
        baselineCommandBuilder: guardrailCommands,
        dependentDefaults: (drivers: ["scope", "connector"], seed: guardrailConnectorSeed),
        derivedValues: guardrailDerivedValues,
        fields: guardrailFields
    )

    static let guardrailFields: [WizardField] = {
        typealias Rule = (key: String, equals: [String])
        let global: Rule = (key: "scope", equals: [guardrailScopeGlobal])
        let judge: Rule = (key: "judge-group", equals: ["yes"])
        let bedrock: Rule = (key: "judge-provider", equals: ["bedrock"])
        let vertex: Rule = (key: "judge-provider", equals: ["vertex_ai", "vertex"])
        let azure: Rule = (key: "judge-provider", equals: ["azure"])
        let tls: Rule = (key: "judge-provider", equals: regionalOrCustomProviders)
        // Runtime 1.0.x options: hidden on an older or unknown runtime.
        func text(_ key: String, _ label: String, _ placeholder: String = "optional", when: Rule? = nil,
                  when2: Rule? = nil, when3: Rule? = nil, help: String = "") -> WizardField {
            WizardField(key: key, label: label, kind: .text(placeholder: placeholder), visibleWhen: when,
                        visibleWhen2: when2, visibleWhen3: when3, help: help, minimumRuntimeMajor: 1)
        }
        return [
            WizardField(key: "scope", label: "Scope", kind: .choice(options: [guardrailScopeConnector, guardrailScopeGlobal]),
                        defaultValue: guardrailScopeGlobal,
                        help: "Change one connector's policy, or the settings shared by every protected agent."),
            WizardField(key: "connector", label: "Connector", kind: .choice(options: [""] + connectors),
                        visibleWhen: (key: "connector-target", equals: ["yes"]),
                        help: "The connector whose policy this changes (on a first setup, also the one set up)."),
            WizardField(key: "mode", label: "Mode", kind: .choice(options: ["observe", "action"]),
                        defaultValue: guardrailRuntimeDefaults.mode,
                        help: "observe only logs what the policy would block; action blocks it."),
            WizardField(key: "scanner-mode", label: "Scanner mode", kind: .choice(options: ["local", "remote", "both"]),
                        defaultValue: guardrailRuntimeDefaults.scannerMode, visibleWhen: global,
                        help: "Where scans run: on this machine, in the Cisco AI Defense cloud, or both."),
            WizardField(key: "port", label: "Proxy port", kind: .text(placeholder: guardrailRuntimeDefaults.port),
                        defaultValue: guardrailRuntimeDefaults.port, visibleWhen: global,
                        help: "The guardrail proxy port.", minimumRuntimeMajor: 1),
            WizardField(key: "detection-strategy", label: "Detection strategy",
                        kind: .choice(options: ["regex_only", "regex_judge", "judge_first"]), defaultValue: "regex_only",
                        visibleWhen: global,
                        help: "Rule/regex scanning is the baseline; regex_judge and judge_first turn the LLM judge on."),
            WizardField(key: "rule-pack", label: "Rule pack", kind: .choice(options: guardrailRulePacks), defaultValue: "default",
                        help: "A custom pack stays as it is unless you pick a preset; register custom packs with `defenseclaw guardrail use-pack`."),
            WizardField(key: "block-message", label: "Block message", kind: .text(placeholder: "optional message"),
                        help: "Custom message for the selected connector, or every connector in global scope."),

            // LLM Judge (global scope, a judge strategy).
            WizardField(key: "judge-provider", label: "Judge provider", kind: .choice(options: llmProviders),
                        defaultValue: "bedrock", visibleWhen: judge,
                        help: "Sent with the model as --judge-model provider/model."),
            WizardField(key: "judge-model", label: "Judge model", kind: .text(placeholder: "model id"), visibleWhen: judge),
            text("judge-api-key-env", "Judge API key env", "env var NAME", when: judge,
                 help: "Env var NAME holding the judge's API key; store the value with Setup > Credentials."),
            text("judge-api-base", "Judge API base URL", "optional endpoint", when: judge),
            text("judge-instance-name", "Judge instance name", when: judge,
                 help: "Custom-provider instance for the judge (optional)."),
            WizardField(key: "llm-role", label: "LLM role", kind: .choice(options: ["judge_only", "judge_and_agent"]),
                        defaultValue: "judge_only", visibleWhen: judge,
                        help: "judge_only: hook connectors; judge_and_agent: proxy connectors.", minimumRuntimeMajor: 1),
            WizardField(key: "inherit-from", label: "Inherit from", kind: .choice(options: guardrailJudgeInheritPaths),
                        visibleWhen: judge, help: "Copy a sibling LLM block onto the judge before flags (optional).",
                        minimumRuntimeMajor: 1),

            WizardField(key: "judge-bedrock-region", label: "Judge AWS region", kind: .text(placeholder: "us-east-1"),
                        visibleWhen: judge, visibleWhen2: bedrock, minimumRuntimeMajor: 1),
            WizardField(key: "judge-bedrock-auth-mode", label: "Judge Bedrock auth", kind: .choice(options: bedrockAuthModes),
                        defaultValue: "api_key", visibleWhen: judge, visibleWhen2: bedrock, minimumRuntimeMajor: 1),
            text("judge-bedrock-access-key-env", "Judge AWS access-key env", "AWS_ACCESS_KEY_ID", when: judge, when2: bedrock,
                 when3: (key: "judge-bedrock-auth-mode", equals: ["iam_credentials"])),
            text("judge-bedrock-secret-key-env", "Judge AWS secret-key env", "AWS_SECRET_ACCESS_KEY", when: judge, when2: bedrock,
                 when3: (key: "judge-bedrock-auth-mode", equals: ["iam_credentials"])),
            text("judge-bedrock-session-token-env", "Judge AWS session-token env", "AWS_SESSION_TOKEN", when: judge, when2: bedrock,
                 when3: (key: "judge-bedrock-auth-mode", equals: ["iam_credentials"])),
            text("judge-bedrock-profile-name", "Judge AWS profile name", "default", when: judge, when2: bedrock,
                 when3: (key: "judge-bedrock-auth-mode", equals: ["profile"])),
            text("judge-bedrock-inference-profile", "Judge inference profile", "us.", when: judge, when2: bedrock),
            text("judge-bedrock-deployment", "Judge Bedrock aliases", "alias=model-id,fast=model-id", when: judge, when2: bedrock,
                 help: "alias=model-id pairs, comma-separated."),

            text("judge-vertex-project-id", "Judge Vertex project ID", "gcp-project", when: judge, when2: vertex),
            text("judge-vertex-region", "Judge Vertex region", "us-central1", when: judge, when2: vertex),
            WizardField(key: "judge-vertex-auth-mode", label: "Judge Vertex auth", kind: .choice(options: [""] + vertexAuthModes),
                        visibleWhen: judge, visibleWhen2: vertex, minimumRuntimeMajor: 1),
            text("judge-vertex-service-account-json-env", "Judge service-account JSON env", "GOOGLE_APPLICATION_CREDENTIALS",
                 when: judge, when2: vertex),

            text("judge-azure-endpoint", "Judge Azure endpoint", "https://name.openai.azure.com", when: judge, when2: azure),
            text("judge-azure-api-version", "Judge Azure API version", "2024-10-21", when: judge, when2: azure),
            WizardField(key: "judge-azure-auth-mode", label: "Judge Azure auth", kind: .choice(options: [""] + azureAuthModes),
                        visibleWhen: judge, visibleWhen2: azure, minimumRuntimeMajor: 1),
            text("judge-azure-deployment-alias", "Judge Azure deployment aliases", "model=deployment", when: judge, when2: azure,
                 help: "model=deployment pairs, comma-separated."),

            text("judge-tls-ca-cert-file", "Judge TLS CA cert file", "/path/to/ca.pem", when: judge, when2: tls,
                 help: "PEM CA bundle for self-signed judge endpoints."),
            WizardField(key: "judge-insecure-skip-verify", label: "Disable judge TLS verification", kind: .flagOnly,
                        defaultValue: "no", visibleWhen: judge, visibleWhen2: tls,
                        help: "Lab use only.", minimumRuntimeMajor: 1),

            WizardField(key: "human-approval", label: "Human approval", kind: .bool, defaultValue: "no",
                        help: "Ask before risky tool calls (HITL), for the selected connector or globally.",
                        minimumRuntimeMajor: 1),
            WizardField(key: "hilt-min-severity", label: "Approval minimum severity", kind: .choice(options: hiltSeverities),
                        defaultValue: "HIGH", help: "Lowest finding severity that asks for approval.", minimumRuntimeMajor: 1),
            WizardField(key: "restart", label: "Restart after", kind: .bool, defaultValue: "yes",
                        help: _restartHelp, minimumRuntimeMajor: 1),
            WizardField(key: "disable", label: "Turn off inspection", kind: .flagOnly, defaultValue: "no",
                        help: "Turns inspection off for the selected connector or all connectors in global scope. To block agents, use Emergency Stop (runtime 1.0.14+).",
                        minimumRuntimeMajor: 1),
        ]
    }()

    private static let _restartHelp = "Restart the gateway so the change takes effect now."

    /// The scope a form value names; a form without one is the field's
    /// default (global), which a single-connector install opens on.
    static func guardrailScope(_ v: [String: String]) -> String {
        value(v, "scope") == guardrailScopeConnector ? guardrailScopeConnector : guardrailScopeGlobal
    }

    /// The active roster the form opened with (guardrailLiveDefaults).
    static func guardrailActiveConnectors(_ v: [String: String]) -> [String] {
        csvValues(v, "active-connectors")
    }

    /// Visibility drivers the field rules cannot express: the Connector row
    /// shows in connector scope, or in global scope on a single-connector
    /// install (setup.py connector_or_bootstrap_target); the judge group in
    /// global scope with a judge strategy (j_strategy).
    static func guardrailDerivedValues(_ v: [String: String]) -> [String: String] {
        let global = guardrailScope(v) == guardrailScopeGlobal
        let multi = guardrailActiveConnectors(v).count > 1
        return [
            "connector-target": (!global || !multi) ? "yes" : "no",
            "judge-group": global && guardrailJudgeStrategies.contains(value(v, "detection-strategy")) ? "yes" : "no",
        ]
    }

    /// The choices a form row offers for the current values. setup.py
    /// _guardrail_connector_choices: a populated multi-connector roster is
    /// authoritative, so a Guardrail form may only target its active
    /// members; a fresh or single-connector install keeps the full catalog.
    static func choiceOptions(wizardID: String, fieldKey: String, options: [String], values: [String: String]) -> [String] {
        guard wizardID == "guardrail", fieldKey == "connector" else { return options }
        let active = guardrailActiveConnectors(values)
        guard active.count > 1 else { return options }
        return options.filter { $0.isEmpty || active.contains($0) }
    }

    /// connector_paths.normalize: trimmed, lowercased, claude-code aliases folded.
    static func normalizedConnector(_ name: String?) -> String {
        let text = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["claude-code", "claude_code"].contains(text) ? "claudecode" : text
    }

    /// setup.py _active_connector_names_for_setup over config.yaml: the
    /// guardrail.connectors roster (normalized, sorted), else the single
    /// configured connector, else none.
    static func activeConnectorNames(_ raw: YAMLNode) -> [String] {
        let roster = Set((raw["guardrail.connectors"]?.mapping ?? [:]).keys.map(normalizedConnector).filter { !$0.isEmpty })
        if !roster.isEmpty { return roster.sorted() }
        let single = normalizedConnector(raw["guardrail.connector"]?.string ?? raw["claw.mode"]?.string)
        return single.isEmpty ? [] : [single]
    }

    /// guardrail.connectors.<connector>, matched as setup.py
    /// _effective_guardrail_value does (case, "-" and "_" ignored).
    private static func guardrailConnectorBlock(_ raw: YAMLNode, _ connector: String) -> YAMLNode? {
        func folded(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespaces).lowercased()
                .replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
        }
        let wanted = folded(connector)
        guard !wanted.isEmpty else { return nil }
        return (raw["guardrail.connectors"]?.mapping ?? [:]).first { folded($0.key) == wanted }?.value
    }

    /// The connector-scoped fields as the selected scope and connector use
    /// them now (GuardrailConfig.effective_mode / effective_rule_pack /
    /// effective_block_message / effective_hilt): the connector's own value
    /// in connector scope, else the global one. Re-run when Scope or
    /// Connector changes, so one connector's policy never carries to another.
    static func guardrailConnectorSeed(_ raw: YAMLNode, _ v: [String: String]) -> [String: String] {
        let connector = guardrailScope(v) == guardrailScopeConnector ? value(v, "connector") : ""
        let block = guardrailConnectorBlock(raw, connector)
        func own(_ key: String) -> String {
            block?[key]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        }
        func global(_ key: String) -> String {
            raw["guardrail.\(key)"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        }
        var out: [String: String] = [:]

        let mode = (own("mode").nonEmpty ?? global("mode")).lowercased()
        out["mode"] = ["observe", "action"].contains(mode) ? mode : guardrailRuntimeDefaults.mode

        // config_version 9 names the pack; a v8 file carries its folder.
        var pack = own("rule_pack").nonEmpty ?? global("rule_pack")
        if pack.isEmpty, let directory = raw["guardrail.rule_pack_dir"]?.string {
            pack = (directory as NSString).lastPathComponent
        }
        if pack.isEmpty {
            out["rule-pack"] = "default"
        } else if guardrailRulePacks.contains(pack.lowercased()) {
            out["rule-pack"] = pack.lowercased()
        } else {
            // Shown, never sent: `--rule-pack` takes the presets only.
            out["rule-pack"] = "custom (\(pack))"
        }

        out["block-message"] = own("block_message").nonEmpty ?? global("block_message")

        // A connector's hilt block, when present, fully replaces the global one.
        let hilt = block?["hilt"] ?? raw["guardrail.hilt"]
        out["human-approval"] = hilt?["enabled"]?.bool == true ? "yes" : "no"
        out["hilt-min-severity"] = (hilt?["min_severity"]?.string?.trimmingCharacters(in: .whitespaces).uppercased()).flatMap(\.nonEmpty) ?? "HIGH"
        return out
    }

    /// The strategy the form opens on (setup.py _guardrail_wizard_fields_for):
    /// guardrail.detection_strategy, shown as regex_only while no judge model
    /// is set and the judge is off. Unlike the TUI the form never opens on a
    /// strategy other than the configured one, so an untouched Run sends none.
    static func guardrailStrategySeed(_ raw: YAMLNode) -> String {
        var strategy = raw["guardrail.detection_strategy"]?.string?.trimmingCharacters(in: .whitespaces).lowercased()
            ?? guardrailRuntimeDefaults.detectionStrategy
        let judgeModel = raw["guardrail.judge.llm.model"]?.string ?? raw["guardrail.judge.model"]?.string ?? ""
        if judgeModel.isEmpty, guardrailJudgeStrategies.contains(strategy), raw["guardrail.judge.enabled"]?.bool != true {
            strategy = "regex_only"
        }
        return strategy
    }

    static func guardrailLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        // Prefill from live config so an apply with untouched fields never
        // silently downgrades posture or targets the wrong connector.
        var out: [String: String] = [:]
        let active = activeConnectorNames(raw)
        out["active-connectors"] = active.joined(separator: ",")
        // _guardrail_default_scope: a selected-connector form only when a
        // real fleet exists.
        out["scope"] = active.count > 1 ? guardrailScopeConnector : guardrailScopeGlobal

        let roster = Set((raw["guardrail.connectors"]?.mapping ?? [:]).keys.map(normalizedConnector).filter { !$0.isEmpty })
        var connector = ""
        if roster.count > 1 {
            connector = "" // multi-connector installs start blank: the target stays explicit
        } else if let only = roster.first, connectors.contains(only) {
            connector = only
        } else {
            let configured = normalizedConnector(raw["guardrail.connector"]?.string ?? raw["claw.mode"]?.string)
            if connectors.contains(configured) { connector = configured }
        }
        out["connector"] = connector

        out["scanner-mode"] = configuredScannerMode(raw)
        if let port = raw["guardrail.port"]?.string?.trimmingCharacters(in: .whitespaces), !port.isEmpty, port != "0" {
            out["port"] = port
        } else {
            out["port"] = guardrailRuntimeDefaults.port
        }
        out["detection-strategy"] = guardrailStrategySeed(raw)

        // Judge: guardrail.judge.llm.model, else the legacy guardrail.judge.model,
        // else the unified llm block (what the judge inherits).
        var provider = "bedrock"
        var model = ""
        if let judge = (raw["guardrail.judge.llm.model"]?.string ?? raw["guardrail.judge.model"]?.string)?.trimmingCharacters(in: .whitespaces),
           !judge.isEmpty {
            if let slash = judge.firstIndex(of: "/") {
                provider = String(judge[..<slash])
                model = String(judge[judge.index(after: slash)...])
            } else {
                model = judge
                provider = raw["guardrail.judge.llm.provider"]?.string ?? provider
            }
        } else if let unified = raw["llm.model"]?.string {
            model = unified
            provider = raw["llm.provider"]?.string ?? provider
        }
        out["judge-provider"] = provider
        out["judge-model"] = model
        out["judge-api-key-env"] = raw["guardrail.judge.llm.api_key_env"]?.string ?? raw["guardrail.judge.api_key_env"]?.string
            ?? raw["llm.api_key_env"]?.string ?? ""
        out["judge-api-base"] = raw["guardrail.judge.llm.base_url"]?.string ?? raw["guardrail.judge.api_base"]?.string
            ?? raw["llm.base_url"]?.string ?? ""
        out["judge-bedrock-region"] = raw["guardrail.judge.llm.bedrock.region"]?.string ?? ""
        if let auth = raw["guardrail.judge.llm.bedrock.auth_mode"]?.string?.lowercased(), bedrockAuthModes.contains(auth) {
            out["judge-bedrock-auth-mode"] = auth
        }
        // guardrail.judge.hook_connectors: empty or "*" is the gate a named
        // connector would narrow (setup.py _build_guardrail_setup_args).
        var gate: [String] = []
        if case .sequence(let items)? = raw["guardrail.judge.hook_connectors"] {
            gate = items.compactMap { $0.string?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        out["judge-hook-gate"] = gate.isEmpty || gate == ["*"] ? "open" : "listed"

        out.merge(guardrailConnectorSeed(raw, out)) { _, seeded in seeded }
        return out
    }

    /// setup.py _build_guardrail_setup_args. Connector scope is an allow-list
    /// (--connector, --mode, --rule-pack, --block-message, approval,
    /// --restart): the scanner, port, strategy and judge flags of the global
    /// form can never ride along. Global scope names no connector on a
    /// multi-connector install, so its all-active effect is explicit. A field
    /// left at the value it opened on emits nothing (`setup guardrail` keeps
    /// every omitted setting).
    static func guardrailCommands(_ v: [String: String], _ opened: [String: String]) -> [[String]] {
        let resolved = v.merging(guardrailDerivedValues(v)) { _, computed in computed }
        let shown = Set(guardrailFields.filter { isVisible($0, values: resolved) }.map(\.key))
        let connectorScope = guardrailScope(v) == guardrailScopeConnector
        let selected = shown.contains("connector") ? normalizedConnector(value(v, "connector")) : ""
        let connector = connectors.contains(selected) ? selected : "" // static allowlist before argv
        let restartOff = value(v, "restart", "yes") == "no"

        if shown.contains("disable"), yes(v, "disable") {
            var args = ["guardrail", "disable", "--yes"]
            if connectorScope, !connector.isEmpty { args += ["--connector", connector] }
            if restartOff { args.append("--no-restart") }
            return [args]
        }

        func openedValue(_ key: String) -> String {
            if let text = opened[key] { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
            return guardrailFields.first { $0.key == key }?.defaultValue ?? ""
        }
        /// The field's value when it shows and differs from what it opened on.
        func changed(_ key: String) -> String? {
            guard shown.contains(key) else { return nil }
            let current = value(v, key)
            return current == openedValue(key) ? nil : current
        }
        func set(_ key: String) -> String? {
            guard shown.contains(key) else { return nil }
            return value(v, key).nonEmpty
        }

        var args = ["setup", "guardrail", "--non-interactive"]
        if !connector.isEmpty { args += ["--connector", connector] }
        if let mode = changed("mode"), !mode.isEmpty { args += ["--mode", mode] }
        if let scanner = changed("scanner-mode"), !scanner.isEmpty { args += ["--scanner-mode", scanner] }
        if let port = changed("port"), !port.isEmpty { args += ["--port", port] }
        var strategy = ""
        if let picked = changed("detection-strategy"), !picked.isEmpty {
            strategy = picked
            args += ["--detection-strategy", picked]
        }
        if let pack = changed("rule-pack"), guardrailRulePacks.contains(pack) { args += ["--rule-pack", pack] }
        // An emptied message is sent too: it restores the default text.
        if let message = changed("block-message") { args += ["--block-message", message] }

        for key in ["judge-api-key-env", "judge-api-base"] {
            if let text = changed(key), !text.isEmpty { args += ["--\(key)", text] }
        }
        if let instance = set("judge-instance-name") { args += ["--judge-instance-name", instance] }
        if let role = changed("llm-role"), !role.isEmpty { args += ["--llm-role", role] }
        if let source = set("inherit-from") { args += ["--inherit-from", source] }
        for key in ["judge-bedrock-region", "judge-bedrock-auth-mode"] {
            if let text = changed(key), !text.isEmpty { args += ["--\(key)", text] }
        }
        for key in ["judge-bedrock-access-key-env", "judge-bedrock-secret-key-env", "judge-bedrock-session-token-env",
                    "judge-bedrock-profile-name", "judge-bedrock-inference-profile"] {
            if let text = set(key) { args += ["--\(key)", text] }
        }
        if shown.contains("judge-bedrock-deployment") {
            appendCSV(v, "judge-bedrock-deployment", flag: "--judge-bedrock-deployment", to: &args)
        }
        for key in ["judge-vertex-project-id", "judge-vertex-region", "judge-vertex-auth-mode",
                    "judge-vertex-service-account-json-env", "judge-azure-endpoint", "judge-azure-api-version",
                    "judge-azure-auth-mode"] {
            if let text = set(key) { args += ["--\(key)", text] }
        }
        if shown.contains("judge-azure-deployment-alias") {
            appendCSV(v, "judge-azure-deployment-alias", flag: "--judge-azure-deployment-alias", to: &args)
        }
        if let bundle = set("judge-tls-ca-cert-file") { args += ["--judge-tls-ca-cert-file", bundle] }
        if shown.contains("judge-insecure-skip-verify"), yes(v, "judge-insecure-skip-verify") {
            args.append("--judge-insecure-skip-verify")
        }

        // --human-approval is tri-state on the CLI (unset keeps the saved
        // policy), so the explicit form is sent only for a changed toggle.
        if let approval = changed("human-approval") {
            args.append(approval == "yes" ? "--human-approval" : "--no-human-approval")
        }
        if let severity = changed("hilt-min-severity"), !severity.isEmpty { args += ["--hilt-min-severity", severity] }
        if shown.contains("restart"), restartOff { args.append("--no-restart") }

        // Provider and model travel as one --judge-model provider/model.
        var judgeModelSent = false
        if shown.contains("judge-model") {
            let provider = value(v, "judge-provider")
            let model = value(v, "judge-model")
            if provider != openedValue("judge-provider") || model != openedValue("judge-model"), !model.isEmpty {
                args += ["--judge-model", provider.isEmpty ? model : "\(provider)/\(model)"]
                judgeModelSent = true
            }
        }
        // On a one-connector install the global scope still names the
        // connector, and a named connector alone gets the judge. Global means
        // every active connector, including ones added later, so say so —
        // unless the operator already listed the judge's connectors.
        if !connectorScope, !connector.isEmpty,
           guardrailJudgeStrategies.contains(strategy) || judgeModelSent,
           value(v, "judge-hook-gate", "open") == "open" {
            args += ["--judge-hook-connectors", "all"]
        }
        return [args]
    }

    static func guardrailValidation(_ v: [String: String]) -> String? {
        let resolved = v.merging(guardrailDerivedValues(v)) { _, computed in computed }
        if resolved["connector-target"] == "yes" {
            let connector = normalizedConnector(value(v, "connector"))
            if connector.isEmpty { return "Choose the connector whose guardrail settings should be updated." }
            guard connectors.contains(connector) else { return "Unsupported connector: \(connector)." }
            // setup.py _guardrail_connector_selection_error: a populated
            // multi-connector roster is authoritative.
            let active = guardrailActiveConnectors(v)
            if guardrailScope(v) == guardrailScopeConnector, active.count > 1, !active.contains(connector) {
                return "Connector \(connector) is not active. Active connectors: \(active.joined(separator: ", "))."
            }
        }
        if guardrailScope(v) == guardrailScopeGlobal {
            let port = value(v, "port")
            if !port.isEmpty, Int(port).map({ (1...65535).contains($0) }) != true {
                return "Proxy port must be a port between 1 and 65535."
            }
        }
        return nil
    }

    private static let splunk = WizardDefinition(
        id: "splunk", title: "Splunk", icon: "waveform.path.ecg.rectangle",
        blurb: "Configure Splunk O11y, local logs, or Enterprise HEC pipelines.",
        baseArgs: ["setup", "splunk"], commandBuilder: splunkCommands,
        secretEnvironment: { v in
            var environment: [String: String] = [:]
            let accessToken = value(v, "access-token")
            let hecToken = value(v, "hec-token")
            // Runtime 1.0.4+ reads the click envvars DEFENSECLAW_SETUP_SPLUNK_*
            // (cmd_setup.py): the O11y path still falls back to
            // SPLUNK_ACCESS_TOKEN, but the HEC fallback to
            // DEFENSECLAW_SPLUNK_HEC_TOKEN is gone — only pre-1.0.4 runtimes
            // read it. Export every name a supported runtime reads so the
            // secret stays off argv whichever runtime is selected.
            if !accessToken.isEmpty {
                environment["DEFENSECLAW_SETUP_SPLUNK_ACCESS_TOKEN"] = accessToken
                environment["SPLUNK_ACCESS_TOKEN"] = accessToken
            }
            if !hecToken.isEmpty {
                environment["DEFENSECLAW_SETUP_SPLUNK_HEC_TOKEN"] = hecToken
                environment["DEFENSECLAW_SPLUNK_HEC_TOKEN"] = hecToken
            }
            return environment
        },
        validation: splunkValidation,
        fields: [
            WizardField(key: "mode", label: "Pipeline", kind: .choice(options: ["splunk-o11y", "local-docker", "enterprise", "custom"]),
                        defaultValue: "splunk-o11y",
                        help: "custom: choose any combination of the three pipelines below.",
                        legacyKind: .choice(options: ["splunk-o11y", "local-docker", "enterprise"])),
            WizardField(key: "enable-o11y", label: "Enable O11y", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "mode", equals: ["custom"])),
            WizardField(key: "enable-logs", label: "Enable local logs (Docker)", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "mode", equals: ["custom"])),
            WizardField(key: "enable-enterprise", label: "Enable Enterprise HEC", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "mode", equals: ["custom"])),
            WizardField(key: "realm", label: "O11y realm", kind: .text(placeholder: "us1"), visibleWhen: (key: "mode", equals: ["splunk-o11y", "custom"])),
            WizardField(key: "access-token", label: "Access token", kind: .secure(placeholder: "O11y token"), visibleWhen: (key: "mode", equals: ["splunk-o11y", "custom"])),
            WizardField(key: "app-name", label: "App name", kind: .text(placeholder: "defenseclaw"),
                        visibleWhen: (key: "mode", equals: ["splunk-o11y", "custom"]),
                        help: "OTEL service name; blank keeps defenseclaw.", minimumRuntimeMajor: 1),
            WizardField(key: "hec-endpoint", label: "HEC endpoint", kind: .text(placeholder: "https://host:8088"), visibleWhen: (key: "mode", equals: ["enterprise", "custom"])),
            WizardField(key: "hec-token", label: "HEC token", kind: .secure(placeholder: "HEC token"), visibleWhen: (key: "mode", equals: ["enterprise", "custom"])),
            // 1.0.7 probes the HEC endpoint before saving and saves nothing
            // when the probe fails (exit 1); --skip-test saves without it.
            WizardField(key: "skip-test", label: "Skip the live HEC probe", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "mode", equals: ["enterprise", "custom"]),
                        help: "setup splunk --enterprise probes the HEC endpoint first and saves nothing when the probe fails; --skip-test saves without it."),
            // Blank keeps the pipeline's own default (the local and the
            // enterprise pipeline differ), so nothing is sent for it.
            WizardField(key: "index", label: "HEC index", kind: .text(placeholder: "defenseclaw_local (local) / defenseclaw (enterprise)"),
                        visibleWhen: (key: "mode", equals: ["local-docker", "enterprise", "custom"]), minimumRuntimeMajor: 1),
            WizardField(key: "source", label: "HEC source", kind: .text(placeholder: "defenseclaw"),
                        visibleWhen: (key: "mode", equals: ["local-docker", "enterprise", "custom"]), minimumRuntimeMajor: 1),
            WizardField(key: "sourcetype", label: "HEC sourcetype", kind: .text(placeholder: "defenseclaw:json (local) / _json (enterprise)"),
                        visibleWhen: (key: "mode", equals: ["local-docker", "enterprise", "custom"]), minimumRuntimeMajor: 1),
            WizardField(key: "accept-splunk-license", label: "Accept Splunk license", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "mode", equals: ["local-docker", "custom"])),
            // O11y signal switches: sent only when changed from the form's
            // defaults, so an untouched Run keeps the configured export.
            WizardField(key: "traces", label: "Export traces", kind: .bool, defaultValue: "yes", visibleWhen: (key: "mode", equals: ["splunk-o11y", "custom"])),
            WizardField(key: "metrics", label: "Export metrics", kind: .bool, defaultValue: "yes", visibleWhen: (key: "mode", equals: ["splunk-o11y", "custom"])),
            WizardField(key: "logs-export", label: "Export logs", kind: .bool, defaultValue: "no", visibleWhen: (key: "mode", equals: ["splunk-o11y", "custom"])),
            WizardField(key: "apply-dashboards", label: "Apply dashboards after", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "mode", equals: ["splunk-o11y", "custom"]),
                        help: "Then runs `setup splunk dashboards apply --yes` (Splunk O11y dashboards).", minimumRuntimeMajor: 1),
            WizardField(key: "disable", label: "Disable the selected pipeline(s) instead", kind: .flagOnly, defaultValue: "no",
                        help: "Sends --disable for the chosen pipeline(s).", minimumRuntimeMajor: 1),
        ]
    )

    /// The pipelines a Splunk form selects: the Pipeline choice, or in
    /// custom mode any combination (setup.py splunk_wizard_fields).
    private static func splunkPipelines(_ v: [String: String]) -> (o11y: Bool, logs: Bool, enterprise: Bool) {
        switch value(v, "mode", "splunk-o11y") {
        case "local-docker": (false, true, false)
        case "enterprise": (false, false, true)
        case "custom": (yes(v, "enable-o11y"), yes(v, "enable-logs"), yes(v, "enable-enterprise"))
        default: (true, false, false)
        }
    }

    static func splunkValidation(_ v: [String: String]) -> String? {
        let pipelines = splunkPipelines(v)
        if !pipelines.o11y, !pipelines.logs, !pipelines.enterprise { return "Choose at least one Splunk pipeline." }
        if pipelines.logs, !yes(v, "disable"), !yes(v, "accept-splunk-license") {
            return "Local Docker mode requires accepting the Splunk license."
        }
        return nil
    }

    private static let observability = WizardDefinition(
        id: "observability", title: "Observability", icon: "chart.xyaxis.line",
        blurb: "Add, list, enable, disable, remove, or test OTel and audit destinations.",
        baseArgs: ["setup", "observability"], commandBuilder: observabilityCommands,
        secretEnvironment: { v in
            let token = value(v, "token")
            return token.isEmpty ? [:] : ["DEFENSECLAW_SETUP_OBSERVABILITY_TOKEN": token]
        },
        validation: observabilityValidation,
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["add", "list", "enable", "disable", "remove", "test"]), defaultValue: "add"),
            WizardField(key: "preset", label: "Destination", kind: .choice(options: ["local-otlp", "otlp", "splunk-o11y", "splunk-hec", "splunk-enterprise", "datadog", "honeycomb", "newrelic", "grafana-cloud", "galileo", "webhook"]), defaultValue: "local-otlp", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "name", label: "Destination name", kind: .text(placeholder: "name"), visibleWhen: (key: "action", equals: ["add", "enable", "disable", "remove", "test"])),
            WizardField(key: "enabled", label: "Enable destination", kind: .bool, defaultValue: "yes", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "signals-o11y", label: "Signals", kind: .text(placeholder: "traces,metrics"), defaultValue: "traces,metrics", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-o11y"])),
            WizardField(key: "signals-galileo", label: "Signals", kind: .choice(options: ["traces"]), defaultValue: "traces", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["galileo"])),
            WizardField(key: "signals-general", label: "Signals", kind: .text(placeholder: "traces,metrics,logs"), defaultValue: "traces,metrics,logs", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["local-otlp", "otlp", "datadog", "honeycomb", "newrelic", "grafana-cloud"])),
            WizardField(key: "realm", label: "Splunk realm", kind: .text(placeholder: "us1"), defaultValue: "us1", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-o11y"])),
            WizardField(key: "site", label: "Datadog site", kind: .text(placeholder: "us5"), defaultValue: "us5", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["datadog"])),
            WizardField(key: "region", label: "Region / zone", kind: .text(placeholder: "us or prod-us-east-0"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["newrelic", "grafana-cloud"])),
            WizardField(key: "dataset", label: "Honeycomb dataset", kind: .text(placeholder: "defenseclaw"), defaultValue: "defenseclaw", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["honeycomb"])),
            WizardField(key: "endpoint", label: "Endpoint", kind: .text(placeholder: "host:port or URL"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-enterprise", "galileo", "otlp"])),
            // 1.0.x no longer opts a Splunk HEC add into private networks by
            // itself (GAP-0208): a collector on this computer or the LAN
            // needs --allow-private-networks (TUI: splunk-hec form field).
            // The runtime accepts the flag for any preset whose endpoint the
            // operator types, so the same toggle covers those.
            WizardField(key: "allow-private-networks", label: "Allow private networks", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "action", equals: ["add"]),
                        visibleWhen2: (key: "preset", equals: ["splunk-hec", "splunk-enterprise", "otlp", "webhook"]),
                        help: "Allow an endpoint on this computer or a private network (a collector you run yourself).",
                        minimumRuntimeMajor: 1),
            WizardField(key: "protocol", label: "OTLP protocol", kind: .choice(options: ["grpc", "http"]), defaultValue: "grpc", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["otlp"])),
            WizardField(key: "project", label: "Galileo project", kind: .text(placeholder: "project name or ID"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["galileo"])),
            WizardField(key: "logstream", label: "Galileo Log stream", kind: .text(placeholder: "default"), defaultValue: "default", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["galileo"])),
            WizardField(key: "host", label: "Splunk HEC host", kind: .text(placeholder: "localhost"), defaultValue: "localhost", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-hec"])),
            WizardField(key: "port", label: "Splunk HEC port", kind: .text(placeholder: "8088"), defaultValue: "8088", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-hec"])),
            WizardField(key: "index", label: "Splunk index", kind: .text(placeholder: "defenseclaw"), defaultValue: "defenseclaw", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-hec", "splunk-enterprise"])),
            WizardField(key: "source", label: "Splunk source", kind: .text(placeholder: "defenseclaw"), defaultValue: "defenseclaw", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-hec", "splunk-enterprise"])),
            WizardField(key: "sourcetype", label: "Splunk sourcetype", kind: .text(placeholder: "_json"), defaultValue: "_json", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-hec", "splunk-enterprise"])),
            WizardField(key: "url", label: "Webhook URL", kind: .text(placeholder: "https://…"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["webhook"])),
            WizardField(key: "method", label: "Webhook method", kind: .choice(options: ["POST", "PUT"]), defaultValue: "POST", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["webhook"])),
            WizardField(key: "verify-tls-hec", label: "Verify HEC TLS", kind: .bool, defaultValue: "yes", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["splunk-hec"])),
            WizardField(key: "verify-tls-webhook", label: "Verify webhook TLS", kind: .bool, defaultValue: "yes", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "preset", equals: ["webhook"])),
            WizardField(key: "token", label: "Token / API key", kind: .secure(placeholder: "optional token"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "dry-run", label: "Preview without writing", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "json", label: "JSON output", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["list"])),
            WizardField(key: "test-timeout", label: "Probe timeout", kind: .text(placeholder: "5"), defaultValue: "5", visibleWhen: (key: "action", equals: ["test"])),
            WizardField(key: "write-probe", label: "Send a content-free probe", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["test"])),
        ]
    )

    private static let webhooks = WizardDefinition(
        id: "webhooks", title: "Webhooks", icon: "link.badge.plus",
        blurb: "Add, inspect, test, enable, disable, or remove alert notifier webhooks.",
        baseArgs: ["setup", "webhook"], commandBuilder: webhookCommands,
        validation: webhookValidation,
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["add", "list", "show", "enable", "disable", "remove", "test"]), defaultValue: "add"),
            WizardField(key: "type", label: "Type", kind: .choice(options: ["slack", "pagerduty", "webex", "generic"]), defaultValue: "slack", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "name", label: "Destination name", kind: .text(placeholder: "name"), visibleWhen: (key: "action", equals: ["add", "show", "enable", "disable", "remove", "test"])),
            WizardField(key: "url", label: "Webhook URL", kind: .text(placeholder: "https://…"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "slack-secret-env", label: "Slack secret env (optional)", kind: .text(placeholder: "optional env var"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "type", equals: ["slack"])),
            WizardField(key: "pagerduty-secret-env", label: "PagerDuty routing-key env", kind: .text(placeholder: "DEFENSECLAW_PD_ROUTING_KEY"), defaultValue: "DEFENSECLAW_PD_ROUTING_KEY", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "type", equals: ["pagerduty"])),
            WizardField(key: "webex-secret-env", label: "Webex bot-token env", kind: .text(placeholder: "DEFENSECLAW_WEBEX_TOKEN"), defaultValue: "DEFENSECLAW_WEBEX_TOKEN", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "type", equals: ["webex"])),
            WizardField(key: "generic-hmac", label: "Sign with HMAC-SHA256", kind: .bool, defaultValue: "yes", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "type", equals: ["generic"])),
            WizardField(key: "generic-secret-env", label: "HMAC secret env", kind: .text(placeholder: "DEFENSECLAW_WEBHOOK_SECRET"), defaultValue: "DEFENSECLAW_WEBHOOK_SECRET", visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "type", equals: ["generic"]), visibleWhen3: (key: "generic-hmac", equals: ["yes"])),
            WizardField(key: "room-id", label: "Webex room ID", kind: .text(placeholder: "room id"), visibleWhen: (key: "action", equals: ["add"]), visibleWhen2: (key: "type", equals: ["webex"])),
            WizardField(key: "enabled", label: "Enable webhook", kind: .bool, defaultValue: "yes", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "min-severity", label: "Minimum severity", kind: .choice(options: ["CRITICAL", "HIGH", "MEDIUM", "LOW", "INFO"]), defaultValue: "HIGH", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "events", label: "Events", kind: .text(placeholder: "block,scan,guardrail,drift,health"), defaultValue: "block,scan,guardrail,drift,health", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "timeout-seconds", label: "Delivery timeout (seconds)", kind: .text(placeholder: "10"), defaultValue: "10", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "cooldown-seconds", label: "Dedup cooldown (seconds)", kind: .text(placeholder: "300; 0 disables"), visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "connector", label: "Connector", kind: .choice(options: ["all"] + connectors), defaultValue: "all", visibleWhen: (key: "action", equals: ["add", "list", "enable", "disable", "remove"])),
            WizardField(key: "dry-run-add", label: "Preview without writing", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "json", label: "JSON output", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["list", "show"])),
            WizardField(key: "test-timeout", label: "Test timeout", kind: .text(placeholder: "5"), defaultValue: "5", visibleWhen: (key: "action", equals: ["test"])),
            WizardField(key: "dry-run-test", label: "Format test payload without delivery", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["test"])),
        ]
    )

    /// Use the runtime's verified installer and setup safeguards, then build
    /// only the selected harness images and check readiness. Installation
    /// consent is visible in the form and exact command review; no blanket
    /// --yes or --restart-gateway bypasses the runtime's additional safeguards.
    private static let sandbox = WizardDefinition(
        id: "sandbox", title: "Sandbox", icon: "cube.transparent",
        blurb: "Set up OpenShell, choose the agents that run sandboxed, build their images, and check sandbox readiness. "
            + "Needs Docker Desktop 29.8 or newer and Homebrew. On a Mac this form keeps sandboxes on OpenShell's docker "
            + "driver (in Docker's Linux VM); the Compute Driver note below says what that changes. "
            + "The first image build downloads about 3 GB and can take many minutes.",
        baseArgs: ["sandbox", "setup"],
        commandBuilder: sandboxCommands,
        validation: sandboxValidation,
        liveDefaults: sandboxLiveDefaults,
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["setup", "doctor"]),
                        defaultValue: "setup",
                        help: "setup: the one-time sandbox setup. doctor: only check this machine."),
        ]
        // One toggle per harness the Go tree runs (SANDBOX_HARNESS_SPECS);
        // an organization's allowed_harnesses hides the others.
        + SandboxHarnessCatalog.specs.map { spec in
            WizardField(key: "harness-\(spec.name)", label: spec.label, kind: .bool,
                        defaultValue: SandboxHarnessCatalog.defaults.contains(spec.name) ? "yes" : "no",
                        visibleWhen: (key: "action", equals: ["setup"]),
                        visibleWhen2: (key: "allow-harness-\(spec.name)", equals: ["yes"]),
                        help: "Run `\(spec.command)` in a sandbox (--harness \(spec.name)).")
        }
        + [
            // Runtime 1.0.x upgrades an installed OpenShell in place under
            // --install-openshell --non-interactive and restarts the gateway
            // (setup.go offerOpenShellUpgrade); the TUI checks it only when
            // `sandbox doctor` reports OpenShell missing. Opt in here.
            WizardField(key: "install-openshell", label: "Install or upgrade OpenShell", kind: .bool,
                        defaultValue: "no", visibleWhen: (key: "action", equals: ["setup"]),
                        help: "Your answers here are the consent: setup runs without asking again. Unchecked, setup "
                            + "configures the OpenShell already installed. Runs as your user."),
            WizardField(key: "mounts", label: "Mount project folder", kind: .bool, defaultValue: "yes",
                        visibleWhen: (key: "action", equals: ["setup"]),
                        help: "Allow sandboxes to mount the folder you launch from (enables bind mounts on your local "
                            + "OpenShell gateway; DefenseClaw mounts only the launch folder and the read-only settings "
                            + "Claude Code and Codex sandboxes need). Off (--no-mounts): no Claude Code or Codex sandbox "
                            + "can start, and other harnesses run on a copy. Turning bind mounts on restarts the "
                            + "OpenShell gateway unless sandboxes are running."),
            // A Mac gateway no Homebrew service runs takes the setting from
            // the environment it was started with, which setup does not
            // change, so it is not asked there.
            WizardField(key: "telemetry-off", label: "OpenShell telemetry off", kind: .bool, defaultValue: "yes",
                        visibleWhen: (key: "action", equals: ["setup"]),
                        visibleWhen2: (key: "openshell-unmanaged", equals: ["no"]),
                        help: "Turn OpenShell's anonymous usage telemetry off (~/.config/openshell/gateway.env, which the "
                            + "Homebrew service reads). Changing it may restart the OpenShell gateway. Turn this off to "
                            + "keep upstream telemetry enabled."),
            WizardField(key: "wrappers", label: "Shell wrappers", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "action", equals: ["setup"]),
                        help: "Make the chosen harnesses' commands (`claude`, `codex`, …) run sandboxed when you type them "
                            + "(a marked block in your shell rc; undo: defenseclaw sandbox disable <harness>)."),
            WizardField(key: "build-images", label: "Build images now", kind: .bool, defaultValue: "yes",
                        visibleWhen: (key: "action", equals: ["setup"]),
                        help: "The first build is about 3 GB. Off: the first run builds them."),
        ]
    )

    /// The harnesses the form sends, in catalog order: on, and allowed by
    /// the organization (a hidden toggle never reaches argv).
    static func sandboxSelectedHarnesses(_ v: [String: String]) -> [String] {
        SandboxHarnessCatalog.specs.map(\.name).filter { name in
            value(v, "allow-harness-\(name)", "yes") == "yes"
                && value(v, "harness-\(name)", SandboxHarnessCatalog.defaults.contains(name) ? "yes" : "no") == "yes"
        }
    }

    static func sandboxCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        func on(_ key: String, _ fallback: String) -> Bool { value(v, key, fallback) == "yes" }
        if value(v, "action", "setup") == "doctor" { return [["sandbox", "doctor"]] }
        var args = ["sandbox", "setup", "--non-interactive"]
        if on("install-openshell", "no") { args.append("--install-openshell") }
        let harnesses = sandboxSelectedHarnesses(v)
        for harness in harnesses { args += ["--harness", harness] }
        if !on("mounts", "yes") { args.append("--no-mounts") }
        // Not asked (and never sent) for a gateway setup cannot reconfigure.
        if value(v, "openshell-unmanaged", "no") != "yes", !on("telemetry-off", "yes") { args.append("--upstream-telemetry") }
        args.append(on("wrappers", "no") ? "--wrappers" : "--no-wrappers")
        // Separate the potentially long build so Activity and progress show
        // which stage failed. WizardSheet stops the sequence on any failure.
        args.append("--skip-images")
        var commands = [args]
        if on("build-images", "yes"), !harnesses.isEmpty {
            commands.append(["sandbox", "image", "build"] + harnesses)
        }
        commands.append(["sandbox", "doctor"])
        return commands
    }

    /// setup.py missing_required_fields (SANDBOX): setup needs a harness.
    static func sandboxValidation(_ values: [String: String]) -> String? {
        guard value(values, "action", "setup") == "setup" else { return nil }
        guard sandboxSelectedHarnesses(values).isEmpty else { return nil }
        let offered = SandboxHarnessCatalog.specs.filter { value(values, "allow-harness-\($0.name)", "yes") == "yes" }
        if offered.isEmpty { return "No harness may run: blocked by your organization's DefenseClaw policy." }
        if offered.count <= 2 { return "Choose at least one harness (\(offered.map(\.label).joined(separator: " or ")))." }
        return "Choose at least one harness (turn one on under Harnesses)."
    }

    /// setup.py sandbox_wizard_fields: the harness toggles open on
    /// sandbox.harnesses (`openshell.harnesses` in a config_version 9 file),
    /// else on setup's defaults — the first harness the organization allows
    /// when it allows neither default. sandbox.admin.allowed_harnesses
    /// (empty: any) decides which toggles are offered at all.
    static func sandboxLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        func names(_ path: String) -> [String] {
            guard case .sequence(let items)? = raw.sandboxValue(path) else { return [] }
            return items.compactMap { $0.string?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let allowed = names("sandbox.admin.allowed_harnesses")
        let offered = SandboxHarnessCatalog.names.filter { allowed.isEmpty || allowed.contains($0) }
        let configured = names("sandbox.harnesses")
        var defaults = offered.filter(SandboxHarnessCatalog.defaults.contains)
        if defaults.isEmpty { defaults = Array(offered.prefix(1)) }
        let selected = configured.isEmpty ? defaults : configured
        var out = ["openshell-unmanaged": "no"]
        for name in SandboxHarnessCatalog.names {
            out["allow-harness-\(name)"] = offered.contains(name) ? "yes" : "no"
            out["harness-\(name)"] = offered.contains(name) && selected.contains(name) ? "yes" : "no"
        }
        return out
    }

    private static let registries = WizardDefinition(
        id: "registries", title: "Registries", icon: "books.vertical",
        blurb: "Add an external skill or MCP catalog and optionally sync and scan it.",
        baseArgs: ["registry", "add"], commandBuilder: registryCommands,
        validation: registryValidation,
        fields: [
            WizardField(key: "id", label: "Source ID", kind: .text(placeholder: "corp-skills"), defaultValue: "corp-skills"),
            WizardField(key: "kind", label: "Kind", kind: .choice(options: ["clawhub", "smithery", "skills_sh", "http_yaml", "http_json", "git", "file"]), defaultValue: "http_yaml"),
            WizardField(key: "content", label: "Content", kind: .choice(options: ["skill", "mcp", "both"]), defaultValue: "skill"),
            WizardField(key: "url", label: "Manifest URL", kind: .text(placeholder: "https://…")),
            WizardField(key: "auth-env", label: "Auth env var", kind: .text(placeholder: "optional env var")),
            WizardField(key: "enabled", label: "Enable source", kind: .bool, defaultValue: "yes"),
            WizardField(key: "sync", label: "Sync after adding", kind: .bool, defaultValue: "yes"),
            WizardField(key: "scan", label: "Scan during sync", kind: .bool, defaultValue: "yes",
                        visibleWhen: (key: "sync", equals: ["yes"]),
                        help: "registry sync scans entries by default; off adds --no-scan."),
        ]
    )

    private static let notificationsRouting = WizardDefinition(
        id: "notification-routing", title: "Notifications Routing", icon: "bell.and.waves.left.and.right",
        blurb: "Route enforced blocks, observe findings, approvals, and source categories.",
        baseArgs: ["setup", "notifications-set"],
        liveDefaults: notificationLiveDefaults,
        baselineCommandBuilder: notificationCommands,
        fields: notificationSlots.map { slot in
            WizardField(key: slot.id, label: slot.label, kind: .bool, defaultValue: slot.fallback, help: slot.help)
        } + [
            WizardField(key: "restart", label: "Restart gateway after changes", kind: .bool, defaultValue: "yes",
                        help: "Restart the gateway so the change takes effect now."),
        ]
    )

    /// setup.py NOTIFICATION_ROUTING_SLOTS: (slot id, label, default state).
    static let notificationSlots: [(id: String, label: String, fallback: String, help: String)] = [
        ("block_enforced", "Block (enforced)", "yes", "Show a desktop notification when a call is blocked."),
        ("block_would_block", "Block (would-block / observe)", "no",
         "Show a desktop notification when observe mode would have blocked a call."),
        ("hitl_approval", "HITL approval", "yes", "Show a desktop notification when an action waits for your approval."),
        ("sources.hook", "Source: hooks", "yes", "Notify about verdicts from agent hooks (Claude Code, Codex, …)."),
        ("sources.guardrail", "Source: guardrail", "yes", "Notify about verdicts from the LLM guardrail."),
        ("sources.asset_policy", "Source: asset policy", "yes", "Notify when a skill or MCP server is blocked by the allow list."),
    ]

    /// setup.py notifications_routing_wizard_fields: each toggle shows the
    /// slot's current state (notifications.<slot>), its default when unset.
    static func notificationLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        var out: [String: String] = [:]
        for slot in notificationSlots {
            let configured = raw["notifications.\(slot.id)"]?.bool
            out[slot.id] = configured.map { $0 ? "yes" : "no" } ?? slot.fallback
        }
        return out
    }

    private static let aiDiscovery = WizardDefinition(
        id: "ai-discovery", title: "AI Discovery", icon: "sparkle.magnifyingglass",
        blurb: "Enable, disable, and tune AI discovery cadence, scope, and privacy.",
        baseArgs: ["agent", "discovery"],
        validation: aiDiscoveryValidation,
        liveDefaults: aiDiscoveryLiveDefaults,
        baselineCommandBuilder: { values, opened in aiDiscoveryCommands(values, false, opened: opened) },
        fields: [
            WizardField(key: "enable", label: "Enable", kind: .bool, defaultValue: "yes"),
            WizardField(key: "mode", label: "Mode", kind: .choice(options: ["passive", "enhanced"]), defaultValue: "enhanced", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "scan-interval-min", label: "Scan interval (minutes)", kind: .text(placeholder: "5"), defaultValue: "5", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "process-interval-s", label: "Process poll (seconds)", kind: .text(placeholder: "60"), defaultValue: "60", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "scan-roots", label: "Scan roots", kind: .text(placeholder: "~"), defaultValue: "~", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "max-files-per-scan", label: "Max files per scan", kind: .text(placeholder: "1000"), defaultValue: "1000", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "max-file-bytes", label: "Max bytes per file", kind: .text(placeholder: "524288"), defaultValue: "524288", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "include-shell-history", label: "Include shell history", kind: .bool, defaultValue: "yes", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "include-package-manifests", label: "Include package manifests", kind: .bool, defaultValue: "yes", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "include-env-var-names", label: "Include env var names", kind: .bool, defaultValue: "yes", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "include-network-domains", label: "Include network domains", kind: .bool, defaultValue: "yes", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "lookup-model-provenance-online", label: "Online model provenance", kind: .bool, defaultValue: "no",
                        visibleWhen: (key: "enable", equals: ["yes"]),
                        help: "Send recovered public model repository IDs to Hugging Face for lineage enrichment. Off by default.",
                        minimumRuntimeMajor: 1),
            WizardField(key: "allow-workspace-signatures", label: "Honor workspace signatures", kind: .bool, defaultValue: "no", visibleWhen: (key: "enable", equals: ["yes"]), help: "Off by default because workspace-supplied signatures can change discovery results."),
            WizardField(key: "store-raw-local-paths", label: "Store raw local paths", kind: .bool, defaultValue: "no", visibleWhen: (key: "enable", equals: ["yes"])),
            WizardField(key: "restart", label: "Restart gateway", kind: .bool, defaultValue: "yes"),
            WizardField(key: "scan", label: "Scan immediately", kind: .bool, defaultValue: "yes", visibleWhen: (key: "enable", equals: ["yes"])),
        ]
    )

    private static let splunkDashboards = WizardDefinition(
        id: "splunk-dashboards", title: "Splunk Dashboards", icon: "rectangle.3.group.bubble.left",
        blurb: "Apply or destroy the DefenseClaw Splunk O11y dashboards and detectors.",
        baseArgs: ["setup", "splunk", "dashboards"], commandBuilder: splunkDashboardCommands,
        secretEnvironment: { v in
            let token = value(v, "o11y-api-token")
            return token.isEmpty ? [:] : ["SFX_AUTH_TOKEN": token]
        },
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["apply", "destroy"]), defaultValue: "apply"),
            WizardField(key: "with-detectors", label: "Include detectors", kind: .bool, defaultValue: "no"),
            WizardField(key: "enable-detectors", label: "Enable detectors", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "with-detectors", equals: ["yes"])),
            WizardField(key: "name-prefix", label: "Name prefix", kind: .text(placeholder: "optional prefix")),
            WizardField(key: "o11y-api-token", label: "O11y API token", kind: .secure(placeholder: "optional override")),
            WizardField(key: "api-url", label: "API URL", kind: .text(placeholder: "optional override")),
        ]
    )

    private static let trustedPaths = WizardDefinition(
        id: "trusted-paths", title: "Trusted Paths", icon: "checkmark.shield",
        blurb: "List, add, or remove trusted connector-binary discovery prefixes.",
        baseArgs: ["setup", "trusted-paths"], commandBuilder: trustedPathCommands,
        validation: { v in
            if ["add", "remove"].contains(value(v, "action", "list")), value(v, "directory").isEmpty {
                return "Directory is required for add/remove."
            }
            return nil
        },
        fields: [
            WizardField(key: "action", label: "Action", kind: .choice(options: ["list", "add", "remove"]), defaultValue: "list"),
            WizardField(key: "directory", label: "Directory", kind: .text(placeholder: "/opt/company/bin"), visibleWhen: (key: "action", equals: ["add", "remove"])),
            WizardField(key: "force", label: "Force add despite warnings", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["add"])),
            WizardField(key: "json", label: "JSON output", kind: .flagOnly, defaultValue: "no"),
        ]
    )

    private static let guardrailActions = WizardDefinition(
        id: "guardrail-actions", title: "Guardrail Actions", icon: "shield.lefthalf.filled.badge.checkmark",
        blurb: "Run connector-scoped guardrail status and policy quick actions.",
        baseArgs: ["guardrail"], commandBuilder: guardrailActionCommands,
        fields: [
            WizardField(key: "connector", label: "Connector", kind: .choice(options: ["all"] + connectors), defaultValue: "all"),
            WizardField(key: "action", label: "Action", kind: .choice(options: ["status", "enable", "disable", "fail-mode", "hilt", "block-message"]), defaultValue: "status"),
            WizardField(key: "fail-mode", label: "Fail mode", kind: .choice(options: ["open", "closed"]), defaultValue: "open", visibleWhen: (key: "action", equals: ["fail-mode"])),
            WizardField(key: "hilt", label: "HITL state", kind: .choice(options: ["on", "off"]), defaultValue: "on", visibleWhen: (key: "action", equals: ["hilt"])),
            WizardField(key: "min-severity", label: "Approval minimum severity", kind: .choice(options: ["CRITICAL", "HIGH", "MEDIUM", "LOW"]), defaultValue: "HIGH", visibleWhen: (key: "action", equals: ["hilt"])),
            WizardField(key: "block-message", label: "Block message", kind: .text(placeholder: "custom message"), visibleWhen: (key: "action", equals: ["block-message"])),
            WizardField(key: "clear", label: "Clear custom message", kind: .flagOnly, defaultValue: "no", visibleWhen: (key: "action", equals: ["block-message"])),
            WizardField(key: "restart", label: "Restart gateway", kind: .bool, defaultValue: "yes", visibleWhen: (key: "action", equals: ["enable", "disable", "fail-mode", "hilt", "block-message"])),
        ]
    )

    // MARK: Argument builders

    private static func credentialCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        switch value(v, "action", "list") {
        case "check": [["keys", "check"]]
        case "set": [["keys", "set", value(v, "env")]]
        // setup.py _build_credentials_args: the review step is the
        // confirmation; the CLI prompt cannot be answered from here.
        case "remove": isEnvironmentVariableName(value(v, "env")) ? [["keys", "remove", value(v, "env"), "--yes"]] : []
        case "list-missing": [["keys", "list", "--missing-only"]]
        default: [["keys", "list", "--json"]]
        }
    }

    /// Secret hygiene: the API key travels via `keys set` on stdin; setup llm
    /// only ever sees the env-var NAME.
    static func llmCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        var commands: [[String]] = []
        if !value(v, "api-key").isEmpty {
            commands.append(["keys", "set", value(v, "api-key-env")])
        }
        var args = ["setup", "llm"]
        append(v, "provider", flag: "--provider", to: &args)
        append(v, "model", flag: "--model", to: &args)
        append(v, "role", flag: "--role", to: &args)
        append(v, "api-key-env", flag: "--api-key-env", to: &args)
        append(v, "base-url", flag: "--base-url", to: &args)
        append(v, "timeout", flag: "--timeout", to: &args)
        append(v, "max-retries", flag: "--max-retries", to: &args)
        append(v, "instance-name", flag: "--instance-name", to: &args)
        // setup.py _build_llm_args: only the visible provider group reaches
        // argv, every set row as its `--flag value`.
        let provider = value(v, "provider")
        switch provider {
        case "bedrock":
            append(v, "bedrock-region", flag: "--bedrock-region", to: &args)
            let auth = value(v, "bedrock-auth-mode", "api_key")
            append(v, "bedrock-auth-mode", flag: "--bedrock-auth-mode", to: &args)
            if auth == "iam_credentials" {
                append(v, "bedrock-access-key-env", flag: "--bedrock-access-key-env", to: &args)
                append(v, "bedrock-secret-key-env", flag: "--bedrock-secret-key-env", to: &args)
                append(v, "bedrock-session-token-env", flag: "--bedrock-session-token-env", to: &args)
            } else if auth == "profile" {
                append(v, "bedrock-profile-name", flag: "--bedrock-profile-name", to: &args)
            }
            append(v, "bedrock-inference-profile", flag: "--bedrock-inference-profile", to: &args)
            appendCSV(v, "bedrock-deployment", flag: "--bedrock-deployment", to: &args)
        case "vertex_ai":
            for key in ["vertex-project-id", "vertex-region", "vertex-auth-mode", "vertex-service-account-json-env"] {
                append(v, key, flag: "--\(key)", to: &args)
            }
        case "azure":
            for key in ["azure-endpoint", "azure-api-version", "azure-auth-mode"] {
                append(v, key, flag: "--\(key)", to: &args)
            }
            appendCSV(v, "azure-deployment-alias", flag: "--azure-deployment-alias", to: &args)
        default:
            break
        }
        if regionalOrCustomProviders.contains(provider) {
            append(v, "tls-ca-cert-file", flag: "--tls-ca-cert-file", to: &args)
            flag(v, "insecure-skip-verify", "--insecure-skip-verify", to: &args)
        }
        if llmInheritPaths.contains(value(v, "inherit-from")) {
            append(v, "inherit-from", flag: "--inherit-from", to: &args)
        }
        // Off is the CLI's default: only an asked-for probe is sent.
        flag(v, "ping", "--ping", to: &args)
        args.append("--non-interactive")
        commands.append(args)
        return commands
    }

    static func llmValidation(_ v: [String: String]) -> String? {
        if value(v, "model").isEmpty { return "Model is required." }
        if !value(v, "api-key").isEmpty, value(v, "api-key-env").isEmpty {
            return "API key env var name is required when supplying an API key."
        }
        if Int(value(v, "timeout", "30")).map({ $0 >= 0 }) != true {
            return "Timeout must be a non-negative integer."
        }
        if Int(value(v, "max-retries", "2")).map({ $0 >= 0 }) != true {
            return "Max retries must be a non-negative integer."
        }
        if regionalOrCustomProviders.contains(value(v, "provider")),
           !value(v, "tls-ca-cert-file").isEmpty, yes(v, "insecure-skip-verify") {
            return "Choose either a TLS CA cert file or Disable TLS verification, not both."
        }
        return nil
    }

    /// Gateway argv without the raw token; the secret persists via keys set.
    /// setup.py build_wizard_args: a field left at the value it opened on
    /// emits no flag, so an untouched Run is `setup gateway --non-interactive`
    /// and never moves the gateway (`--host` / `--port` / `--api-port` and
    /// `--verify` all keep the configured value when omitted).
    static func gatewayCommands(_ v: [String: String], _ opened: [String: String]) -> [[String]] {
        var commands: [[String]] = []
        if !value(v, "token").isEmpty {
            commands.append(["keys", "set", "OPENCLAW_GATEWAY_TOKEN"])
        }
        var args = ["setup", "gateway", "--non-interactive"]
        flag(v, "remote", "--remote", to: &args)
        appendChanged(v, opened, "host", flag: "--host", to: &args, fallback: gatewayRuntimeDefaults.host)
        appendChanged(v, opened, "port", flag: "--port", to: &args, fallback: gatewayRuntimeDefaults.port)
        appendChanged(v, opened, "api-port", flag: "--api-port", to: &args, fallback: gatewayRuntimeDefaults.apiPort)
        append(v, "ssm-param", flag: "--ssm-param", to: &args)
        append(v, "ssm-region", flag: "--ssm-region", to: &args)
        append(v, "ssm-profile", flag: "--ssm-profile", to: &args)
        if value(v, "verify", "yes") == "no" { args.append("--no-verify") }
        commands.append(args)
        return commands
    }

    private static func credentialValidation(_ v: [String: String]) -> String? {
        let action = value(v, "action", "list")
        guard ["set", "remove"].contains(action) else { return nil }
        if value(v, "env").isEmpty { return "Environment variable name is required for \(action)." }
        // The name becomes an argv word: refuse anything that is not one.
        if !isEnvironmentVariableName(value(v, "env")) { return "Invalid environment variable name: \(value(v, "env"))." }
        if action == "set", value(v, "secret").isEmpty { return "Secret value is required for set." }
        return nil
    }

    static func aiDefenseDefaults(_ raw: YAMLNode) -> [String: String] {
        var result: [String: String] = [:]
        result["endpoint"] = raw["cisco_ai_defense.endpoint"]?.string
        result["api-key-env"] = raw["cisco_ai_defense.api_key_env"]?.string
        result["timeout-ms"] = raw["cisco_ai_defense.timeout_ms"]?.string
        if let mode = raw["guardrail.scanner_mode"]?.string, ["both", "remote"].contains(mode) {
            result["scanner-mode"] = mode
        }
        return result
    }

    static func aiDefenseValidation(_ v: [String: String]) -> String? {
        guard isEnvironmentVariableName(value(v, "api-key-env")) else {
            return "Enter the variable name here and the credential in the API key field."
        }
        guard let url = URLComponents(string: value(v, "endpoint")),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              ["", "/"].contains(url.percentEncodedPath), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else {
            return "Enter a regional HTTPS origin without an API path, credentials, query or fragment."
        }
        return nil
    }

    private static func aiDefenseCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let keyEnv = value(v, "api-key-env", "CISCO_AI_DEFENSE_API_KEY")
        var commands: [[String]] = []
        if !value(v, "secret").isEmpty {
            commands.append(["keys", "set", keyEnv])
        }

        var guardrail = ["setup", "guardrail"]
        append(v, "endpoint", flag: "--cisco-endpoint", to: &guardrail)
        guardrail += ["--cisco-api-key-env", keyEnv]
        append(v, "timeout-ms", flag: "--cisco-timeout-ms", to: &guardrail)
        append(v, "scanner-mode", flag: "--scanner-mode", to: &guardrail)
        guardrail.append(yes(v, "restart") ? "--restart" : "--no-restart")
        guardrail.append("--non-interactive")
        commands.append(guardrail)

        if yes(v, "skill-scanner") {
            commands.append([
                "setup", "skill-scanner", "--use-aidefense",
                yes(v, "verify") ? "--verify" : "--no-verify",
                "--non-interactive",
            ])
        }
        return commands
    }

    private static func localObservabilityCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let action = value(v, "action", "status")
        var args = ["setup", "local-observability", action]
        if action == "up" {
            append(v, "timeout", flag: "--timeout", to: &args, unless: "180")
            append(v, "signals", flag: "--signals", to: &args, unless: "traces,metrics,logs")
            append(v, "service-name", flag: "--service-name", to: &args, unless: "defenseclaw")
            flag(v, "no-wait", "--no-wait", to: &args)
            flag(v, "no-config", "--no-config", to: &args)
        } else if action == "logs" {
            append(v, "service", flag: "--service", to: &args)
            flag(v, "follow", "--follow", to: &args)
        } else if action == "url" {
            flag(v, "json", "--json", to: &args)
        } else if action == "reset" {
            guard yes(v, "confirm") else { return [] }
            args.append("--yes")
        }
        return [args]
    }

    private static func galileoCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let action = value(v, "action", "cloud")
        switch action {
        case "status":
            var args = ["setup", "galileo", "status"]
            flag(v, "json", "--json", to: &args)
            return [args]
        case "test":
            var args = ["setup", "galileo", "test"]
            // `--direct` was removed upstream in 0.8.5 (v8 cut); runtime 1.0.x
            // `setup galileo test` accepts only --timeout.
            append(v, "timeout", flag: "--timeout", to: &args, unless: "15")
            return [args]
        case "enable", "disable":
            return [["setup", "galileo", action]]
        case "remove":
            return [["setup", "galileo", "remove", "--yes"]]
        default:
            var commands: [[String]] = []
            if !value(v, "secret").isEmpty {
                commands.append(["keys", "set", "GALILEO_API_KEY"])
            }

            var args = [
                "setup", "galileo",
                "--deployment", action,
                "--project", value(v, "project"),
                "--logstream", value(v, "logstream"),
            ]
            if action == "self-hosted" {
                append(v, "console-url", flag: "--console-url", to: &args)
                append(v, "trace-endpoint", flag: "--trace-endpoint", to: &args)
            }
            flag(v, "persist-api-key", "--persist-api-key", to: &args)
            if !yes(v, "enabled") { args.append("--disabled") }
            args.append("--non-interactive")
            commands.append(args)

            if yes(v, "enabled") && yes(v, "test-after") {
                commands.append(["setup", "galileo", "test"])
            }
            return commands
        }
    }

    private static func galileoValidation(_ v: [String: String]) -> String? {
        let action = value(v, "action", "cloud")
        if action == "cloud" || action == "self-hosted" {
            let project = value(v, "project").trimmingCharacters(in: .whitespacesAndNewlines)
            let logstream = value(v, "logstream").trimmingCharacters(in: .whitespacesAndNewlines)
            if project.isEmpty { return "A Galileo project name or ID is required." }
            if logstream.isEmpty { return "A Galileo Log stream name or ID is required." }
            if project.count > 512 || logstream.count > 512 {
                return "Project and Log stream values must be 512 characters or fewer."
            }
            let invalidRoutingCharacter: (Unicode.Scalar) -> Bool = {
                $0.value < 0x20 || $0.value == 0x7F
            }
            if project.contains("$") || logstream.contains("$")
                || project.unicodeScalars.contains(where: invalidRoutingCharacter)
                || logstream.unicodeScalars.contains(where: invalidRoutingCharacter) {
                return "Project and Log stream values cannot contain '$' or control characters."
            }
            if action == "self-hosted" {
                let consoleURL = value(v, "console-url")
                let traceEndpoint = value(v, "trace-endpoint")
                if consoleURL.isEmpty && traceEndpoint.isEmpty {
                    return "Enter a self-hosted console URL or an exact trace endpoint."
                }
                if !traceEndpoint.isEmpty {
                    if !isCredentialFreeHTTPSURL(traceEndpoint) {
                        return "The exact trace endpoint must be credential-free HTTPS without a query or fragment."
                    }
                } else {
                    guard isCredentialFreeHTTPSURL(consoleURL),
                          let host = URLComponents(string: consoleURL)?.host else {
                        return "The Galileo console URL must be credential-free HTTPS."
                    }
                    if host != "console" && !host.hasPrefix("console.") && !host.hasPrefix("console-") {
                        return "The console hostname must start with console. or console-; otherwise use an exact trace endpoint."
                    }
                }
            }
        } else if action == "test" {
            guard let timeout = Double(value(v, "timeout", "15")), timeout > 0 else {
                return "Test timeout must be a positive number."
            }
        }
        return nil
    }

    private static func isCredentialFreeHTTPSURL(_ value: String) -> Bool {
        guard let components = URLComponents(string: value),
              components.scheme == "https",
              components.host?.isEmpty == false,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            return false
        }
        return true
    }

    private static func tokenRotationCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        var args = ["setup", "rotate-token", "--yes"]
        let connector = value(v, "connector", "auto")
        if connector != "auto" { args += ["--connector", connector] }
        return [args]
    }

    static func providerCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let action = value(v, "action", "list")
        if action == "list" || action == "show" { return [["setup", "provider", action]] }
        var args = ["setup", "provider", action]
        append(v, "name", flag: "--name", to: &args)
        if action == "add" {
            appendCSV(v, "domain", flag: "--domain", to: &args)
            appendCSV(v, "env-key", flag: "--env-key", to: &args)
            append(v, "profile-id", flag: "--profile-id", to: &args)
            appendCSV(v, "ollama-port", flag: "--ollama-port", to: &args)
            appendCSV(v, "allowed-request", flag: "--allowed-request", to: &args)
            appendCSV(v, "available-model", flag: "--available-model", to: &args)
            appendCSV(v, "request-path-override", flag: "--request-path-override", to: &args)
            append(v, "base-provider-type", flag: "--base-provider-type", to: &args)
            append(v, "base-url", flag: "--base-url", to: &args)
            append(v, "ca-cert-file", flag: "--ca-cert-file", to: &args)
            flag(v, "insecure-skip-verify", "--insecure-skip-verify", to: &args)

            switch value(v, "base-provider-type") {
            case "bedrock":
                append(v, "bedrock-region", flag: "--bedrock-region", to: &args)
                let auth = value(v, "bedrock-auth-mode")
                append(v, "bedrock-auth-mode", flag: "--bedrock-auth-mode", to: &args)
                if auth == "iam_credentials" {
                    append(v, "bedrock-access-key-env", flag: "--bedrock-access-key-env", to: &args)
                    append(v, "bedrock-secret-key-env", flag: "--bedrock-secret-key-env", to: &args)
                    append(v, "bedrock-session-token-env", flag: "--bedrock-session-token-env", to: &args)
                } else if auth == "profile" {
                    append(v, "bedrock-profile-name", flag: "--bedrock-profile-name", to: &args)
                }
                append(v, "bedrock-inference-profile", flag: "--bedrock-inference-profile", to: &args)
                appendCSV(v, "bedrock-deployment", flag: "--bedrock-deployment", to: &args)
            case "vertex_ai":
                append(v, "vertex-project-id", flag: "--vertex-project-id", to: &args)
                append(v, "vertex-region", flag: "--vertex-region", to: &args)
                let auth = value(v, "vertex-auth-mode")
                append(v, "vertex-auth-mode", flag: "--vertex-auth-mode", to: &args)
                if auth == "service_account" {
                    append(v, "vertex-service-account-json-env", flag: "--vertex-service-account-json-env", to: &args)
                }
            case "azure":
                append(v, "azure-endpoint", flag: "--azure-endpoint", to: &args)
                append(v, "azure-api-version", flag: "--azure-api-version", to: &args)
                append(v, "azure-auth-mode", flag: "--azure-auth-mode", to: &args)
                appendCSV(v, "azure-deployment-alias", flag: "--azure-deployment-alias", to: &args)
            default:
                break
            }
        }
        if !yes(v, "reload") { args.append("--no-reload") }
        return [args]
    }

    static func providerValidation(_ v: [String: String]) -> String? {
        let action = value(v, "action", "list")
        if ["add", "remove"].contains(action), value(v, "name").isEmpty {
            return "Provider name is required for \(action)."
        }
        guard action == "add" else { return nil }
        if value(v, "domain").isEmpty, value(v, "base-url").isEmpty {
            return "Supply at least one domain or a base URL."
        }
        let baseURL = value(v, "base-url")
        if !baseURL.isEmpty, !baseURL.contains("://") {
            return "Base URL must include a scheme, such as https://."
        }
        let requestTypes = Set(["chat", "completion", "embedding", "rerank", "image", "audio", "responses"])
        for request in csvValues(v, "allowed-request") where !requestTypes.contains(request.lowercased()) {
            return "Unsupported request type: \(request)."
        }
        for override in csvValues(v, "request-path-override") {
            let pair = override.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2,
                  requestTypes.contains(pair[0].lowercased()),
                  pair[1].hasPrefix("/"),
                  pair[1].count > 1 else {
                return "Request path overrides must use a supported type and an absolute path (for example chat=/v1/chat/completions)."
            }
        }
        for key in csvValues(v, "env-key") where !isEnvironmentVariableName(key) {
            return "Invalid API key environment variable name: \(key)."
        }
        for port in csvValues(v, "ollama-port") where Int(port).map({ $0 > 0 }) != true {
            return "Ollama ports must be positive integers."
        }
        let family = value(v, "base-provider-type")
        let aliases = family == "bedrock"
            ? csvValues(v, "bedrock-deployment")
            : family == "azure" ? csvValues(v, "azure-deployment-alias") : []
        for alias in aliases {
            let pair = alias.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if pair.count != 2 || pair.contains(where: \.isEmpty) {
                return "Deployment aliases must use non-empty name=value pairs."
            }
        }
        let caFile = value(v, "ca-cert-file")
        if !caFile.isEmpty, yes(v, "insecure-skip-verify") {
            return "Choose either a CA certificate or Disable TLS verification, not both."
        }
        if !caFile.isEmpty {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: caFile, isDirectory: &isDirectory),
                  !isDirectory.boolValue,
                  let text = try? String(contentsOfFile: caFile, encoding: .utf8),
                  text.split(separator: "\n").first(where: {
                      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  })?.contains("BEGIN CERTIFICATE") == true else {
                return "CA certificate must be a readable PEM file whose first nonblank line contains BEGIN CERTIFICATE."
            }
        }
        return nil
    }

    /// setup.py build_wizard_args (SPLUNK) and splunk_wizard_follow_up_intents.
    /// Each row reaches argv only for a pipeline it belongs to; the O11y
    /// signal switches only when changed from the form's defaults.
    /// `--show-credentials` is not offered: it prints the generated HEC token
    /// and bootstrap secret, which Activity would record.
    static func splunkCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let pipelines = splunkPipelines(v)
        var args = ["setup", "splunk"]
        if pipelines.o11y { args.append("--o11y") }
        if pipelines.logs { args.append("--logs") }
        if pipelines.enterprise { args.append("--enterprise") }
        guard args.count > 2 else { return [] }
        args.append("--non-interactive")
        if pipelines.o11y {
            append(v, "realm", flag: "--realm", to: &args)
            append(v, "app-name", flag: "--app-name", to: &args, unless: "defenseclaw")
        }
        if pipelines.enterprise {
            append(v, "hec-endpoint", flag: "--hec-endpoint", to: &args)
            // Only the enterprise pipeline probes HEC, so the flag is only
            // meaningful (and only visible) there.
            flag(v, "skip-test", "--skip-test", to: &args)
        }
        if pipelines.logs || pipelines.enterprise {
            for key in ["index", "source", "sourcetype"] { append(v, key, flag: "--\(key)", to: &args) }
        }
        if pipelines.logs { flag(v, "accept-splunk-license", "--accept-splunk-license", to: &args) }
        if pipelines.o11y {
            if value(v, "traces", "yes") == "no" { args.append("--no-traces") }
            if value(v, "metrics", "yes") == "no" { args.append("--no-metrics") }
            if value(v, "logs-export", "no") == "yes" { args.append("--logs-export") }
        }
        let disabling = yes(v, "disable")
        if disabling { args.append("--disable") }
        var commands = [args]
        if pipelines.o11y, !disabling, yes(v, "apply-dashboards") {
            commands.append(["setup", "splunk", "dashboards", "apply", "--yes"])
        }
        return commands
    }

    static func observabilityCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let action = value(v, "action", "add")
        var args = ["setup", "observability", action]
        if action == "add" {
            let preset = value(v, "preset", "local-otlp")
            args += [preset, "--non-interactive"]
            append(v, "name", flag: "--name", to: &args)
            let signalKey: String? = switch preset {
            case "splunk-o11y": "signals-o11y"
            case "galileo": "signals-galileo"
            case "local-otlp", "otlp", "datadog", "honeycomb", "newrelic", "grafana-cloud":
                "signals-general"
            default: nil
            }
            if let signalKey { append(v, signalKey, flag: "--signals", to: &args) }
            args.append(yes(v, "enabled") ? "--enabled" : "--disabled")
            flag(v, "dry-run", "--dry-run", to: &args)
            let keys: [String]
            switch preset {
            case "splunk-o11y": keys = ["realm"]
            case "splunk-hec": keys = ["host", "port", "index", "source", "sourcetype"]
            case "splunk-enterprise": keys = ["endpoint", "index", "source", "sourcetype"]
            case "datadog": keys = ["site"]
            case "honeycomb": keys = ["dataset"]
            case "newrelic", "grafana-cloud": keys = ["region"]
            case "galileo": keys = ["endpoint", "project", "logstream"]
            case "otlp": keys = ["endpoint", "protocol"]
            case "webhook": keys = ["url", "method"]
            default: keys = []
            }
            for key in keys { append(v, key, flag: "--\(key)", to: &args) }
            if ["splunk-hec", "splunk-enterprise", "otlp", "webhook"].contains(preset), yes(v, "allow-private-networks") {
                args.append("--allow-private-networks")
            }
            if preset == "splunk-hec" {
                let verifyTLS = value(v, "verify-tls-hec", "yes") != "no"
                let insecureLoopback = !verifyTLS
                    && splunkHECHostAllowsInsecureTLS(value(v, "host", "localhost"))
                args.append(insecureLoopback ? "--no-verify-tls" : "--verify-tls")
            } else if preset == "webhook" {
                let verifyTLS = value(v, "verify-tls-webhook", "yes") != "no"
                args.append(verifyTLS ? "--verify-tls" : "--no-verify-tls")
            }
        } else if ["enable", "disable", "remove"].contains(action) {
            let name = value(v, "name")
            if !name.isEmpty { args.append(name) }
            if action == "remove" { args.append("--yes") }
        } else if action == "list" {
            flag(v, "json", "--json", to: &args)
        } else if action == "test" {
            let name = value(v, "name")
            if !name.isEmpty { args.append(name) }
            append(v, "test-timeout", flag: "--timeout", to: &args)
            flag(v, "write-probe", "--write-probe", to: &args)
        }
        return [args]
    }

    static func observabilityValidation(_ v: [String: String]) -> String? {
        let action = value(v, "action", "add")
        if ["enable", "disable", "remove", "test"].contains(action), value(v, "name").isEmpty {
            return "Destination name is required for \(action)."
        }
        // The name becomes an argv word: the runtime's own rule, up front.
        if !value(v, "name").isEmpty, value(v, "name").range(of: destinationNamePattern, options: .regularExpression) == nil {
            return "Destination names start with a letter or digit and use letters, digits, '.', '_' and '-' (64 at most)."
        }
        if action == "test", Double(value(v, "test-timeout", "5")).map({ $0 > 0 }) != true {
            return "Probe timeout must be a positive number."
        }
        guard action == "add" else { return nil }
        let preset = value(v, "preset", "local-otlp")
        let signalKey: String? = switch preset {
        case "splunk-o11y": "signals-o11y"
        case "galileo": "signals-galileo"
        case "local-otlp", "otlp", "datadog", "honeycomb", "newrelic", "grafana-cloud":
            "signals-general"
        default: nil
        }
        let signals = signalKey.map { csvValues(v, $0) } ?? []
        if signals.contains(where: { !["traces", "metrics", "logs"].contains($0) }) {
            return "Signals may contain only traces, metrics, and logs."
        }
        if preset == "galileo", signals != ["traces"] {
            return "The Galileo preset supports traces only."
        }
        let required: [(String, String)]
        switch preset {
        case "splunk-o11y": required = [("realm", "Splunk realm")]
        case "splunk-hec": required = [("host", "Splunk HEC host"), ("port", "Splunk HEC port")]
        case "splunk-enterprise": required = [("endpoint", "Splunk Enterprise endpoint")]
        case "datadog": required = [("site", "Datadog site")]
        case "honeycomb": required = [("dataset", "Honeycomb dataset")]
        case "newrelic", "grafana-cloud": required = [("region", "Region / zone")]
        case "galileo": required = [
            ("endpoint", "Galileo endpoint"),
            ("project", "Galileo project"),
            ("logstream", "Galileo Log stream"),
        ]
        case "otlp": required = [("endpoint", "OTLP endpoint")]
        case "webhook": required = [("url", "Webhook URL")]
        default: required = []
        }
        if let missing = required.first(where: { value(v, $0.0).isEmpty }) {
            return "\(missing.1) is required."
        }
        if preset == "splunk-hec", Int(value(v, "port")).map({ $0 > 0 }) != true {
            return "Splunk HEC port must be a positive integer."
        }
        if preset == "splunk-hec",
           value(v, "verify-tls-hec", "yes") == "no",
           !splunkHECHostAllowsInsecureTLS(value(v, "host", "localhost")) {
            return "TLS verification can only be disabled for a loopback Splunk HEC host "
                + "(localhost, *.localhost, 127.0.0.0/8, or ::1)."
        }
        return nil
    }

    static func splunkHECHostAllowsInsecureTLS(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host == "::1" || host == "[::1]" { return true }

        let candidate = host.contains("://") ? host : "https://\(host)"
        if let parsed = URL(string: candidate)?.host?.lowercased(), !parsed.isEmpty {
            host = parsed
        }
        while host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.hasSuffix(".localhost") || host == "::1" {
            return true
        }

        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4,
              octets.allSatisfy({ part in
                  guard !part.isEmpty,
                        part.allSatisfy(\.isNumber),
                        let number = Int(part) else { return false }
                  return number <= 255
              }) else { return false }
        return octets[0] == "127"
    }

    /// observability/v8_presets.DESTINATION_NAME_RE.
    static let destinationNamePattern = #"^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"#
    /// webhooks/writer._NAME_RE.
    static let webhookNamePattern = #"^[a-z0-9][a-z0-9_-]{0,63}$"#

    /// The names a `setup observability list --json` / `setup webhook list
    /// --json` listing offers for enable / disable / remove / test / show.
    /// The listing is untrusted input on its way to an argv word: only names
    /// that match the runtime's own name rule are offered, and destinations
    /// the compiler generated (the built-in local store) are left out.
    static func listedResourceNames(fromListJSON output: String, pattern: String) -> [String] {
        guard let start = output.firstIndex(of: "["),
              let data = String(output[start...]).data(using: .utf8),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return [] }
        var seen: Set<String> = []
        return rows.compactMap { row -> String? in
            guard let name = row["name"] as? String, (row["generated"] as? Bool) != true,
                  name.range(of: pattern, options: .regularExpression) != nil,
                  seen.insert(name).inserted else { return nil }
            return name
        }
    }

    /// The listing a wizard's Name row picks from, or nil when it has none.
    /// A connector reaches argv only from the static connector list.
    static func resourceListArguments(wizardID: String, values: [String: String]) -> [String]? {
        switch wizardID {
        case "observability":
            return ["setup", "observability", "list", "--json"]
        case "webhooks":
            let connector = value(values, "connector", "all")
            return ["setup", "webhook", "list", "--json"] + (connectors.contains(connector) ? ["--connector", connector] : [])
        default:
            return nil
        }
    }

    static func resourceNamePattern(wizardID: String) -> String {
        wizardID == "webhooks" ? webhookNamePattern : destinationNamePattern
    }

    static func webhookCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let action = value(v, "action", "add")
        var args = ["setup", "webhook", action]
        if action == "add" {
            let type = value(v, "type", "slack")
            args += [type, "--non-interactive"]
            append(v, "name", flag: "--name", to: &args)
            append(v, "url", flag: "--url", to: &args)
            let secretKey: String? = switch type {
            case "slack": "slack-secret-env"
            case "pagerduty": "pagerduty-secret-env"
            case "webex": "webex-secret-env"
            case "generic" where yes(v, "generic-hmac"): "generic-secret-env"
            default: nil
            }
            if let secretKey { append(v, secretKey, flag: "--secret-env", to: &args) }
            if type == "webex" { append(v, "room-id", flag: "--room-id", to: &args) }
            append(v, "min-severity", flag: "--min-severity", to: &args)
            append(v, "events", flag: "--events", to: &args)
            append(v, "timeout-seconds", flag: "--timeout-seconds", to: &args)
            append(v, "cooldown-seconds", flag: "--cooldown-seconds", to: &args)
            args.append(yes(v, "enabled") ? "--enabled" : "--disabled")
            flag(v, "dry-run-add", "--dry-run", to: &args)
            connector(v, to: &args)
        } else if ["enable", "disable", "remove"].contains(action) {
            let name = value(v, "name")
            if !name.isEmpty { args.append(name) }
            if action == "remove" { args.append("--yes") }
            connector(v, to: &args)
        } else if action == "list" {
            flag(v, "json", "--json", to: &args)
            connector(v, to: &args)
        } else if action == "show" {
            let name = value(v, "name")
            if !name.isEmpty { args.append(name) }
            flag(v, "json", "--json", to: &args)
        } else if action == "test" {
            let name = value(v, "name")
            if !name.isEmpty { args.append(name) }
            flag(v, "dry-run-test", "--dry-run", to: &args)
            append(v, "test-timeout", flag: "--timeout", to: &args)
        }
        return [args]
    }

    static func webhookValidation(_ v: [String: String]) -> String? {
        let action = value(v, "action", "add")
        if ["show", "enable", "disable", "remove", "test"].contains(action), value(v, "name").isEmpty {
            return "Webhook name is required for \(action)."
        }
        // The name becomes an argv word: the runtime's own rule, up front.
        if !value(v, "name").isEmpty, value(v, "name").range(of: webhookNamePattern, options: .regularExpression) == nil {
            return "Webhook names start with a lowercase letter or digit and use lowercase letters, digits, '_' and '-' (64 at most)."
        }
        if action == "test", Double(value(v, "test-timeout", "5")).map({ $0 > 0 }) != true {
            return "Test timeout must be a positive number."
        }
        guard action == "add" else { return nil }
        if value(v, "url").isEmpty { return "Webhook URL is required for add." }
        let type = value(v, "type", "slack")
        let secretKey: String? = switch type {
        case "pagerduty": "pagerduty-secret-env"
        case "webex": "webex-secret-env"
        case "generic" where yes(v, "generic-hmac"): "generic-secret-env"
        default: nil
        }
        if let secretKey {
            let env = value(v, secretKey)
            if env.isEmpty { return "A secret environment variable is required for \(type)." }
            if !isEnvironmentVariableName(env) { return "Invalid secret environment variable name: \(env)." }
        }
        if type == "webex", value(v, "room-id").isEmpty { return "Webex room ID is required." }
        if Int(value(v, "timeout-seconds", "10")).map({ $0 > 0 }) != true {
            return "Delivery timeout must be a positive integer."
        }
        let cooldown = value(v, "cooldown-seconds")
        if !cooldown.isEmpty, Int(cooldown).map({ $0 >= 0 }) != true {
            return "Dedup cooldown must be a non-negative integer."
        }
        let allowedEvents = Set(["block", "scan", "guardrail", "drift", "health"])
        if csvValues(v, "events").contains(where: { !allowedEvents.contains($0) }) {
            return "Events may contain only block, scan, guardrail, drift, and health."
        }
        return nil
    }

    private static func registryCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let id = value(v, "id")
        var add = ["registry", "add", id, "--kind", value(v, "kind", "http_yaml"),
                   "--content", value(v, "content", "skill")]
        append(v, "url", flag: "--url", to: &add)
        append(v, "auth-env", flag: "--auth-env", to: &add)
        add.append(yes(v, "enabled") ? "--enabled" : "--disabled")
        add.append("--non-interactive")
        var commands = [add]
        // `registry sync` runs the scanners itself (--scan defaults on);
        // --no-scan opts out. There is no separate scan command to chain.
        if yes(v, "sync") {
            var sync = ["registry", "sync", id]
            if !yes(v, "scan") { sync.append("--no-scan") }
            commands.append(sync)
        }
        return commands
    }

    private static func registryValidation(_ v: [String: String]) -> String? {
        if value(v, "id").isEmpty { return "Source ID is required." }
        let kind = value(v, "kind", "http_yaml")
        if ["http_yaml", "http_json", "git", "file"].contains(kind), value(v, "url").isEmpty {
            return "Manifest URL is required for kind=\(kind)."
        }
        return nil
    }

    /// setup.py notifications_routing_intents: one `setup notifications-set
    /// <slot> on|off` per toggle that differs from the state the form opened
    /// on; none when nothing changed. The gateway restarts once, after the
    /// last change (never when Restart is off).
    static func notificationCommands(_ v: [String: String], _ opened: [String: String]) -> [[String]] {
        var commands = notificationSlots.compactMap { slot -> [String]? in
            let current = value(v, slot.id, slot.fallback)
            let before = opened[slot.id] ?? slot.fallback
            return current == before ? nil : ["setup", "notifications-set", slot.id, current == "yes" ? "on" : "off"]
        }
        let restart = value(v, "restart", "yes") == "yes"
        for index in commands.indices where !restart || index < commands.count - 1 {
            commands[index].append("--no-restart")
        }
        return commands
    }

    /// `opened` is what the form opened on: Online Model Provenance is sent
    /// only when changed (`agent discovery enable` keeps the saved choice
    /// when the flag is omitted, and a runtime without the row sends none).
    static func aiDiscoveryCommands(_ v: [String: String], _ mask: Bool, opened: [String: String] = [:]) -> [[String]] {
        if !yes(v, "enable") {
            var args = ["agent", "discovery", "disable", "--yes"]
            if !yes(v, "restart") { args.append("--no-restart") }
            return [args]
        }
        var args = ["agent", "discovery", "enable", "--yes"]
        for key in ["mode", "scan-interval-min", "process-interval-s", "scan-roots",
                    "max-files-per-scan", "max-file-bytes"] {
            append(v, key, flag: "--\(key)", to: &args)
        }
        for key in ["include-shell-history", "include-package-manifests", "include-env-var-names",
                    "include-network-domains", "allow-workspace-signatures", "store-raw-local-paths"] {
            args.append(yes(v, key) ? "--\(key)" : "--no-\(key)")
        }
        let provenance = value(v, "lookup-model-provenance-online", "no")
        if provenance != (opened["lookup-model-provenance-online"] ?? "no") {
            args.append(provenance == "yes" ? "--lookup-model-provenance-online" : "--no-lookup-model-provenance-online")
        }
        if !yes(v, "restart") { args.append("--no-restart") }
        if !yes(v, "scan") { args.append("--no-scan") }
        return [args]
    }

    static func aiDiscoveryLiveDefaults(_ raw: YAMLNode) -> [String: String] {
        var out: [String: String] = [:]
        if let enabled = raw["ai_discovery.enabled"]?.bool {
            out["enable"] = enabled ? "yes" : "no"
        }
        if let mode = raw["ai_discovery.mode"]?.string,
           ["passive", "enhanced"].contains(mode) {
            out["mode"] = mode
        }
        for (configKey, fieldKey) in [
            ("scan_interval_min", "scan-interval-min"),
            ("process_interval_s", "process-interval-s"),
            ("max_files_per_scan", "max-files-per-scan"),
            ("max_file_bytes", "max-file-bytes"),
        ] {
            if let number = raw["ai_discovery.\(configKey)"]?.int {
                out[fieldKey] = String(number)
            }
        }
        if let roots = raw["ai_discovery.scan_roots"] {
            switch roots {
            case .scalar(let value) where !value.isEmpty:
                out["scan-roots"] = value
            case .sequence(let items):
                let value = items.compactMap(\.string).joined(separator: ", ")
                if !value.isEmpty { out["scan-roots"] = value }
            default:
                break
            }
        }
        for (configKey, fieldKey) in [
            ("include_shell_history", "include-shell-history"),
            ("include_package_manifests", "include-package-manifests"),
            ("include_env_var_names", "include-env-var-names"),
            ("include_network_domains", "include-network-domains"),
            ("allow_workspace_signatures", "allow-workspace-signatures"),
            ("store_raw_local_paths", "store-raw-local-paths"),
            ("lookup_model_provenance_online", "lookup-model-provenance-online"),
        ] {
            if let enabled = raw["ai_discovery.\(configKey)"]?.bool {
                out[fieldKey] = enabled ? "yes" : "no"
            }
        }
        return out
    }

    static func aiDiscoveryValidation(_ values: [String: String]) -> String? {
        guard yes(values, "enable") else { return nil }
        for (key, label, range) in [
            ("scan-interval-min", "Scan interval", 1...1_440),
            ("process-interval-s", "Process poll", 5...3_600),
            ("max-files-per-scan", "Max files per scan", 10...100_000),
            ("max-file-bytes", "Max bytes per file", 4_096...16_777_216),
        ] {
            let raw = value(values, key)
            guard let number = Int(raw), range.contains(number) else {
                return "\(label) must be an integer from \(range.lowerBound) through \(range.upperBound)."
            }
        }
        return nil
    }

    private static func splunkDashboardCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        var args = ["setup", "splunk", "dashboards", value(v, "action", "apply"), "--yes"]
        if yes(v, "with-detectors") {
            args.append("--with-detectors")
            flag(v, "enable-detectors", "--enable-detectors", to: &args)
        }
        append(v, "name-prefix", flag: "--name-prefix", to: &args)
        append(v, "api-url", flag: "--api-url", to: &args)
        return [args]
    }

    private static func trustedPathCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let action = value(v, "action", "list")
        var args = ["setup", "trusted-paths", action]
        if ["add", "remove"].contains(action) {
            let directory = value(v, "directory")
            if !directory.isEmpty { args.append(directory) }
        }
        if action == "add" { flag(v, "force", "--force", to: &args) }
        flag(v, "json", "--json", to: &args)
        return [args]
    }

    private static func guardrailActionCommands(_ v: [String: String], _ mask: Bool) -> [[String]] {
        let action = value(v, "action", "status")
        var args: [String]
        switch action {
        case "enable", "disable": args = ["guardrail", action, "--yes"]
        case "fail-mode": args = ["guardrail", "fail-mode", value(v, "fail-mode", "open"), "--yes"]
        case "hilt":
            args = ["guardrail", "hilt", value(v, "hilt", "on"), "--yes", "--min-severity", value(v, "min-severity", "HIGH")]
        case "block-message":
            args = ["guardrail", "block-message"]
            if yes(v, "clear") { args.append("--clear") }
            else if !value(v, "block-message").isEmpty { args.append(value(v, "block-message")) }
            args.append("--yes")
        default: args = ["guardrail", "status"]
        }
        connector(v, to: &args)
        if action != "status" && !yes(v, "restart") { args.append("--no-restart") }
        return [args]
    }

    /// The installed runtime's major version; nil when unknown (treated as
    /// pre-1.0, the conservative rule SecretStandardInputTransport uses).
    static func runtimeMajor(_ version: String?) -> Int? {
        version?.split(separator: ".").first.flatMap { Int($0) }
    }

    /// The wizard's fields as the installed runtime accepts them: 1.0.x
    /// additions are dropped on an older or unknown runtime, and fields that
    /// changed shape take their legacy kind and default there.
    static func fields(of wizard: WizardDefinition, runtimeMajor: Int?) -> [WizardField] {
        let legacy = (runtimeMajor ?? 0) < 1
        return wizard.fields.compactMap { field in
            if let minimum = field.minimumRuntimeMajor, (runtimeMajor ?? 0) < minimum { return nil }
            guard legacy else { return field }
            var out = field
            if let kind = field.legacyKind { out = WizardField(key: field.key, label: field.label, kind: kind, defaultValue: field.legacyDefault ?? field.defaultValue, visibleWhen: field.visibleWhen, visibleWhen2: field.visibleWhen2, visibleWhen3: field.visibleWhen3, help: field.help, emitsOnlyOnChange: field.emitsOnlyOnChange) }
            else if let fallback = field.legacyDefault { out.defaultValue = fallback }
            return out
        }
    }

    /// The generic wizard argv (tui/panels/setup.py _wizard_args for the
    /// wizards without an exact builder): base args, the commandField value as
    /// the positional subcommand (mapped, e.g. claudecode → claude-code), then
    /// every visible field — booleans click-style (--key / --no-key), bare
    /// flags only when on, secrets never (stdin, child environment, or an
    /// exact builder carry them), and `emitsOnlyOnChange` fields only when
    /// they differ from the value the form opened on.
    static func genericArguments(
        for wizard: WizardDefinition,
        values: [String: String],
        seeded: [String: String],
        visibleFields: [WizardField]
    ) -> [String] {
        var args = wizard.baseArgs
        if let commandField = wizard.commandField {
            let value = values[commandField] ?? ""
            if !value.isEmpty { args.append(wizard.commandMap[value] ?? value) }
        }
        for field in visibleFields where field.key != wizard.commandField {
            let value = values[field.key] ?? ""
            let opened = seeded[field.key] ?? field.defaultValue
            if field.emitsOnlyOnChange, value == opened { continue }
            if wizard.id == "mcp-scanner", field.key == "analyzers", value.trimmingCharacters(in: .whitespaces).isEmpty {
                // Clearing the list means auto, as the hint says (GAP-2572);
                // nothing to send when it already was.
                if !["", "auto"].contains(opened) { args.append("--analyzers=auto") }
                continue
            }
            switch field.kind {
            case .bool:
                args.append(value == "yes" ? "--\(field.key)" : "--no-\(field.key)")
            case .flagOnly:
                if value == "yes" { args.append("--\(field.key)") }
            case .secure:
                continue
            default:
                guard !value.isEmpty else { continue }
                args.append("--\(field.key)=\(value)")
            }
        }
        if wizard.appendYes { args.append("--yes") }
        if wizard.appendNonInteractive { args.append("--non-interactive") }
        return args
    }

    private static func value(_ values: [String: String], _ key: String, _ fallback: String = "") -> String {
        values[key]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? fallback
    }

    /// The TUI form rule for a seeded field (setup.py build_wizard_args:
    /// `field.value == field.default` emits nothing): append `flag value`
    /// only when the value is set and differs from what the form opened on
    /// (`fallback` when the caller has no opened value for the key).
    private static func appendChanged(_ values: [String: String], _ opened: [String: String], _ key: String,
                                      flag: String, to args: inout [String], fallback: String = "") {
        let current = value(values, key)
        let before = opened[key].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? fallback
        guard !current.isEmpty, current != before else { return }
        args += [flag, current]
    }

    /// Whether `field` shows for `values`: its `visibleWhen` rules, ANDed
    /// (the port of the TUI's per-field `visible_when`). `*nonempty*`
    /// matches any non-empty driver value.
    static func isVisible(_ field: WizardField, values: [String: String]) -> Bool {
        for condition in [field.visibleWhen, field.visibleWhen2, field.visibleWhen3] {
            guard let condition else { continue }
            let current = values[condition.key] ?? ""
            if condition.equals == ["*nonempty*"] {
                if current.isEmpty { return false }
            } else if !condition.equals.contains(current) {
                return false
            }
        }
        return true
    }

    /// The form's values plus the wizard's derived visibility drivers.
    static func resolvedValues(of wizard: WizardDefinition, values: [String: String]) -> [String: String] {
        guard let derived = wizard.derivedValues else { return values }
        return values.merging(derived(values)) { _, computed in computed }
    }

    private static func yes(_ values: [String: String], _ key: String) -> Bool {
        value(values, key, "no") == "yes"
    }

    private static func append(_ values: [String: String], _ key: String, flag: String,
                               to args: inout [String], unless skipped: String? = nil) {
        let item = value(values, key)
        if !item.isEmpty && item != skipped { args += [flag, item] }
    }

    private static func appendCSV(_ values: [String: String], _ key: String, flag: String, to args: inout [String]) {
        csvValues(values, key).forEach { args += [flag, $0] }
    }

    private static func csvValues(_ values: [String: String], _ key: String) -> [String] {
        value(values, key).split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func isEnvironmentVariableName(_ value: String) -> Bool {
        value.range(
            of: #"^[A-Za-z_][A-Za-z0-9_]*$"#,
            options: .regularExpression
        ) != nil
    }

    private static func flag(_ values: [String: String], _ key: String, _ flag: String, to args: inout [String]) {
        if yes(values, key) { args.append(flag) }
    }

    private static func connector(_ values: [String: String], to args: inout [String]) {
        let selected = value(values, "connector", "all")
        if selected != "all" { args += ["--connector", selected] }
    }
}
