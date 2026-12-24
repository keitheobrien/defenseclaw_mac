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

// Setup wizard contracts against the runtime 1.0.13 TUI (tui/panels/setup.py):
// what each form opens on, and the exact argv an untouched and a filled form
// emit. Compiled into the SetupDefinitionsParityTests harness.

import Foundation

/// config.yaml as the minimal YAMLNode, from nested dictionaries.
func yaml(_ value: Any) -> YAMLNode {
    if let map = value as? [String: Any] { return .mapping(map.mapValues(yaml)) }
    if let list = value as? [Any] { return .sequence(list.map(yaml)) }
    if let flag = value as? Bool { return .scalar(flag ? "true" : "false") }
    return .scalar("\(value)")
}

/// A wizard form as WizardSheet opens it: static defaults, then the live
/// config prefill (non-empty values), then the dependent seeds. The opened
/// values are the baseline of every emit-only-on-change field.
struct OpenedForm {
    let wizard: WizardDefinition
    let raw: YAMLNode
    var values: [String: String]
    var opened: [String: String]

    init(_ id: String, _ raw: YAMLNode = .mapping([:])) {
        wizard = TUIWizards.all.first { $0.id == id }!
        self.raw = raw
        var values: [String: String] = [:]
        for field in wizard.fields { values[field.key] = field.defaultValue }
        if let liveDefaults = wizard.liveDefaults {
            for (key, value) in liveDefaults(raw) where !value.isEmpty { values[key] = value }
        }
        self.values = values
        opened = values
        reseed()
    }

    /// Edit fields; a dependent-field driver re-seeds as the sheet does.
    mutating func set(_ changes: [String: String]) {
        let drivers = Set(wizard.dependentDefaults?.drivers ?? [])
        for (key, value) in changes { values[key] = value }
        if !drivers.isDisjoint(with: changes.keys) { reseed() }
    }

    private mutating func reseed() {
        guard let dependent = wizard.dependentDefaults else { return }
        for (key, value) in dependent.seed(raw, values) {
            values[key] = value
            opened[key] = value
        }
    }

    var visibleKeys: Set<String> {
        let resolved = TUIWizards.resolvedValues(of: wizard, values: values)
        return Set(wizard.fields.filter { TUIWizards.isVisible($0, values: resolved) }.map(\.key))
    }

    var commands: [[String]] {
        let built: [[String]]
        if let builder = wizard.baselineCommandBuilder {
            built = builder(values, opened)
        } else if let builder = wizard.commandBuilder {
            built = builder(values, false)
        } else {
            let resolved = TUIWizards.resolvedValues(of: wizard, values: values)
            let visible = wizard.fields.filter { TUIWizards.isVisible($0, values: resolved) }
            built = [TUIWizards.genericArguments(for: wizard, values: values, seeded: opened, visibleFields: visible)]
        }
        EmittedArgv.record(built)
        return built
    }

    var validation: String? { wizard.validation?(values) }
}

/// Every argv the forms in this file built. The script hands the list to the
/// installed CLI's own parser (with --help appended: a pure parse check, no
/// command runs) when DEFENSECLAW_ARGV_DUMP names a file.
enum EmittedArgv {
    nonisolated(unsafe) static var seen: [[String]] = []

    static func record(_ commands: [[String]]) {
        for command in commands where !command.isEmpty && !seen.contains(command) { seen.append(command) }
    }

    static func writeIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["DEFENSECLAW_ARGV_DUMP"], !path.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: seen, options: [.prettyPrinted]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}

extension SetupDefinitionsParityTests {
    static func runRuntime1013WizardTests() {
        var cloud = OpenedForm("ai-defense", yaml([
            "cisco_ai_defense": ["endpoint": "https://eu.api.inspect.aidefense.security.cisco.com",
                                 "api_key_env": "REGIONAL_KEY", "timeout_ms": "6400"],
            "guardrail": ["scanner_mode": "remote"]
        ]))
        expect(cloud.validation == nil && cloud.commands[0].contains("REGIONAL_KEY")
               && cloud.commands[0].contains("https://eu.api.inspect.aidefense.security.cisco.com")
               && cloud.commands[0].contains("6400") && cloud.commands[0].contains("remote"),
               "opening AI Defense preserves the selected region, environment name, timeout and cloud mode")
        cloud.set(["endpoint": "https://example.invalid/api/v2/inspect/agent"])
        expect(cloud.validation != nil, "the gateway, not the API key field, selects inspection paths")
        cloud.set(["endpoint": "https://example.invalid", "api-key-env": "not a name"])
        expect(cloud.validation != nil, "a credential cannot be entered in place of the env name")
        gatewayOpensOnTheConfiguredGatewayAndSendsOnlyChanges()
        connectorKeepsTheConfiguredScannerMode()
        guardrailUntouchedRunSendsNothing()
        guardrailConnectorScopeSeedsAndReseedsPerConnector()
        guardrailConnectorScopeIsAnAllowList()
        guardrailGlobalScopeCoversJudgeAndApproval()
        guardrailDisableAndValidation()
        sandboxOffersEveryHarnessTheOrganizationAllows()
        sandboxFormSendsMountsAndKeepsUnmanagedTelemetry()
        sandboxMachineCheckFollowsTheDoctor()
        sandboxComputeDriverTextIsTheRuntime1013Text()
        llmProviderGroupsFollowTheProvider()
        splunkCoversEveryPipelineOption()
        credentialsCanRemoveAndListMissing()
        notificationsShowCurrentStateAndSendOnlyChanges()
        discoverySendsProvenanceOnlyWhenChanged()
        newRowsAreHiddenOnLegacyRuntimes()
        taskStatusRatesEveryWizard()
        taskStatusFollowsReadinessAndProbes()
        listedResourcesAreAllowlistedBeforeArgv()
        // Every wizard's untouched form, as a fresh config.yaml opens it.
        for wizard in TUIWizards.all { _ = OpenedForm(wizard.id).commands }
        EmittedArgv.writeIfRequested()
    }

    // MARK: Gateway (finding 1)

    private static func gatewayOpensOnTheConfiguredGatewayAndSendsOnlyChanges() {
        // A config.yaml whose gateway block holds only token_env: the form
        // opens on the loader defaults, never on localhost / 9090 / 9099.
        let bare = yaml(["gateway": ["token_env": "DEFENSECLAW_GATEWAY_TOKEN"]])
        var form = OpenedForm("gateway", bare)
        expect(form.values["host"] == "127.0.0.1" && form.values["port"] == "18789" && form.values["api-port"] == "18970",
               "gateway form opens on the runtime defaults when config.yaml omits the keys")
        expect(form.commands == [["setup", "gateway", "--non-interactive"]],
               "an untouched gateway Run sends no host or port (TUI: setup gateway --non-interactive)")
        expect(TUIWizards.gatewayCommands([:], [:]) == [["setup", "gateway", "--non-interactive"]],
               "the builder alone never invents a host or port")

        let configured = yaml(["gateway": ["host": "10.0.0.5", "port": 19001, "api_port": 19002]])
        form = OpenedForm("gateway", configured)
        expect(form.values["host"] == "10.0.0.5" && form.values["port"] == "19001" && form.values["api-port"] == "19002",
               "gateway form opens on the configured gateway")
        expect(form.commands == [["setup", "gateway", "--non-interactive"]], "configured values are not re-sent")
        form.set(["api-port": "19100"])
        expect(form.commands == [["setup", "gateway", "--non-interactive", "--api-port", "19100"]],
               "only the changed port is sent")
        form.set(["host": "gw.example", "port": "19200", "remote": "yes", "ssm-param": "/dc/token", "ssm-region": "us-east-1",
                  "ssm-profile": "ops", "verify": "no", "token": "private-value"])
        expect(form.commands == [
            ["keys", "set", "OPENCLAW_GATEWAY_TOKEN"],
            ["setup", "gateway", "--non-interactive", "--remote", "--host", "gw.example", "--port", "19200", "--api-port", "19100",
             "--ssm-param", "/dc/token", "--ssm-region", "us-east-1", "--ssm-profile", "ops", "--no-verify"],
        ], "a filled gateway form sends every change and keeps the token off argv")
        expect(!form.commands.flatMap { $0 }.contains("private-value"), "the gateway token never reaches argv")
        expect(TUIWizards.gatewayLiveDefaults(yaml(["gateway": ["port": 0]]))["port"] == "18789", "port 0 is unset")
        expect(TUIWizards.gatewayValidation(["port": "70000"]) != nil && TUIWizards.gatewayValidation(["api-port": "x"]) != nil
               && TUIWizards.gatewayValidation(["port": "18789", "api-port": "18970"]) == nil, "gateway ports are validated")
    }

    // MARK: Connector (finding 5)

    private static func connectorKeepsTheConfiguredScannerMode() {
        let both = yaml(["guardrail": ["scanner_mode": "both"]])
        var form = OpenedForm("connector", both)
        form.set(["connector": "openclaw", "mode": "observe"])
        expect(form.values["scanner-mode"] == "both", "Scanner Mode opens on guardrail.scanner_mode")
        expect(form.commands == [["setup", "openclaw", "--yes", "--mode", "observe"]],
               "an untouched proxy re-run never resets the scanner mode")
        form.set(["scanner-mode": "remote"])
        expect(form.commands == [["setup", "openclaw", "--yes", "--mode", "observe", "--scanner-mode", "remote"]],
               "a changed scanner mode is sent")
        expect(TUIWizards.connectorLiveDefaults(.mapping([:]))["scanner-mode"] == "both",
               "an unset scanner mode is the loader default")
        form = OpenedForm("connector", yaml(["guardrail": ["scanner_mode": "local"]]))
        form.set(["connector": "codex", "mode": "action", "replace": "yes", "workspace": "/tmp/ws", "local-stack": "yes", "restart": "no"])
        expect(form.commands == [["setup", "codex", "--yes", "--mode", "action", "--no-restart", "--replace", "--workspace", "/tmp/ws", "--with-local-stack"]],
               "hook connectors never take --scanner-mode")
    }

    // MARK: Guardrail (finding 2)

    private static let fleet = yaml([
        "claw": ["mode": "codex"],
        "guardrail": [
            "mode": "observe", "scanner_mode": "local", "rule_pack": "default", "block_message": "blocked by policy",
            "hilt": ["enabled": false, "min_severity": "HIGH"],
            "connectors": [
                "codex": ["mode": "action", "rule_pack": "strict", "block_message": "codex says no",
                          "hilt": ["enabled": true, "min_severity": "medium"]],
                "claudecode": ["mode": "observe"],
                "cursor": ["rule_pack": "acme-pack"],
            ],
        ],
    ])

    private static func guardrailUntouchedRunSendsNothing() {
        // Single connector, nothing but a mode on disk: the global form.
        let single = yaml(["claw": ["mode": "codex"], "guardrail": ["mode": "action"]])
        var form = OpenedForm("guardrail", single)
        expect(form.values["scope"] == TUIWizards.guardrailScopeGlobal, "a single-connector install opens on the global scope")
        expect(form.values["mode"] == "action" && form.values["scanner-mode"] == "both" && form.values["port"] == "4000"
               && form.values["detection-strategy"] == "regex_only" && form.values["rule-pack"] == "default",
               "the form opens on the configured values and the loader defaults")
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "codex"]],
               "an untouched global Run names the one connector and changes nothing")
        // A fleet: the selected-connector form, target left explicit.
        form = OpenedForm("guardrail", fleet)
        expect(form.values["scope"] == TUIWizards.guardrailScopeConnector && form.values["connector"] == "",
               "a multi-connector install opens on the connector scope with no target")
        expect(form.validation != nil, "a connector must be chosen")
        form.set(["scope": TUIWizards.guardrailScopeGlobal])
        expect(!form.visibleKeys.contains("connector"), "global scope on a fleet has no connector row")
        expect(form.commands == [["setup", "guardrail", "--non-interactive"]],
               "an untouched global Run on a fleet names no connector and sends no setting")
        expect(form.validation == nil, "global scope on a fleet needs no connector")
    }

    private static func guardrailConnectorScopeSeedsAndReseedsPerConnector() {
        var form = OpenedForm("guardrail", fleet)
        form.set(["connector": "codex"])
        expect(form.values["mode"] == "action" && form.values["rule-pack"] == "strict"
               && form.values["block-message"] == "codex says no" && form.values["human-approval"] == "yes"
               && form.values["hilt-min-severity"] == "MEDIUM",
               "the connector scope opens on the connector's effective policy")
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "codex"]],
               "an untouched connector Run never downgrades an action connector or resets its pack")
        // Another connector: its own policy, not the previous one's.
        form.set(["connector": "claudecode"])
        expect(form.values["mode"] == "observe" && form.values["rule-pack"] == "default"
               && form.values["block-message"] == "blocked by policy" && form.values["human-approval"] == "no"
               && form.values["hilt-min-severity"] == "HIGH",
               "changing the connector re-seeds mode, pack, message and approval (inherited global values)")
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "claudecode"]],
               "the re-seeded values are the new baseline")
        form.set(["mode": "action", "human-approval": "yes", "hilt-min-severity": "CRITICAL", "block-message": "", "restart": "no"])
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "claudecode", "--mode", "action",
                                  "--block-message", "", "--human-approval", "--hilt-min-severity", "CRITICAL", "--no-restart"]],
               "connector edits are sent, an emptied block message included")
        // A custom pack is shown and never sent; picking a preset replaces it.
        form.set(["connector": "cursor", "restart": "yes"])
        expect(form.values["rule-pack"] == "custom (acme-pack)", "an off-catalog pack shows as custom")
        expect(!form.commands[0].contains("--rule-pack"), "a custom pack is never sent")
        form.set(["rule-pack": "permissive"])
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "cursor", "--rule-pack", "permissive"]],
               "a picked preset replaces the custom pack")
        // Back to global: the global values, not the last connector's.
        form.set(["scope": TUIWizards.guardrailScopeGlobal])
        expect(form.values["mode"] == "observe" && form.values["rule-pack"] == "default",
               "a scope change re-seeds from the global policy")
    }

    private static func guardrailConnectorScopeIsAnAllowList() {
        var form = OpenedForm("guardrail", fleet)
        form.set(["connector": "codex"])
        let hidden: Set<String> = ["scanner-mode", "port", "detection-strategy", "judge-provider", "judge-model", "llm-role"]
        expect(hidden.isDisjoint(with: form.visibleKeys), "the global rows are hidden in connector scope")
        // Stale or injected global values must not reach a connector Run.
        form.values["scanner-mode"] = "remote"
        form.values["port"] = "4100"
        form.values["detection-strategy"] = "judge_first"
        form.values["judge-model"] = "claude-haiku-4-5"
        form.values["judge-insecure-skip-verify"] = "yes"
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "codex"]],
               "connector scope never leaks scanner, port, strategy or judge flags")
        // A connector outside the static allowlist never reaches argv.
        form.values["connector"] = "codex; rm -rf /"
        expect(form.validation != nil && !form.commands[0].contains("--connector"), "an unsupported connector is refused")
        form.values["connector"] = "hermes"
        expect(form.validation?.contains("not active") == true, "a fleet's roster is authoritative")
        expect(TUIWizards.choiceOptions(wizardID: "guardrail", fieldKey: "connector", options: [""] + TUIWizards.connectors, values: form.values)
               == ["", "codex", "claudecode", "cursor"], "the Connector row offers a fleet's active members only")
        expect(TUIWizards.choiceOptions(wizardID: "guardrail", fieldKey: "connector", options: [""] + TUIWizards.connectors, values: ["active-connectors": "codex"]).count == 13
               && TUIWizards.choiceOptions(wizardID: "guardrail", fieldKey: "mode", options: ["observe", "action"], values: form.values) == ["observe", "action"],
               "a single-connector install, and every other row, keeps its catalog")
    }

    private static func guardrailGlobalScopeCoversJudgeAndApproval() {
        let single = yaml(["claw": ["mode": "codex"], "guardrail": ["mode": "observe", "scanner_mode": "local", "port": 4000],
                           "llm": ["provider": "anthropic", "model": "claude-haiku-4-5", "api_key_env": "DEFENSECLAW_LLM_KEY"]])
        var form = OpenedForm("guardrail", single)
        expect(form.values["judge-provider"] == "anthropic" && form.values["judge-model"] == "claude-haiku-4-5"
               && form.values["judge-api-key-env"] == "DEFENSECLAW_LLM_KEY", "the judge rows open on the unified llm block")
        expect(!form.visibleKeys.contains("judge-model"), "the judge group is hidden for regex_only")
        form.set(["detection-strategy": "regex_judge"])
        expect(form.visibleKeys.isSuperset(of: ["judge-provider", "judge-model", "judge-api-key-env", "judge-api-base", "llm-role", "inherit-from"]),
               "a judge strategy shows the judge group")
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "codex", "--detection-strategy", "regex_judge",
                                  "--judge-hook-connectors", "all"]],
               "turning the judge on in global scope covers every active connector")
        form.set(["mode": "action", "scanner-mode": "both", "port": "4100", "rule-pack": "strict",
                  "judge-provider": "bedrock", "judge-model": "anthropic.claude-haiku", "judge-api-key-env": "AWS_BEARER_TOKEN_BEDROCK",
                  "judge-api-base": "https://bedrock.example", "judge-instance-name": "corp", "llm-role": "judge_and_agent",
                  "inherit-from": "scanners.skill", "judge-bedrock-region": "us-east-1", "judge-bedrock-auth-mode": "iam_credentials",
                  "judge-bedrock-access-key-env": "AWS_ACCESS_KEY_ID", "judge-bedrock-secret-key-env": "AWS_SECRET_ACCESS_KEY",
                  "judge-bedrock-session-token-env": "AWS_SESSION_TOKEN", "judge-bedrock-profile-name": "stale-profile",
                  "judge-bedrock-inference-profile": "us.", "judge-bedrock-deployment": "fast=a, smart=b",
                  "judge-vertex-project-id": "stale-project", "judge-tls-ca-cert-file": "/etc/ca.pem",
                  "judge-insecure-skip-verify": "yes", "human-approval": "yes", "hilt-min-severity": "LOW"])
        expect(form.commands == [[
            "setup", "guardrail", "--non-interactive", "--connector", "codex", "--mode", "action", "--scanner-mode", "both",
            "--port", "4100", "--detection-strategy", "regex_judge", "--rule-pack", "strict",
            "--judge-api-key-env", "AWS_BEARER_TOKEN_BEDROCK", "--judge-api-base", "https://bedrock.example",
            "--judge-instance-name", "corp", "--llm-role", "judge_and_agent", "--inherit-from", "scanners.skill",
            "--judge-bedrock-region", "us-east-1", "--judge-bedrock-auth-mode", "iam_credentials",
            "--judge-bedrock-access-key-env", "AWS_ACCESS_KEY_ID", "--judge-bedrock-secret-key-env", "AWS_SECRET_ACCESS_KEY",
            "--judge-bedrock-session-token-env", "AWS_SESSION_TOKEN", "--judge-bedrock-inference-profile", "us.",
            "--judge-bedrock-deployment", "fast=a", "--judge-bedrock-deployment", "smart=b",
            "--judge-tls-ca-cert-file", "/etc/ca.pem", "--judge-insecure-skip-verify",
            "--human-approval", "--hilt-min-severity", "LOW", "--judge-model", "bedrock/anthropic.claude-haiku",
            "--judge-hook-connectors", "all",
        ]], "a filled global form sends each change once and drops the hidden provider groups")
        // Vertex and Azure groups follow the provider.
        form.set(["judge-provider": "vertex_ai", "judge-vertex-project-id": "proj", "judge-vertex-region": "us-central1",
                  "judge-vertex-auth-mode": "adc", "judge-vertex-service-account-json-env": "GOOGLE_APPLICATION_CREDENTIALS"])
        let vertex = form.commands[0]
        expect(value(after: "--judge-vertex-project-id", in: vertex) == "proj" && value(after: "--judge-vertex-auth-mode", in: vertex) == "adc"
               && !vertex.contains("--judge-bedrock-region") && value(after: "--judge-model", in: vertex) == "vertex_ai/anthropic.claude-haiku",
               "the Vertex group replaces the Bedrock one")
        form.set(["judge-provider": "azure", "judge-azure-endpoint": "https://x.openai.azure.com", "judge-azure-api-version": "2024-10-21",
                  "judge-azure-auth-mode": "managed_identity", "judge-azure-deployment-alias": "gpt=dep1,mini=dep2"])
        let azure = form.commands[0]
        expect(value(after: "--judge-azure-endpoint", in: azure) == "https://x.openai.azure.com"
               && azure.filter { $0 == "--judge-azure-deployment-alias" }.count == 2 && !azure.contains("--judge-vertex-project-id"),
               "the Azure group replaces the Vertex one")
        // A gate the operator already listed is left alone.
        let gated = yaml(["claw": ["mode": "codex"], "guardrail": ["judge": ["hook_connectors": ["codex"]]]])
        form = OpenedForm("guardrail", gated)
        form.set(["detection-strategy": "judge_first"])
        expect(!form.commands[0].contains("--judge-hook-connectors"), "an operator's judge gate is not widened")
        // A configured judge opens the form on its strategy and model.
        let judged = yaml(["claw": ["mode": "codex"], "guardrail": ["detection_strategy": "regex_judge",
                           "judge": ["enabled": true, "model": "bedrock/claude", "api_key_env": "JUDGE_KEY"]]])
        form = OpenedForm("guardrail", judged)
        expect(form.values["detection-strategy"] == "regex_judge" && form.values["judge-provider"] == "bedrock"
               && form.values["judge-model"] == "claude" && form.values["judge-api-key-env"] == "JUDGE_KEY",
               "a configured judge is shown as configured")
        expect(form.commands == [["setup", "guardrail", "--non-interactive", "--connector", "codex"]],
               "an untouched Run never re-sends, or turns off, a configured judge")
        expect(TUIWizards.guardrailStrategySeed(yaml(["guardrail": ["judge": ["enabled": true]]])) == "regex_judge"
               && TUIWizards.guardrailStrategySeed(.mapping([:])) == "regex_only",
               "the unset strategy is the loader default, shown as regex_only while the judge is off")
    }

    // MARK: LLM (finding 8)

    private static func llmProviderGroupsFollowTheProvider() {
        var form = OpenedForm("llm", yaml(["llm": ["provider": "anthropic", "model": "claude-haiku-4-5"]]))
        expect(form.commands == [["setup", "llm", "--provider", "anthropic", "--model", "claude-haiku-4-5", "--role", "unified",
                                  "--api-key-env", "DEFENSECLAW_LLM_KEY", "--timeout", "30", "--max-retries", "2", "--non-interactive"]],
               "an untouched LLM form re-states the configured block, as the TUI does")
        let groupKeys: Set<String> = ["bedrock-access-key-env", "bedrock-profile-name", "vertex-project-id", "azure-endpoint", "tls-ca-cert-file"]
        expect(groupKeys.isDisjoint(with: form.visibleKeys), "no provider group shows for anthropic")
        // Bedrock with IAM credentials.
        form.set(["provider": "bedrock", "model": "anthropic.claude-haiku", "instance-name": "corp", "bedrock-region": "us-east-1",
                  "bedrock-auth-mode": "iam_credentials", "bedrock-access-key-env": "AWS_ACCESS_KEY_ID",
                  "bedrock-secret-key-env": "AWS_SECRET_ACCESS_KEY", "bedrock-session-token-env": "AWS_SESSION_TOKEN",
                  "bedrock-profile-name": "stale", "bedrock-inference-profile": "us.", "bedrock-deployment": "fast=a, smart=b",
                  "tls-ca-cert-file": "/etc/ca.pem", "inherit-from": "guardrail.judge", "ping": "yes", "vertex-project-id": "stale"])
        expect(form.visibleKeys.isSuperset(of: ["bedrock-access-key-env", "bedrock-secret-key-env", "bedrock-session-token-env", "tls-ca-cert-file"])
               && !form.visibleKeys.contains("bedrock-profile-name") && !form.visibleKeys.contains("vertex-project-id"),
               "the IAM rows show for iam_credentials only")
        expect(form.commands == [[
            "setup", "llm", "--provider", "bedrock", "--model", "anthropic.claude-haiku", "--role", "unified",
            "--api-key-env", "DEFENSECLAW_LLM_KEY", "--timeout", "30", "--max-retries", "2", "--instance-name", "corp",
            "--bedrock-region", "us-east-1", "--bedrock-auth-mode", "iam_credentials", "--bedrock-access-key-env", "AWS_ACCESS_KEY_ID",
            "--bedrock-secret-key-env", "AWS_SECRET_ACCESS_KEY", "--bedrock-session-token-env", "AWS_SESSION_TOKEN",
            "--bedrock-inference-profile", "us.", "--bedrock-deployment", "fast=a", "--bedrock-deployment", "smart=b",
            "--tls-ca-cert-file", "/etc/ca.pem", "--inherit-from", "guardrail.judge", "--ping", "--non-interactive",
        ]], "a filled Bedrock form sends its group and drops the hidden rows")
        form.set(["bedrock-auth-mode": "profile", "bedrock-profile-name": "ops"])
        expect(value(after: "--bedrock-profile-name", in: form.commands[0]) == "ops" && !form.commands[0].contains("--bedrock-access-key-env"),
               "a profile replaces the IAM rows")
        // Vertex AI.
        form.set(["provider": "vertex_ai", "vertex-project-id": "proj", "vertex-region": "us-central1", "vertex-auth-mode": "service_account",
                  "vertex-service-account-json-env": "GOOGLE_APPLICATION_CREDENTIALS", "insecure-skip-verify": "yes", "tls-ca-cert-file": ""])
        let vertex = form.commands[0]
        expect(value(after: "--vertex-project-id", in: vertex) == "proj" && value(after: "--vertex-region", in: vertex) == "us-central1"
               && value(after: "--vertex-auth-mode", in: vertex) == "service_account"
               && value(after: "--vertex-service-account-json-env", in: vertex) == "GOOGLE_APPLICATION_CREDENTIALS"
               && vertex.contains("--insecure-skip-verify") && !vertex.contains("--bedrock-region"), "the Vertex group")
        // Azure.
        form.set(["provider": "azure", "azure-endpoint": "https://x.openai.azure.com", "azure-api-version": "2024-10-21",
                  "azure-auth-mode": "managed_identity", "azure-deployment-alias": "gpt=dep1,mini=dep2", "insecure-skip-verify": "no"])
        let azure = form.commands[0]
        expect(value(after: "--azure-endpoint", in: azure) == "https://x.openai.azure.com" && value(after: "--azure-api-version", in: azure) == "2024-10-21"
               && value(after: "--azure-auth-mode", in: azure) == "managed_identity"
               && azure.filter { $0 == "--azure-deployment-alias" }.count == 2 && !azure.contains("--vertex-project-id"), "the Azure group")
        // A provider with no TLS group never sends TLS rows; an unknown inherit source never reaches argv.
        form.set(["provider": "openai", "tls-ca-cert-file": "/etc/ca.pem", "insecure-skip-verify": "yes", "inherit-from": "not.a.block", "ping": "no"])
        let openai = form.commands[0]
        expect(!openai.contains("--tls-ca-cert-file") && !openai.contains("--insecure-skip-verify") && !openai.contains("--inherit-from")
               && !openai.contains("--ping") && !openai.contains("--no-ping"), "hidden TLS rows and an off ping are not sent")
        expect(TUIWizards.llmValidation(["provider": "custom", "model": "m", "tls-ca-cert-file": "/x", "insecure-skip-verify": "yes"]) != nil,
               "a CA bundle and disabled verification exclude each other")
        // The key still travels through keys set on stdin.
        form.set(["api-key": "private-value", "api-key-env": "OPENAI_API_KEY"])
        expect(form.commands.first == ["keys", "set", "OPENAI_API_KEY"] && !form.commands.flatMap { $0 }.contains("private-value"),
               "the API key never reaches argv")
    }

    // MARK: Splunk, Credentials, Notifications, AI Discovery (finding 10)

    private static func splunkCoversEveryPipelineOption() {
        var form = OpenedForm("splunk")
        form.set(["realm": "us1"])
        expect(form.commands == [["setup", "splunk", "--o11y", "--non-interactive", "--realm", "us1"]],
               "the O11y signal switches are sent only when changed")
        form.set(["app-name": "dc-prod", "traces": "no", "metrics": "no", "logs-export": "yes", "apply-dashboards": "yes",
                  "index": "stale", "hec-endpoint": "https://stale:8088"])
        expect(form.commands == [
            ["setup", "splunk", "--o11y", "--non-interactive", "--realm", "us1", "--app-name", "dc-prod", "--no-traces", "--no-metrics", "--logs-export"],
            ["setup", "splunk", "dashboards", "apply", "--yes"],
        ], "O11y: app name, changed signals and the dashboards follow-up; HEC rows stay out")
        form = OpenedForm("splunk")
        form.set(["mode": "enterprise", "hec-endpoint": "https://splunk.example:8088", "index": "dc", "source": "defenseclaw",
                  "sourcetype": "_json", "skip-test": "yes", "realm": "stale", "apply-dashboards": "yes"])
        expect(form.commands == [["setup", "splunk", "--enterprise", "--non-interactive", "--hec-endpoint", "https://splunk.example:8088",
                                  "--skip-test", "--index", "dc", "--source", "defenseclaw", "--sourcetype", "_json"]],
               "enterprise: HEC routing rows, no O11y rows, no dashboards")
        form = OpenedForm("splunk")
        form.set(["mode": "local-docker"])
        expect(form.validation != nil, "the local pipeline needs the license")
        form.set(["accept-splunk-license": "yes", "index": "defenseclaw_local"])
        expect(form.commands == [["setup", "splunk", "--logs", "--non-interactive", "--index", "defenseclaw_local", "--accept-splunk-license"]],
               "local Docker")
        form.set(["mode": "custom"])
        expect(form.validation != nil && form.commands.isEmpty, "custom needs a pipeline")
        form.set(["enable-o11y": "yes", "enable-enterprise": "yes", "realm": "eu0", "hec-endpoint": "https://h:8088", "accept-splunk-license": "no"])
        expect(form.commands == [["setup", "splunk", "--o11y", "--enterprise", "--non-interactive", "--realm", "eu0",
                                  "--hec-endpoint", "https://h:8088", "--index", "defenseclaw_local"]] && form.validation == nil,
               "custom combines pipelines")
        form.set(["disable": "yes", "apply-dashboards": "yes"])
        expect(form.commands.count == 1 && form.commands[0].last == "--disable", "disable sends --disable and applies no dashboards")
        expect(!TUIWizards.all.first { $0.id == "splunk" }!.fields.contains { $0.key == "show-credentials" },
               "--show-credentials is not offered: Activity would record the printed secrets")
    }

    private static func credentialsCanRemoveAndListMissing() {
        var form = OpenedForm("credentials")
        expect(form.commands == [["keys", "list", "--json"]], "list is the default")
        form.set(["action": "list-missing"])
        expect(form.commands == [["keys", "list", "--missing-only"]], "the missing required keys, without prompting")
        form.set(["action": "remove"])
        expect(form.validation != nil && form.visibleKeys.contains("env") && !form.visibleKeys.contains("secret"), "remove needs a name, no secret")
        form.set(["env": "OPENAI_API_KEY"])
        expect(form.commands == [["keys", "remove", "OPENAI_API_KEY", "--yes"]] && form.validation == nil, "keys remove NAME --yes")
        form.set(["env": "--value"])
        expect(form.validation != nil && form.commands.isEmpty, "a name that is not an env var name never reaches argv")
        form.set(["action": "set", "env": "OPENAI_API_KEY", "secret": "private-value"])
        expect(form.commands == [["keys", "set", "OPENAI_API_KEY"]], "set keeps the value on stdin")
    }

    private static func notificationsShowCurrentStateAndSendOnlyChanges() {
        let config = yaml(["notifications": ["block_enforced": false, "block_would_block": true, "sources": ["guardrail": false]]])
        var form = OpenedForm("notification-routing", config)
        expect(form.values["block_enforced"] == "no" && form.values["block_would_block"] == "yes" && form.values["hitl_approval"] == "yes"
               && form.values["sources.guardrail"] == "no" && form.values["sources.hook"] == "yes",
               "each toggle shows the slot's current state, its default when unset")
        expect(form.commands.isEmpty, "an untouched form changes nothing")
        form.set(["block_enforced": "yes", "sources.guardrail": "yes", "hitl_approval": "no"])
        expect(form.commands == [
            ["setup", "notifications-set", "block_enforced", "on", "--no-restart"],
            ["setup", "notifications-set", "hitl_approval", "off", "--no-restart"],
            ["setup", "notifications-set", "sources.guardrail", "on"],
        ], "one command per changed toggle; the gateway restarts once, after the last")
        form.set(["restart": "no"])
        expect(form.commands.allSatisfy { $0.last == "--no-restart" }, "no restart when asked")
        let fresh = OpenedForm("notification-routing")
        expect(fresh.values["block_would_block"] == "no" && fresh.values["block_enforced"] == "yes", "the runtime's slot defaults")
    }

    private static func discoverySendsProvenanceOnlyWhenChanged() {
        var form = OpenedForm("ai-discovery", yaml(["ai_discovery": ["enabled": true, "lookup_model_provenance_online": true]]))
        expect(form.values["lookup-model-provenance-online"] == "yes", "the toggle opens on the configured choice")
        expect(!form.commands[0].contains { $0.contains("lookup-model-provenance-online") }, "an untouched toggle sends no flag")
        form.set(["lookup-model-provenance-online": "no"])
        expect(form.commands[0].contains("--no-lookup-model-provenance-online"), "turning it off is sent")
        form = OpenedForm("ai-discovery")
        form.set(["lookup-model-provenance-online": "yes"])
        expect(form.commands[0].contains("--lookup-model-provenance-online"), "turning it on is sent")
        form.set(["enable": "no"])
        expect(form.commands == [["agent", "discovery", "disable", "--yes"]], "disable drops every tuning flag")
    }

    /// Runtime 1.0.x rows are hidden on an older or unknown runtime, and a
    /// hidden row never reaches argv.
    private static func newRowsAreHiddenOnLegacyRuntimes() {
        func keys(_ id: String, major: Int?) -> Set<String> {
            Set(TUIWizards.fields(of: TUIWizards.all.first { $0.id == id }!, runtimeMajor: major).map(\.key))
        }
        let guardrailNew: Set<String> = ["port", "human-approval", "hilt-min-severity", "restart", "disable", "llm-role", "judge-bedrock-region", "judge-tls-ca-cert-file"]
        expect(guardrailNew.isSubset(of: keys("guardrail", major: 1)) && guardrailNew.isDisjoint(with: keys("guardrail", major: 0))
               && guardrailNew.isDisjoint(with: keys("guardrail", major: nil)), "guardrail 1.0 rows")
        expect(keys("guardrail", major: 0).isSuperset(of: ["scope", "connector", "mode", "scanner-mode", "detection-strategy", "rule-pack", "judge-model", "block-message"]),
               "the pre-1.0 guardrail rows stay")
        let llmNew: Set<String> = ["instance-name", "vertex-project-id", "azure-endpoint", "tls-ca-cert-file", "inherit-from", "ping"]
        expect(llmNew.isSubset(of: keys("llm", major: 1)) && llmNew.isDisjoint(with: keys("llm", major: 0)), "llm 1.0 rows")
        expect(!keys("ai-discovery", major: 0).contains("lookup-model-provenance-online")
               && !keys("splunk", major: 0).contains("app-name"), "discovery and splunk 1.0 rows")
        let legacyActions = TUIWizards.fields(of: TUIWizards.all.first { $0.id == "credentials" }!, runtimeMajor: 0).first { $0.key == "action" }!
        if case .choice(let options) = legacyActions.kind {
            expect(options == ["list", "check", "set"], "pre-1.0 credentials keep their three actions")
        } else {
            expect(false, "credentials action is a choice")
        }
        // An untouched form on a legacy runtime: the hidden rows keep their
        // defaults, so the builders send none of the 1.0 flags.
        let legacy = OpenedForm("guardrail", yaml(["claw": ["mode": "codex"]]))
        expect(legacy.commands == [["setup", "guardrail", "--non-interactive", "--connector", "codex"]], "no 1.0 flag without an edit")
    }

    // MARK: Setup centre status (finding 7)

    private static func status(_ id: String, _ raw: YAMLNode, reachable: Bool? = true,
                               credentials: SetupTaskCatalog.Credentials? = nil,
                               destinations: [SetupTaskCatalog.Destination]? = nil) -> String? {
        SetupTaskCatalog.status(for: id, .init(raw: raw, gatewayReachable: reachable, credentials: credentials, destinations: destinations))?.label
    }

    private static func taskStatusRatesEveryWizard() {
        // A fresh config.yaml: nothing set up.
        let empty = YAMLNode.mapping([:])
        expect(status("connector", empty) == "! no agent yet", "no connector needs attention")
        expect(status("guardrail", empty) == "! off" && status("guardrail-actions", empty) == "○ guardrail off", "guardrail off")
        expect(status("llm", empty) == "! not set", "an LLM is needed while no hook-only agent is set up")
        expect(status("skill-scanner", empty) == "✓ quiet · LLM" && status("mcp-scanner", empty) == "✓ auto analyzers", "scanner defaults")
        let noScanners = yaml(["scanners": ["codeguard": ""]])
        expect(status("skill-scanner", noScanners) == "! not configured" && status("mcp-scanner", noScanners) == "! not configured",
               "an emptied scanners.codeguard has no scanner config")
        expect(status("sandbox", empty) == "○ not set up" && status("acp-guard", empty) == "○ not set up"
               && status("semantic-routing", empty) == "○ not set up", "off tasks read not set up")
        expect(status("ai-discovery", empty) == "○ off" && status("webhooks", empty) == "○ none" && status("registries", empty) == "○ none added"
               && status("custom-providers", empty) == "○ none" && status("trusted-paths", empty) == "✓ defaults"
               && status("token-rotation", empty) == "– on demand" && status("redaction", empty) == "○ unredacted", "defaults")
        expect(status("notification-routing", empty) == "✓ on", "notifications default to on for macOS")
        expect(status("gateway", empty) == "✓ 127.0.0.1:18970" && status("gateway", empty, reachable: false) == "! not running", "gateway")
        expect(status("credentials", empty) == "○ not checked yet", "credentials before the probe")
        expect(status("observability", empty) == nil && status("splunk", empty) == nil && status("splunk-dashboards", empty) == nil
               && status("local-observability", empty) == nil, "plan-rated tasks have no status before the plan loads")
        expect(status("ai-defense", empty) == nil && status("galileo", empty) == nil, "Mac-only wizards have no TUI status")
        // Every wizard the app lists is either rated or knowingly unrated.
        let plan: [SetupTaskCatalog.Destination] = []
        let unrated = TUIWizards.all.map(\.id).filter { status($0, empty, destinations: plan) == nil }
        expect(unrated == ["ai-defense", "galileo"], "every TUI task has a status: \(unrated)")

        // A configured fleet.
        let fleet = yaml([
            "config_version": 9,
            "claw": ["mode": "codex"],
            "llm": ["provider": "anthropic", "model": "claude-haiku-4-5", "instance_name": "corp"],
            "scanners": ["codeguard": "/opt/codeguard", "skill_scanner": ["policy": "strict", "use_llm": false],
                         "mcp_scanner": ["analyzers": ["yara", "llm"]]],
            "guardrail": ["enabled": true, "mode": "action",
                          "connectors": ["codex": ["mode": "action"], "cursor": ["mode": "observe"], "hermes": ["enabled": false]]],
            "openshell": ["enabled": true, "profile": "balanced"],
            "acp": ["enabled": true, "mode": "action"],
            "routing": ["enabled": true, "classifier": "rules"],
            "ai_discovery": ["enabled": true, "mode": "passive", "trusted_binary_prefixes": ["/opt/a", "/opt/b"]],
            "notifications": ["enabled": false],
            "webhooks": [["name": "a", "enabled": true], ["name": "b", "enabled": false], ["name": "c"]],
            "registries": ["sources": [["id": "x"], ["id": "y", "enabled": false]]],
            "gateway": ["api_bind": "0.0.0.0", "api_port": 19000],
            "observability": ["defaults": ["redaction_profile": "sensitive"]],
        ])
        expect(status("connector", fleet) == "✓ 2 agents, 1 off", "a turned-off connector is not protected")
        expect(status("guardrail", fleet) == "✓ on · action, 1 observe", "mixed modes: \(status("guardrail", fleet) ?? "")")
        expect(status("guardrail-actions", fleet) == "✓ fail open", "default-tier packs open on an outage")
        expect(status("llm", fleet) == "✓ anthropic/claude-ha…", "the model is shortened to the column's 20 characters")
        expect(status("skill-scanner", fleet) == "✓ strict" && status("mcp-scanner", fleet) == "✓ yara,llm analyzers", "scanners")
        expect(status("sandbox", fleet) == "✓ on · balanced", "sandbox.enabled / sandbox.profile from a config_version 9 file")
        let v10 = yaml(["config_version": 10, "sandbox": ["enabled": true]])
        expect(status("sandbox", v10) == "✓ on · pack default", "and from a config_version 10 file")
        expect(status("acp-guard", fleet) == "✓ on · action" && status("semantic-routing", fleet) == "✓ on · rules"
               && status("ai-discovery", fleet) == "✓ on · passive" && status("trusted-paths", fleet) == "✓ defaults + 2"
               && status("notification-routing", fleet) == "○ off" && status("webhooks", fleet) == "✓ 1 webhook"
               && status("registries", fleet) == "✓ 1 catalog" && status("custom-providers", fleet) == "✓ using corp"
               && status("gateway", fleet) == "✓ 0.0.0.0:19000" && status("redaction", fleet) == "✓ on · sensitive", "configured tasks")
        // Fail modes: a saved one wins, then the pack tier.
        let strict = yaml(["claw": ["mode": "codex"], "guardrail": ["enabled": true, "rule_pack": "strict",
                           "connectors": ["codex": [:] as [String: Any], "cursor": ["hook_fail_mode": "open"], "amp": ["rule_pack": "permissive"]]]])
        expect(status("guardrail-actions", strict) == "✓ fail open, 1 closed", "connector overrides and tiers: \(status("guardrail-actions", strict) ?? "")")
        let custom = yaml(["claw": ["mode": "codex"], "guardrail": ["enabled": true, "rule_pack": "acme"]])
        expect(status("guardrail-actions", custom) == "✓ on", "a custom pack's tier is its manifest's: not guessed")
        let managed = yaml(["deployment_mode": "managed_enterprise", "claw": ["mode": "codex"], "guardrail": ["enabled": true]])
        expect(status("guardrail-actions", managed) == "✓ on", "a managed deployment's default is the administrator's: not guessed")
        expect(SetupTaskStatus(state: .attention).label == "! needs attention" && SetupTaskStatus(state: .notApplicable).label == "– n/a", "default texts")
    }

    private static func taskStatusFollowsReadinessAndProbes() {
        // A hook-only install with the judge off needs no LLM.
        let hookOnly = yaml(["claw": ["mode": "codex"], "guardrail": ["enabled": true]])
        expect(status("llm", hookOnly) == "○ not needed", "rules-only installs need no LLM")
        expect(SetupTaskCatalog.readinessProblems(.init(raw: hookOnly, gatewayReachable: true)).isEmpty, "nothing needs attention")
        let proxy = yaml(["claw": ["mode": "openclaw"], "guardrail": ["enabled": true]])
        expect(status("llm", proxy) == "! not set", "a proxy connector needs the LLM")
        let regional = yaml(["claw": ["mode": "codex"], "llm": ["provider": "bedrock", "model": "claude"]])
        expect(status("llm", regional) == "! no region", "a regional provider needs its region")
        let llmProblems = SetupTaskCatalog.problems(for: "llm", .init(raw: regional))
        expect(llmProblems == [.init(title: "Regional Provider", detail: "bedrock selected but no region configured.", fix: "defenseclaw setup llm")],
               "the task's own problems carry the fix")
        let azure = yaml(["claw": ["mode": "codex"], "llm": ["provider": "azure", "model": "gpt", "azure": ["endpoint": "https://x.openai.azure.com"]]])
        expect(status("llm", azure) == "✓ azure/gpt", "an Azure endpoint stands in for a region")
        // Gateway reachability is the gateway task's, nobody else's.
        let saved = UUID()
        func clears(_ pending: UUID?, _ success: Bool, _ args: [String]) -> Bool {
            SetupTaskCatalog.clearsRestart(pending: pending, startedWith: saved, succeeded: success,
                                           binary: "defenseclaw-gateway", arguments: args)
        }
        expect(clears(saved, true, ["restart"]), "a completed restart acknowledges its save")
        expect(!clears(saved, false, ["restart"]) && !clears(UUID(), true, ["restart"])
               && !clears(saved, true, ["status"]), "failed, stale, and unrelated commands keep the reminder")
        var checks = SetupTaskCatalog.Inputs(raw: yaml([
            "asset_policy": ["enabled": true, "mcp": ["registry_required": true, "registry": []]]
        ]), gatewayReachable: true, destinations: [
            .init(name: "export", enabled: true), .init(name: "off"), .init(name: "local", enabled: true, generated: true)
        ], failingExports: ["local", "off", "export"], restartPending: true)
        expect(SetupTaskCatalog.status(for: "registries", checks)?.state == .attention, "required registry has no promoted entries")
        expect(SetupTaskCatalog.status(for: "gateway", checks)?.state == .attention, "saved changes need restart")
        expect(SetupTaskCatalog.problems(for: "observability", checks).first?.detail.contains("1 export failing") == true,
               "only enabled non-generated exports count")
        checks.raw = hookOnly
        checks.restartPending = false
        checks.gatewayReachable = false
        expect(SetupTaskCatalog.problems(for: "observability", checks).isEmpty, "ignore stale export health")
        expect(SetupTaskCatalog.problems(for: "registries", checks).isEmpty, "disabled policy does not require registries")
        let down = SetupTaskCatalog.Inputs(raw: hookOnly, gatewayReachable: false)
        expect(SetupTaskCatalog.problems(for: "gateway", down).map(\.fix) == ["defenseclaw-gateway start"]
               && SetupTaskCatalog.problems(for: "guardrail", down).isEmpty, "check owners")
        // The keys listing.
        let keys = """
        [{"env_name": "DEFENSECLAW_LLM_KEY", "requirement": "REQUIRED", "set": false},
         {"env_name": "OPENAI_API_KEY", "requirement": "OPTIONAL", "set": false},
         {"env_name": "CISCO_AI_DEFENSE_API_KEY", "requirement": "required", "set": true}]
        """
        let credentials = SetupTaskCatalog.credentials(fromKeysList: "warning: noise\n" + keys)!
        expect(credentials.rows == 3 && credentials.missingRequired == ["DEFENSECLAW_LLM_KEY"], "required and unset rows are missing")
        let alternate = SetupTaskCatalog.credentials(fromKeysList: #"[{"EnvName":"TEST_KEY","Set":true,"Requirement":"OPTIONAL","value":"never_display"}]"#)
        expect(alternate?.entries.first == .init(name: "TEST_KEY", requirement: "optional", configured: true),
               "older key spellings project only status metadata")
        expect(SetupTaskCatalog.credentials(fromKeysList: #"[{"env_name":"bad name"}]"#) == nil, "reject invalid key names")
        expect(status("credentials", hookOnly, credentials: credentials) == "! 1 missing", "missing keys need attention")
        expect(status("credentials", hookOnly, credentials: .init(rows: 3)) == "✓ none missing", "all set")
        expect(status("credentials", hookOnly, credentials: .init(error: "boom")) == "! couldn't list keys", "a failed listing")
        expect(SetupTaskCatalog.credentials(fromKeysList: "no json") == nil, "no listing")
        // The observability plan.
        let plan = SetupTaskCatalog.destinations(fromObservabilityList: """
        [{"name": "local-sqlite", "kind": "sqlite", "enabled": true, "generated": true},
         {"name": "o11y", "kind": "otlp", "redaction": "unredacted (none)", "preset": "splunk-o11y", "enabled": true, "generated": false},
         {"name": "hec", "kind": "splunk_hec", "enabled": true, "generated": false},
         {"name": "lab", "kind": "otlp", "preset": "local-otlp", "enabled": false, "generated": false}]
        """)!
        expect(plan[1].redaction == "unredacted (none)", "destination redaction comes from the runtime")
        expect(plan.count == 4 && plan[1].preset == "splunk-o11y" && plan[0].generated, "the plan's rows")
        expect(status("observability", hookOnly, destinations: plan) == "✓ 2 exports + local", "exports beside the built-in store")
        expect(status("splunk", hookOnly, destinations: plan) == "✓ 2 destinations", "Splunk destinations by kind or preset")
        expect(status("splunk-dashboards", hookOnly, destinations: plan) == "– on demand", "dashboards need the O11y destination")
        expect(status("local-observability", hookOnly, destinations: plan) == "○ not set up", "a disabled local stack is not wired up")
        let localOnly = [plan[0]]
        expect(status("observability", hookOnly, destinations: localOnly) == "○ local only" && status("splunk", hookOnly, destinations: localOnly) == "○ not set up"
               && status("splunk-dashboards", hookOnly, destinations: localOnly) == "○ needs Splunk O11y", "local only")
        expect(status("observability", hookOnly, destinations: [plan[1]]) == "✓ 1 destination", "without the local store")
    }

    // MARK: Existing destinations and webhooks (finding 9)

    private static func listedResourcesAreAllowlistedBeforeArgv() {
        let destinations = """
        note: plan compiled
        [{"name": "local-sqlite", "kind": "sqlite", "enabled": true, "generated": true},
         {"name": "splunk-o11y", "kind": "otlp", "enabled": true, "generated": false},
         {"name": "Lab.OTLP_2", "kind": "otlp", "enabled": false, "generated": false},
         {"name": "--yes", "kind": "otlp", "generated": false},
         {"name": "has space", "kind": "otlp", "generated": false},
         {"name": "splunk-o11y", "kind": "otlp", "generated": false},
         {"kind": "otlp"}]
        """
        expect(TUIWizards.listedResourceNames(fromListJSON: destinations, pattern: TUIWizards.destinationNamePattern) == ["splunk-o11y", "Lab.OTLP_2"],
               "generated, malformed, option-like and repeated names are not offered")
        let webhooks = "[{\"name\": \"slack-alerts\", \"type\": \"slack\"}, {\"name\": \"Pager\", \"type\": \"pagerduty\"}, {\"name\": \"-x\"}]"
        expect(TUIWizards.listedResourceNames(fromListJSON: webhooks, pattern: TUIWizards.webhookNamePattern) == ["slack-alerts"],
               "webhook names follow the writer's lowercase rule")
        expect(TUIWizards.listedResourceNames(fromListJSON: "error: no config", pattern: TUIWizards.destinationNamePattern).isEmpty, "no listing, no names")
        expect(TUIWizards.resourceListArguments(wizardID: "observability", values: [:]) == ["setup", "observability", "list", "--json"]
               && TUIWizards.resourceListArguments(wizardID: "webhooks", values: ["connector": "all"]) == ["setup", "webhook", "list", "--json"]
               && TUIWizards.resourceListArguments(wizardID: "webhooks", values: ["connector": "codex"]) == ["setup", "webhook", "list", "--json", "--connector", "codex"]
               && TUIWizards.resourceListArguments(wizardID: "webhooks", values: ["connector": "--evil"]) == ["setup", "webhook", "list", "--json"]
               && TUIWizards.resourceListArguments(wizardID: "llm", values: [:]) == nil, "the listing each wizard reads")
        // A typed name follows the same rule before it reaches argv.
        var form = OpenedForm("observability")
        form.set(["action": "remove", "name": "--yes"])
        expect(form.validation != nil, "an option-like destination name is refused")
        form.set(["name": "splunk-o11y"])
        expect(form.validation == nil && form.commands == [["setup", "observability", "remove", "splunk-o11y", "--yes"]], "remove a listed destination")
        form.set(["action": "test", "test-timeout": "5"])
        expect(form.commands == [["setup", "observability", "test", "splunk-o11y", "--timeout", "5"]], "test a listed destination")
        form = OpenedForm("webhooks")
        form.set(["action": "disable", "name": "Slack Alerts"])
        expect(form.validation != nil, "a webhook name outside the writer's rule is refused")
        form.set(["name": "slack-alerts", "connector": "codex"])
        expect(form.validation == nil && form.commands == [["setup", "webhook", "disable", "slack-alerts", "--connector", "codex"]], "disable a listed webhook")
    }

    // MARK: Sandbox (finding 4)

    private static func sandboxOffersEveryHarnessTheOrganizationAllows() {
        expect(SandboxHarnessCatalog.names == ["claudecode", "codex", "amp", "antigravity", "copilot", "cursor", "devin", "hermes", "kiro", "opencode"],
               "the ten harnesses of SANDBOX_HARNESS_SPECS")
        // The runtime's own table, when its source is at hand.
        if let root = ProcessInfo.processInfo.environment["DEFENSECLAW_UPSTREAM_ROOT"],
           let source = try? String(contentsOfFile: root + "/cli/defenseclaw/tui/services/sandbox_state.py", encoding: .utf8),
           let table = source.range(of: "SANDBOX_HARNESS_SPECS: tuple[tuple[str, str, str], ...] = (") {
            let body = String(source[table.upperBound...]).components(separatedBy: "\n)\n").first ?? ""
            let rows = body.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("(\"") }
            expect(rows.count == 10, "the runtime's harness table was read")
            let expected = SandboxHarnessCatalog.specs.map { "(\"\($0.name)\", \"\($0.label)\", \"\($0.command)\")," }
            expect(rows == expected, "the harness table matches the runtime source: \(rows)")
        }
        var form = OpenedForm("sandbox")
        let harnessKeys = SandboxHarnessCatalog.names.map { "harness-\($0)" }
        expect(Set(harnessKeys).isSubset(of: form.visibleKeys), "every harness has a toggle")
        expect(form.commands[0] == ["sandbox", "setup", "--non-interactive", "--harness", "claudecode", "--harness", "codex", "--no-wrappers", "--skip-images"],
               "an untouched form sets up setup's default harnesses")
        form.set(["harness-codex": "no", "harness-amp": "yes", "harness-kiro": "yes"])
        expect(form.commands == [
            ["sandbox", "setup", "--non-interactive", "--harness", "claudecode", "--harness", "amp", "--harness", "kiro", "--no-wrappers", "--skip-images"],
            ["sandbox", "image", "build", "claudecode", "amp", "kiro"],
            ["sandbox", "doctor"],
        ], "the chosen harnesses are set up and built, in catalog order")
        // Configured harnesses, in either config_version's block.
        for config in [yaml(["config_version": 9, "openshell": ["harnesses": ["codex", "opencode"]]]),
                       yaml(["config_version": 10, "sandbox": ["harnesses": ["codex", "opencode"]]])] {
            form = OpenedForm("sandbox", config)
            expect(TUIWizards.sandboxSelectedHarnesses(form.values) == ["codex", "opencode"], "the toggles open on sandbox.harnesses")
        }
        // An organization's allowed_harnesses hides the others and moves the default.
        let restricted = yaml(["config_version": 10, "sandbox": ["admin": ["allowed_harnesses": ["amp", "hermes"]]]])
        form = OpenedForm("sandbox", restricted)
        expect(form.visibleKeys.isSuperset(of: ["harness-amp", "harness-hermes"]) && !form.visibleKeys.contains("harness-claudecode"),
               "only the allowed harnesses are offered")
        expect(TUIWizards.sandboxSelectedHarnesses(form.values) == ["amp"], "the first allowed harness is the default when neither default is allowed")
        form.values["harness-claudecode"] = "yes" // stale or injected: never sent
        expect(!form.commands[0].contains("claudecode"), "a harness the organization hides never reaches argv")
        form.set(["harness-amp": "no"])
        expect(form.validation == "Choose at least one harness (Amp or Hermes Agent).", "a harness is required")
        let none = yaml(["config_version": 10, "sandbox": ["admin": ["allowed_harnesses": ["not-a-harness"]]]])
        expect(OpenedForm("sandbox", none).validation?.contains("blocked by your organization") == true, "no allowed harness is named as policy")
    }

    private static func sandboxFormSendsMountsAndKeepsUnmanagedTelemetry() {
        var form = OpenedForm("sandbox")
        form.set(["mounts": "no", "telemetry-off": "no", "wrappers": "yes", "install-openshell": "yes", "build-images": "no"])
        expect(form.commands == [
            ["sandbox", "setup", "--non-interactive", "--install-openshell", "--harness", "claudecode", "--harness", "codex",
             "--no-mounts", "--upstream-telemetry", "--wrappers", "--skip-images"],
            ["sandbox", "doctor"],
        ], "a filled form sends every answer")
        // A gateway no Homebrew service runs: telemetry is not asked or sent.
        form.set(["openshell-unmanaged": "yes"])
        expect(!form.visibleKeys.contains("telemetry-off") && !form.commands[0].contains("--upstream-telemetry"),
               "telemetry is left alone for a gateway setup cannot reconfigure")
        form.set(["action": "doctor"])
        expect(form.commands == [["sandbox", "doctor"]] && form.validation == nil, "doctor only checks")
    }

    private static func sandboxMachineCheckFollowsTheDoctor() {
        func check(_ report: [String: Any]) -> TUIWizards.SandboxMachineCheck {
            TUIWizards.sandboxMachineCheck(from: String(data: try! JSONSerialization.data(withJSONObject: report), encoding: .utf8)!)!
        }
        let platform: [String: Any] = ["id": "platform", "status": "pass", "detail": "darwin/arm64: macOS sandboxes run with the docker driver"]
        // No OpenShell yet: setup installs its own release, which starts MicroVMs.
        let missing = check([
            "driver": "docker", "openshell_install": true, "openshell_upgrade": false, "openshell_install_version": "0.1.9",
            "service": ["manager": "brew", "installed": false],
            "checks": [platform, ["id": "docker", "status": "fail", "detail": "docker is not installed"],
                       ["id": "openshell-cli", "status": "fail", "detail": "openshell is not on PATH"],
                       ["id": "gateway-service", "status": "fail", "detail": "not installed"]],
        ])
        expect(missing.openshellNeeded && !missing.unmanaged && missing.attention.isEmpty && missing.microvmStarts,
               "a missing OpenShell is installed, not a gateway problem")
        expect(missing.summary == "✗ Docker: docker is not installed\n✗ OpenShell not installed" && missing.openshellDetail == "OpenShell is not installed",
               "one check per line: \(missing.summary)")
        expect(TUIWizards.sandboxInstallHint(missing, failed: false)
               == "OpenShell is not installed: yes installs OpenShell 0.1.9 with \(TUIWizards.sandboxInstaller).", "the install hint names the release")
        // An older supported release: the in-place upgrade, off by default.
        let older = check([
            "driver": "vm", "cli_version": "0.1.7", "docker_version": "29.8.1", "openshell_install": false, "openshell_upgrade": true,
            "openshell_install_version": "0.1.9", "service": ["manager": "brew", "installed": true],
            "checks": [platform, ["id": "docker", "status": "pass"], ["id": "landlock", "status": "pass", "detail": "ABI 6"],
                       ["id": "openshell-cli", "status": "warn", "detail": "0.1.7 is supported; 0.1.9 starts MicroVMs on a Mac"],
                       ["id": "bind-mounts", "status": "pass"], ["id": "vm-driver", "status": "fail", "detail": "e2fsprogs missing"]],
        ])
        expect(!older.openshellNeeded && older.openshellUpgrade && !older.microvmStarts, "0.1.7 upgrades in place and starts no MicroVM on a Mac")
        expect(older.summary == "✓ Docker 29.8.1\n✓ Landlock (MicroVM)\n⚠ OpenShell 0.1.7 (0.1.9 available)\n✓ bind mounts",
               "on a Mac the MicroVM driver's own check never counts: \(older.summary)")
        expect(TUIWizards.sandboxInstallHint(older, failed: false).hasPrefix("Yes upgrades in place to OpenShell 0.1.9 (Homebrew), only while no MicroVM sandbox runs. OpenShell 0.1.7 is installed; 0.1.9 starts MicroVMs on a Mac."),
               "the upgrade hint leads with the consequence")
        // Installed, but its gateway is down: installing changes nothing.
        let stopped = check([
            "cli_version": "0.1.9", "openshell_install": false, "service": ["manager": "brew", "installed": true],
            "checks": [platform, ["id": "openshell-cli", "status": "pass"],
                       ["id": "gateway-service", "status": "fail", "detail": "stopped",
                        "fix": ["summary": "start the gateway", "command": "brew services start openshell"]]],
        ])
        expect(stopped.attention == "gateway-service" && !stopped.openshellNeeded && !stopped.openshellUpgrade && stopped.microvmStarts,
               "a stopped gateway is the doctor's to fix")
        expect(TUIWizards.sandboxInstallHint(stopped, failed: false)
               == "the OpenShell gateway needs attention: start the gateway (`brew services start openshell`); installing OpenShell would change nothing.",
               "the hint carries the doctor's fix")
        // Installed another way than the Homebrew formula.
        let unmanaged = check([
            "cli_version": "0.1.9", "cli_path": "/opt/bin/openshell", "openshell_install": true, "service": ["manager": "brew", "installed": false],
            "checks": [platform, ["id": "openshell-cli", "status": "pass"]],
        ])
        expect(unmanaged.unmanaged && !unmanaged.openshellNeeded && unmanaged.openshellDetail.hasPrefix("OpenShell 0.1.9 at /opt/bin/openshell was installed another way"),
               "an OpenShell without the Homebrew service is never reinstalled")
        expect(TUIWizards.sandboxMachineLine(nil, failed: false).hasPrefix("Checking this machine")
               && TUIWizards.sandboxMachineLine(nil, failed: true).hasPrefix("not checked")
               && TUIWizards.sandboxInstallHint(nil, failed: true).hasPrefix("Could not check this machine"), "no report is said so")
        for (version, starts) in [("0.1.9", true), ("v0.1.10", true), ("0.2.0", true), ("0.1.9-rc1", false), ("0.1.8", false), ("", false), ("nope", false)] {
            expect(TUIWizards.microVMStartsOnMac(version) == starts, "microvm_starts_on_mac(\(version))")
        }
    }

    private static func sandboxComputeDriverTextIsTheRuntime1013Text() {
        let tail = "This form keeps sandboxes on the docker driver and moves a gateway on the MicroVM driver to it (compute_driver = \"docker\", which restarts it once; sandboxes made on the MicroVM driver cannot start after the switch). Setup first checks Docker Desktop's Landlock, host networking and file sharing."
        expect(TUIWizards.sandboxComputeDriverHint(microvmStarts: false, unmanaged: false) == "MicroVMs need OpenShell 0.1.9 or later. " + tail,
               "the Compute Driver hint for an OpenShell that starts no MicroVM")
        expect(TUIWizards.sandboxComputeDriverHint(microvmStarts: true, unmanaged: false)
               == "This OpenShell starts MicroVMs on a Mac: run `defenseclaw sandbox setup` and answer yes to its MicroVM question to use them. " + tail,
               "the Compute Driver hint for an OpenShell that does")
        expect(TUIWizards.sandboxComputeDriverHint(microvmStarts: false, unmanaged: true).contains("; you restart the gateway yourself, the way you started it;"),
               "an unmanaged gateway is restarted by its user")
        expect(TUIWizards.sandboxComputeDriverValue == "docker (Docker Desktop 29.8 or newer)", "the driver this form keeps")
        let blurb = TUIWizards.all.first { $0.id == "sandbox" }!.blurb
        expect(blurb.contains("docker driver") && !blurb.contains("project copy") && !blurb.contains("experimental"),
               "the blurb no longer claims MicroVMs and project copies")
        // The hint is the runtime's own text, when its source is at hand.
        if let root = ProcessInfo.processInfo.environment["DEFENSECLAW_UPSTREAM_ROOT"],
           let source = try? String(contentsOfFile: root + "/cli/defenseclaw/tui/panels/setup.py", encoding: .utf8) {
            for fragment in ["MicroVMs need OpenShell {minimum_vm_version} or later. ",
                             "question to use them. ",
                             "This form keeps sandboxes on the docker driver and moves a gateway on the MicroVM driver to it ",
                             "; sandboxes made on the MicroVM driver cannot start after the switch). Setup first checks Docker ",
                             "What defenseclaw sandbox backends lists (read-only)."] {
                expect(source.contains(fragment), "runtime source still words it: \(fragment)")
            }
        }
    }

    private static func guardrailDisableAndValidation() {
        var form = OpenedForm("guardrail", fleet)
        form.set(["connector": "codex", "disable": "yes", "restart": "no", "mode": "observe"])
        expect(form.commands == [["guardrail", "disable", "--yes", "--connector", "codex", "--no-restart"]],
               "disable in connector scope turns off the selected connector only")
        form.set(["scope": TUIWizards.guardrailScopeGlobal])
        form.set(["disable": "yes", "restart": "yes"])
        expect(form.commands == [["guardrail", "disable", "--yes"]], "disable in global scope is the global switch")
        form.set(["disable": "no", "port": "99999"])
        expect(form.validation != nil, "the proxy port is validated")
        expect(TUIWizards.activeConnectorNames(fleet) == ["claudecode", "codex", "cursor"]
               && TUIWizards.activeConnectorNames(yaml(["claw": ["mode": "Claude-Code"]])) == ["claudecode"]
               && TUIWizards.activeConnectorNames(.mapping([:])).isEmpty, "active connectors follow the roster, then the single connector")
    }
}
