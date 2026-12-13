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

// Config editor contracts against runtime 1.0.3: config_writer.restart_required
// (config_diff.py save_label), tui/panels/setup.py _rebase_config_draft, and
// tui/app.py _config_error_summary.

import Foundation

@main
struct ConfigEditorContractTests {
    static func main() {
        // The script feeds the save script to a read-only harness that runs
        // it against the installed runtime with load/save stubbed.
        if CommandLine.arguments.contains("--print-save-script") {
            print(ConfigEditorSave.script)
            return
        }
        expect(ConfigEditorCatalog.connectors == ["openclaw", "zeptoclaw", "codex", "claudecode", "hermes", "cursor", "devin", "copilot", "antigravity", "opencode", "amp", "kiro"],
               "offline connector choices match runtime 1.0.5")
        decisionModelFieldsValidateLikeTheRuntime()
        gatewayTokenLadderSkipsSecretRefText()
        activeConnectorFollowsTheRuntimeRule()
        unlinkedScannersCountAsInstalled()
        runtimeOverviewSummaryParsesBoundedOutput()
        clawModeNamesOpenClawOnlyWhenItIsInstalled()
        restartIsQueuedOnlyForKeysTheGatewayReadsAtStart()
        anOpenDraftSurvivesADiskGeneration()
        invalidConfigIsNamedWithItsLine()
        restartKeysMatchTheInstalledRuntime()
        sandboxFieldsValidateUnderEitherKeyName()
        offlineSandboxSectionFollowsTheRuntimeAndTheFile()
        saveReportsWhatTheRuntimeWrote()
        fieldValidationFollowsRuntime1013()
        offlineCatalogCoversRuntime1013Sections()
        print("Config editor contract tests passed")
    }

    /// config_writer.RESTART_KEYS: the script exports the installed runtime's
    /// list (DEFENSECLAW_RESTART_KEYS_JSON) when a runtime is available.
    private static func restartKeysMatchTheInstalledRuntime() {
        // 1.0.10 listed routing key by key: the rest of routing.* reloads.
        expect(ConfigRestartPolicy.restartRequired(["routing.context", "routing.min_confidence", "routing.budgets[0].limit_usd"]).isEmpty,
               "routing keys the gateway reloads save without a restart")
        expect(ConfigRestartPolicy.restartRequired(["routing.enabled", "routing.models[0].alias", "routing.classifier"])
               == ["routing.enabled", "routing.models[0].alias", "routing.classifier"], "routing keys read at start need a restart")
        // 1.0.12: the backend a sandbox runs on is read at start.
        expect(ConfigRestartPolicy.restartRequired(["sandbox.backend", "sandbox.box.binary", "enterprise.sandbox.openshell.version"])
               == ["sandbox.backend", "sandbox.box.binary", "enterprise.sandbox.openshell.version"], "sandbox backend keys need a restart")
        expect(ConfigRestartPolicy.restartRequired(["sandbox.enabled", "sandbox.egress.unblocked", "sandbox.openshell.binary"]).isEmpty,
               "other sandbox keys save without a restart")
        expect(ConfigRestartPolicy.restartRequired(["fleet.auto_register", "fleet.verdict_cache_size", "enterprise.cowork_vm_sensor.enabled"]).count == 3,
               "1.0.13 fleet and Cowork sensor keys need a restart")
        guard let raw = ProcessInfo.processInfo.environment["DEFENSECLAW_RESTART_KEYS_JSON"],
              let data = raw.data(using: .utf8),
              let runtimeKeys = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            print("  (installed-runtime RESTART_KEYS comparison skipped)")
            return
        }
        expect(ConfigRestartPolicy.restartKeys == runtimeKeys,
               "restartKeys must equal the installed runtime's config_writer.RESTART_KEYS; runtime-only: "
                   + "\(runtimeKeys.filter { !ConfigRestartPolicy.restartKeys.contains($0) }), "
                   + "app-only: \(ConfigRestartPolicy.restartKeys.filter { !runtimeKeys.contains($0) })")
        print("  (compared with the installed runtime's RESTART_KEYS)")
    }

    /// setup_state._validate_openshell_field: the same rules whether the
    /// catalog names a key `openshell.*` (runtime 1.0.11) or `sandbox.*`
    /// (1.0.12+).
    private static func sandboxFieldsValidateUnderEitherKeyName() {
        func check(_ key: String, _ value: String, kind: ConfigEditorField.Kind = .string) -> ConfigFieldValidation.Result {
            ConfigFieldValidation.validate(ConfigEditorField(label: key, key: key, kind: kind), value: value)
        }
        for key in ["sandbox.ingress_port", "openshell.ingress_port", "sandbox.openshell.egress_port", "openshell.egress_port"] {
            expect(!check(key, "0", kind: .int).isError, "\(key): 0 derives the port")
            expect(!check(key, "18971", kind: .int).isError, "\(key): a port")
            expect(check(key, "70000", kind: .int).message == "port must be 0 (derived) or between 1 and 65535", "\(key): out of range")
            expect(check(key, "x", kind: .int).isError, "\(key): not a number")
        }
        expect(check("gateway.api_port", "0", kind: .int).isError, "an ordinary port still refuses 0")
        for key in ["sandbox.workdir.undo_ignored.max_mb", "openshell.workdir.undo_ignored.max_mb"] {
            expect(!check(key, "500", kind: .int).isError && check(key, "-1", kind: .int).isError, "\(key): zero or greater")
            expect(check(key, "1048577", kind: .int).message == "at most 1048576 MB", "\(key): capped")
        }
        for key in ["sandbox.mcp.host_ports", "openshell.egress.ports"] {
            expect(!check(key, "8080, 9090").isError && !check(key, "").isError, "\(key): a port list")
            expect(check(key, "8080,x").message == "'x' is not a port between 1 and 65535", "\(key): a bad entry is named")
            expect(check(key, "0").isError && check(key, "65536").isError, "\(key): range")
        }
        expect(!check("sandbox.resources.cpu", "2").isError && !check("sandbox.resources.cpu", "1.5").isError
               && !check("openshell.resources.cpu", "500m").isError && check("sandbox.resources.cpu", "two").isError, "CPU is cores or millicores")
        expect(!check("sandbox.resources.memory", "4Gi").isError && !check("openshell.resources.memory", "512Mi").isError
               && check("sandbox.resources.memory", "4 gigs").isError, "memory takes a suffix")
        expect(!check("sandbox.harnesses", "claudecode, codex").isError && check("sandbox.harnesses", "claudecode, codex").severity.isEmpty,
               "known harnesses pass")
        expect(check("sandbox.harnesses", "claude, kirocli, cursor-agent").severity.isEmpty, "a command or a display name without spaces resolves")
        expect(check("sandbox.harnesses", "Kiro CLI").isError, "a name with a space is malformed, as the gateway reads it")
        expect(check("openshell.harnesses", "claudecode, mystery").severity == "warning", "an unknown harness is a warning, never a blocked save")
        expect(check("sandbox.harnesses", "bad name!").isError, "a malformed name is refused")
        expect(!check("sandbox.workdir.undo_ignored.dirs", "node_modules, .venv").isError
               && check("sandbox.workdir.undo_ignored.dirs", ".git").isError
               && check("openshell.workdir.undo_ignored.dirs", "a/b").isError, "undo-ignored directory names")
        expect(ConfigFieldValidation.resolveSandboxHarness("Claude-Code") == "claudecode"
               && ConfigFieldValidation.resolveSandboxHarness("githubcopilotcli") == "copilot"
               && ConfigFieldValidation.resolveSandboxHarness("nope") == nil, "resolve_harness")
    }

    /// The offline sandbox section names keys the way the installed runtime's
    /// writer takes them, and reads values from the block the file's
    /// config_version keeps them in.
    private static func offlineSandboxSectionFollowsTheRuntimeAndTheFile() {
        let v9 = MiniYAML.parse("""
            config_version: 9
            openshell:
              enabled: true
              binary: /opt/bin/openshell
              wrappers:
                - claudecode
              admin:
                allow_yolo: false
                locked:
                  - resources
            """)
        let current = ConfigEditorCatalog.openShellSection(config: v9, runtimeVersion: "1.0.13")
        let keys = current.fields.map(\.key)
        expect(keys.contains("sandbox.enabled") && keys.contains("sandbox.openshell.binary")
               && keys.contains("sandbox.openshell.trusted_ca_bundle"), "1.0.12+ takes config_version 10 key names")
        expect(!keys.contains { $0.hasPrefix("openshell.") }, "no retired key name is offered to a current runtime")
        expect(!keys.contains { $0.contains("middleware") }, "the retired middleware switch is gone")
        expect(v9.catalogValue("sandbox.enabled")?.bool == true && v9.catalogValue("sandbox.openshell.binary")?.string == "/opt/bin/openshell",
               "values are read from the openshell: block of a config_version 9 file")
        expect(v9.catalogValue("openshell.enabled")?.bool == true, "an old catalog key reads the same value")
        expect(v9.catalogValue("guardrail.mode") == nil && v9.catalogValue("config_version")?.string == "9", "other keys are plain paths")
        let yolo = current.fields.first { $0.key == "sandbox.yolo" }
        expect(yolo?.kind == .header && yolo?.headerValue.contains("skip-permissions mode is not allowed") == true, "admin locks read sandbox.admin from either block")
        let cpu = current.fields.first { $0.key == "sandbox.resources.cpu" }
        expect(cpu?.headerValue.contains("openshell.admin.locked: resources") == true, "the lock names the admin block as the file spells it")
        let wrappers = current.fields.first { $0.key == "sandbox.wrappers" }
        expect(wrappers?.headerValue.hasPrefix("claudecode") == true, "shell wrappers show what is configured")

        let legacy = ConfigEditorCatalog.openShellSection(config: v9, runtimeVersion: "1.0.11")
        let legacyKeys = legacy.fields.map(\.key)
        expect(legacyKeys.contains("openshell.enabled") && legacyKeys.contains("openshell.binary") && legacyKeys.contains("openshell.egress_port"),
               "runtime 1.0.11 is given the openshell.* names its writer knows")
        expect(!legacyKeys.contains { $0.hasPrefix("sandbox.") }, "and no name it does not know")
        expect(legacy.fields.count == current.fields.count, "every key has a config_version 9 name")

        let v10 = MiniYAML.parse("config_version: 10\nsandbox:\n  enabled: true\n  openshell:\n    binary: /opt/bin/openshell\n")
        expect(v10.catalogValue("sandbox.openshell.binary")?.string == "/opt/bin/openshell" && v10.catalogValue("sandbox.enabled")?.bool == true,
               "a config_version 10 file reads the sandbox: block")
        let all = ConfigEditorCatalog.sections(activeConnectors: ["codex"], config: v10, runtimeVersion: "1.0.13")
        expect(all.contains { $0.name == "OpenShell Sandboxes" }, "the full offline catalog includes the sandbox section")
    }

    private static func decisionModelFieldsValidateLikeTheRuntime() {
        expect(ConfigRestartPolicy.restartRequired(["guardrail.protected_files"]) == ["guardrail.protected_files"], "1.0.7 adds guardrail.protected_files to RESTART_KEYS")
        let section = ConfigEditorCatalog.sections(activeConnectors: ["codex"], config: .mapping([:])).first { $0.name == "Decision Model" }
        expect(section?.fields.map(\.key).contains("decision_model.base_url") == true, "the offline catalog offers the Decision Model section")
        func check(_ key: String, _ value: String) -> String? {
            let field = ConfigEditorField(label: key, key: key, kind: .string)
            let result = ConfigFieldValidation.validate(field, value: value)
            return result.isError ? result.message : nil
        }
        expect(check("decision_model.allow_threshold", "0.3") == nil && check("decision_model.allow_threshold", "1.5") != nil && check("decision_model.timeout", "12") == nil
               && check("decision_model.timeout", "31") != nil && check("decision_model.block_threshold", "x") != nil, "fractions and seconds are range-checked like setup_state")
        expect(check("decision_model.base_url", "https://model.example/v1") == nil && check("decision_model.base_url", "http://127.0.0.1:8000/v1") == nil
               && check("decision_model.base_url", "http://model.example/v1") != nil, "http is loopback-only for the decision model endpoint")
    }

    /// config.py::resolved_token (1.0.7): SecretRef text a 1.0.5/1.0.6 build
    /// saved as a token is never one, at any rung of the ladder.
    private static func gatewayTokenLadderSkipsSecretRefText() {
        let secretRef = "{'source': 'env', 'name': 'TOKEN'}"
        expect(GatewayTokenLadder.isSecretRefText(secretRef), "the Python repr of a SecretRef is never a token")
        expect(GatewayTokenLadder.isSecretRefText(#"{"name": "X", "source" : "keychain"}"#), "the JSON form in any key order, spaces before the colon")
        expect(!GatewayTokenLadder.isSecretRefText("dc_live_source:abc"), "a token that mentions source is a token")
        expect(!GatewayTokenLadder.isSecretRefText("{abc}"), "braces alone are not a SecretRef")
        var env = ["OPENCLAW_GATEWAY_TOKEN": secretRef]
        expect(GatewayTokenLadder.resolve(tokenEnvName: nil, literal: "literal-token") { env[$0] } == "literal-token",
               "SecretRef text in .env falls through to the next rung")
        env["DEFENSECLAW_GATEWAY_TOKEN"] = "real-token"
        expect(GatewayTokenLadder.resolve(tokenEnvName: "MY_TOKEN", literal: nil) { env[$0] } == "real-token",
               "an unset gateway.token_env name falls through to the canonical name")
        env["MY_TOKEN"] = "pinned"
        expect(GatewayTokenLadder.resolve(tokenEnvName: "MY_TOKEN", literal: nil) { env[$0] } == "pinned", "gateway.token_env always wins")
        expect(GatewayTokenLadder.resolve(tokenEnvName: nil, literal: secretRef) { _ in nil } == nil,
               "a SecretRef saved as gateway.token is unauthenticated, not a token")
        expect(GatewayTokenLadder.resolve(tokenEnvName: nil, literal: "") { _ in nil } == nil, "an empty literal is no token")
    }

    /// config.active_connector() (1.0.7): guardrail.connector → roster → claw.mode.
    private static func activeConnectorFollowsTheRuntimeRule() {
        var config = DefenseClawConfig()
        expect(config.activeConnector == "", "an unconfigured install selects no connector")
        config.clawMode = " Claude-Code "
        expect(config.activeConnector == "claudecode", "claw.mode is normalized like connector_paths.normalize")
        config.connectors = ["kiro", "codex"]
        expect(config.activeConnector == "codex", "a roster that does not list claw.mode picks its first sorted name")
        config.clawMode = "kiro"
        expect(config.activeConnector == "kiro", "claw.mode wins when the roster lists it")
        config.raw = MiniYAML.parse("guardrail:\n  connector: Cursor\n")
        expect(config.activeConnector == "cursor", "guardrail.connector outranks the roster")
        config.connectorModes = ["kiro": "action"]
        config.guardrailMode = "observe"
        expect(config.effectiveGuardrailMode(for: "kiro") == "action" && config.effectiveGuardrailMode(for: "codex") == "observe",
               "the connector wizard seeds a connector's effective mode (override, else global)")
        config.guardrailMode = nil
        expect(config.effectiveGuardrailMode(for: "codex") == "observe", "no mode anywhere means observe")
    }

    /// 1.0.7 resolve_scanner_binary: the runtime runs the venv copy next to its
    /// own entry point even when nothing linked it into PATH.
    private static func unlinkedScannersCountAsInstalled() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dc-scanner-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let name = "dc-test-scanner-\(getpid())"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in ["defenseclaw", name] {
                let url = dir.appendingPathComponent(file)
                try "#!/bin/sh\n".write(to: url, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
        } catch {
            expect(false, "scanner fixture is writable: \(error)")
            return
        }
        let cli = dir.appendingPathComponent("defenseclaw").path
        expect(ScannerProbe.locate(name, cliPath: cli) == .unlinked(dir.appendingPathComponent(name).path), "the venv sibling is found next to the CLI")
        expect(ScannerProbe.available(name, cliPath: cli, shellFound: []), "the runtime runs its venv copy, so it is available")
        expect(!ScannerProbe.available(name, cliPath: nil, shellFound: []), "no CLI, no venv copy")
        expect(ScannerProbe.available(name, cliPath: nil, shellFound: [name]), "a shell-resolved copy is available")
    }

    /// Config.has_connector_configured / _mark_openclaw_not_installed (GAP-0568):
    /// the loader's "openclaw" default names a connector only while OpenClaw is
    /// on the machine; the roster, guardrail.connector or any other mode always do.
    private static func clawModeNamesOpenClawOnlyWhenItIsInstalled() {
        var config = DefenseClawConfig()
        config.clawMode = "openclaw"
        expect(config.hasConnectorConfigured && config.activeConnector == "openclaw" && config.displayClawMode == "openclaw",
               "the loader default names OpenClaw while OpenClaw is installed")
        config.openclawNotInstalled = true
        expect(!config.hasConnectorConfigured && config.activeConnector == "" && config.displayClawMode == "",
               "a claw.mode that only implies an absent OpenClaw configures nothing")
        config.raw = MiniYAML.parse("guardrail:\n  connector: openclaw\n")
        expect(config.hasConnectorConfigured && config.activeConnector == "openclaw",
               "setup openclaw pins guardrail.connector, which keeps the connector")
        config.raw = .mapping([:])
        config.connectors = ["codex"]
        expect(config.activeConnector == "codex" && config.displayClawMode == "openclaw", "a roster keeps the connector")
        config.connectors = []
        config.clawMode = "codex"
        expect(config.hasConnectorConfigured && config.activeConnector == "codex", "an explicit non-OpenClaw mode is never gated")
        config.clawMode = ""
        expect(!config.hasConnectorConfigured && config.activeConnector == "", "setup remove leaves claw.mode empty: no connector")

        expect(!OpenClawPresence.fleetLinkConfigured(fleetMode: nil, host: "127.0.0.1"), "auto + loopback is no fleet link")
        expect(OpenClawPresence.fleetLinkConfigured(fleetMode: "auto", host: "10.0.0.5"), "a remote gateway host keeps OpenClaw")
        expect(OpenClawPresence.fleetLinkConfigured(fleetMode: "enabled", host: "127.0.0.1"), "an explicit fleet mode keeps OpenClaw")
        expect(!OpenClawPresence.fleetLinkConfigured(fleetMode: "Disabled", host: "10.0.0.5"), "disabled never links")
        for host in ["", "LocalHost", "[::1]", "::1", "0:0:0:0:0:0:0:1", "127.9.9.9"] {
            expect(OpenClawPresence.isLoopbackHost(host), "\(host) is a loopback gateway host")
        }
        for host in ["192.168.1.2", "gateway.local", "::2", "127.0.0", "[::1"] {
            expect(!OpenClawPresence.isLoopbackHost(host), "\(host) is not a loopback gateway host")
        }
        expect(OpenClawPresence.isManagedEnterprise(" Managed_Enterprise ") && !OpenClawPresence.isManagedEnterprise("unmanaged_byod"),
               "managed enterprise leaves the connector as it was")
        let home = "/Users/x"
        expect(OpenClawPresence.configCandidates(configFile: nil, homeDir: nil, home: home) == ["/Users/x/.openclaw/openclaw.json"],
               "the default openclaw.json candidate")
        expect(OpenClawPresence.configCandidates(configFile: "~/custom.json", homeDir: "~/oc", home: home)
               == ["/Users/x/custom.json", "/Users/x/oc/openclaw.json"], "claw.config_file and <home_dir>/openclaw.json")
        expect(OpenClawPresence.configCandidates(configFile: "~/oc/openclaw.json", homeDir: "~/oc", home: home)
               == ["/Users/x/oc/openclaw.json"], "candidates are deduplicated")
        expect(OpenClawPresence.binaryInstalled(path: "/nowhere", home: home, executable: { $0 == "/Users/x/.npm-global/bin/openclaw" }),
               "an npm global install counts")
        expect(OpenClawPresence.binaryInstalled(path: "/opt/x/bin:/nowhere", home: home, executable: { $0 == "/opt/x/bin/openclaw" }),
               "PATH is searched first")
        expect(!OpenClawPresence.binaryInstalled(path: nil, home: home, executable: { _ in false }), "nothing on the machine")
        expect(OpenClawPresence.installed(configFile: nil, homeDir: nil, home: home, path: nil,
                                          present: { $0 == "/Users/x/.openclaw/openclaw.json" }, executable: { _ in false }),
               "an openclaw.json marks OpenClaw as set up")
        expect(!OpenClawPresence.installed(configFile: nil, homeDir: nil, home: home, path: nil,
                                           present: { _ in false }, executable: { _ in false }), "neither config nor binary")
    }

    private static func runtimeOverviewSummaryParsesBoundedOutput() {
        let output = "warning: noise\nDCOVERVIEW:{\"admission_overrides\":\"secrets: HIGH file=block\","
            + "\"storage\":{\"retention\":\"7 days\",\"judge_capture\":\"enabled\",\"local_path\":\"/tmp/x.db\","
            + "\"judge_bodies_path\":\"built-in data directory\"}}\n"
        let parsed = RuntimeOverviewSummary.parse(output)
        expect(parsed?.admissionOverrides == "secrets: HIGH file=block", "the overrides line is the runtime's")
        expect(parsed?.storage?.retention == "7 days" && parsed?.storage?.judgeCapture == "enabled", "storage policy fields are read")
        expect(parsed?.storage?.judgeBodiesPath == "built-in data directory" && parsed?.storageError.isEmpty == true, "paths and the absent error are read")
        expect(RuntimeOverviewSummary.parse("no sentinel") == nil, "no sentinel, no summary")
        let degraded = RuntimeOverviewSummary.parse("DCOVERVIEW:{\"admission_overrides\":\"\",\"storage_error\":\"invalid configuration at $.observability (type)\"}")
        expect(degraded?.storage == nil && degraded?.storageError.hasPrefix("invalid configuration") == true, "a validator error is bounded text")
        expect(RuntimeOverviewSummary.parse("DCOVERVIEW:{\"admission_overrides\":\"a\\nb\"}")?.admissionOverrides == "a b", "line breaks are folded")
    }

    private static func restartIsQueuedOnlyForKeysTheGatewayReadsAtStart() {
        let required = ConfigRestartPolicy.restartRequired([
            "gateway.api_port", "gateway", "gateway.watcher.interval", "gateway.config_reload.mode",
            "gateway.config_reload.debounce_ms", "guardrail.mode", "guardrail.port", "scanners.skill_scanner.policy",
            "fleet.enabled", "fleet", "observability.local.path", "observability.destinations[0].enabled",
        ])
        expect(required == ["gateway.api_port", "gateway", "gateway.config_reload.mode", "guardrail.port", "fleet.enabled", "fleet", "observability.local.path"],
               "only the keys the gateway reads once at start need a restart: \(required)")
        expect(ConfigRestartPolicy.restartRequired(["guardrail.mode", "admission.skill.default"]).isEmpty, "hot-reloaded keys save without a restart")
    }

    private static func anOpenDraftSurvivesADiskGeneration() {
        let original = ["guardrail.mode": "observe", "gateway.api_port": "18970", "llm.model": "a"]
        let edited = ["guardrail.mode": "action", "gateway.api_port": "18971", "llm.model": "a"]
        // Another writer moved gateway.api_port and llm.model on disk.
        let fresh = ["guardrail.mode": "observe", "gateway.api_port": "19000", "llm.model": "b"]
        let rebased = ConfigDraftRebase.rebase(original: original, edited: edited, diskChanged: [], fresh: fresh)
        expect(rebased.edited == ["guardrail.mode": "action", "gateway.api_port": "18971"], "edits still differing from disk are kept; an untouched key is dropped: \(rebased.edited)")
        expect(rebased.diskChanged == ["gateway.api_port"], "only an edited key another writer changed is marked: \(rebased.diskChanged)")
        // The writer later lands the same value the draft holds: no change left.
        let settled = ConfigDraftRebase.rebase(original: fresh, edited: rebased.edited, diskChanged: rebased.diskChanged,
                                               fresh: ["guardrail.mode": "action", "gateway.api_port": "18971", "llm.model": "b"])
        expect(settled.edited.isEmpty && settled.diskChanged.isEmpty, "a draft equal to disk is no draft: \(settled)")
        let saved = ConfigDraftRebase.rebase(original: [:], edited: [:], diskChanged: [], fresh: fresh)
        expect(saved.edited.isEmpty, "a fresh load has no draft")
    }

    private static func invalidConfigIsNamedWithItsLine() {
        let output = """
          Config: /Users/x/.defenseclaw/config.yaml
          ✓ file exists
          ✗ parse error: invalid YAML at line 12, column 3 (mapping values are not allowed here). Fix that line, then check it with 'defenseclaw config validate'
        """
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 1, output: output)
               == "config.yaml line 12 is invalid; run defenseclaw config validate", "the banner names the line")
        // What 1.0.3's `config validate` actually prints for a malformed file.
        let v103 = """
          Config: /Users/x/.defenseclaw/config.yaml
          OK file exists
          X line 4, column 10: invalid YAML (expected ',' or ']', but got ':'). Fix that line in config.yaml, then run 'defenseclaw config validate' again
        """
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 1, output: v103)
               == "config.yaml line 4 is invalid; run defenseclaw config validate", "the 1.0.3 wording is recognised")
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 1,
               output: "  X line 3: guardrail.mode is \"bogus\"; allowed values: observe, action.") == nil,
               "a semantic issue on a file that loads is not a load failure")
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 1, output: "  X line 2: deployment_mode is \"bogus\"; allowed values: managed_enterprise, unmanaged_byod")
               == "config.yaml line 2 is invalid; run defenseclaw config validate", "a deployment_mode the loader refuses is a load failure")
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 0, output: "config is valid") == nil, "a valid file raises nothing")
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 1, output: "✗ guardrail.mode: unknown value") == nil,
               "a semantic issue the file still loads with is not a load failure")
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 2, output: "Usage: defenseclaw config [OPTIONS]") == nil,
               "an older runtime without the command raises nothing")
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 127, output: "defenseclaw binary not found.") == nil, "no CLI, no verdict")
        expect(ConfigValidation.invalidConfigSummary(fileName: "config.yaml", exitCode: 1, output: "parse error: the file is not valid UTF-8 text")
               == "config.yaml is invalid; run defenseclaw config validate", "no line when the runtime names none")
    }

    /// ConfigEditorSave: the result line of the runtime-side save, and when
    /// a restart is queued (tui/app.py _save_setup_config).
    private static func saveReportsWhatTheRuntimeWrote() {
        let script = ConfigEditorSave.script
        for required in ["is_python_modeled", "check_saveable", "apply_config_field", "current_actor(ACTOR_PREFIX_TUI)",
                         "record_config_save", "mask_config_value", "restart_required", "json.load(sys.stdin)",
                         "config saved in the Mac app", "not saved: runtime does not model "] {
            expect(script.contains(required), "the save script uses the runtime's \(required)")
        }
        // The guard runs before anything is applied or saved.
        let guardIndex = script.range(of: "is_python_modeled")!.lowerBound
        let applyIndex = script.range(of: "setup_state.apply_config_field(")!.lowerBound
        let saveIndex = script.range(of: "cfg.save(")!.lowerBound
        expect(guardIndex < applyIndex && applyIndex < saveIndex, "unmodelled keys are refused before apply and save")
        expect(!script.contains("sys.argv"), "values travel on stdin only")

        let output = """
        /venv/lib/python/site.py:1: UserWarning: noise
        \(ConfigEditorSave.sentinel){"applied": 2, "restart_required": ["gateway.api_port"], "audit_recorded": true}
        applied 2 change(s) to config.yaml
        """
        let outcome = ConfigEditorSave.outcome(from: output)
        expect(outcome == .init(applied: 2, restartRequired: ["gateway.api_port"], auditRecorded: true), "the result line parses")
        let hot = ConfigEditorSave.outcome(from: "\(ConfigEditorSave.sentinel){\"applied\": 1, \"restart_required\": [], \"audit_recorded\": false}")
        expect(hot?.restartRequired == [] && hot?.auditRecorded == false, "an empty restart list is reported as such")
        let legacy = ConfigEditorSave.outcome(from: "\(ConfigEditorSave.sentinel){\"applied\": 1, \"restart_required\": null, \"audit_recorded\": null}")
        expect(legacy?.restartRequired == nil && legacy?.auditRecorded == nil, "a runtime that reports nothing parses as unknown")
        expect(ConfigEditorSave.outcome(from: "applied 1 change(s) to config.yaml") == nil, "no result line, no outcome")

        expect(ConfigEditorSave.queuesRestart(outcome: outcome, secureClient: false, predicted: false), "runtime-named restart keys queue a restart")
        expect(!ConfigEditorSave.queuesRestart(outcome: hot, secureClient: false, predicted: true), "the runtime's empty list overrides the app's guess")
        expect(ConfigEditorSave.queuesRestart(outcome: hot, secureClient: true, predicted: false), "a Secure Client host always queues")
        expect(ConfigEditorSave.queuesRestart(outcome: legacy, secureClient: false, predicted: true)
               && !ConfigEditorSave.queuesRestart(outcome: nil, secureClient: false, predicted: false), "without a runtime answer the app's list decides")
        expect(ConfigEditorSave.refusal(from: "warning\nnot saved: runtime does not model openshell.enabled\n")
               == "not saved: runtime does not model openshell.enabled", "the refusal line is surfaced")
        expect(ConfigEditorSave.payload(["b": "2", "a": "1"]) == "{\"a\":\"1\",\"b\":\"2\"}", "the stdin payload is the changed keys")
    }

    /// setup_state.validate_config_field at runtime 1.0.13.
    private static func fieldValidationFollowsRuntime1013() {
        func check(_ key: String, _ value: String, label: String? = nil, kind: ConfigEditorField.Kind = .string) -> ConfigFieldValidation.Result {
            ConfigFieldValidation.validate(ConfigEditorField(label: label ?? key, key: key, kind: kind), value: value)
        }
        expect(check("routing.min_confidence", "0.8").severity.isEmpty && check("routing.min_confidence", "1.2").isError
               && check("routing.min_confidence", "high").message == "expected a number", "routing.min_confidence is a 0-1 fraction")
        expect(check("decision_model.block_risk_score", "1.5").severity.isEmpty && check("decision_model.block_risk_score", "2.5").isError
               && check("decision_model.block_risk_score", "2.5").message == "must be between 0 and 2", "block_risk_score is a 0-2 score")
        expect(check("decision_model.timeout", "31").message == "must be between 0 and 30", "timeouts keep their 30 second bound")
        // looks_like_secret_value / looks_like_key_shape.
        for secret in ["sk-abc", "ghp_token", "AKIAABCDEFGHIJKLMNOP", "Bearer abc", "-----BEGIN PRIVATE KEY-----",
                       "aaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbb.cc", "0123456789abcdef0123456789abcdef"] {
            expect(ConfigFieldValidation.looksLikeSecretValue(secret), "\(secret.prefix(12)) looks like a secret")
        }
        for plain in ["", "DEFENSECLAW_LLM_KEY", "ASIA_PACIFIC_KEY", "AKIA_ROTATED_KEY", "claude-haiku-4-5",
                      "A_VERY_LONG_ENVIRONMENT_VARIABLE_NAME_OVER_32"] {
            expect(!ConfigFieldValidation.looksLikeSecretValue(plain), "\(plain) is not a secret")
        }
        expect(check("llm.api_key_env", "sk-live-secret").severity == "warning" && check("llm.api_key_env", "lower_case").isError
               && check("llm.api_key_env", "OPENAI_API_KEY").severity.isEmpty, "env var NAME rows refuse values")
        expect(check("scanners.x.key", "lower_case", label: "VirusTotal Key Env").isError, "a label that names an env var counts")
        expect(check("gateway.device_key_file", "sk-live-secret").severity.isEmpty, "a plain row takes any text")
        expect(check("webhooks.secret_note", "0123456789abcdef0123456789abcdef").message == "secret-like value will be saved inline",
               "a secret typed into a plain secret-named row warns")
        expect(check("llm.api_key", "sk-live-secret", kind: .password).severity.isEmpty, "a password row is the place for a secret")
        expect(ConfigEditorField(label: "Password", key: "x").secret && ConfigEditorField(label: "x", key: "aws.access_key").secret
               && ConfigEditorField(label: "x", key: "tls.private_key").secret && !ConfigEditorField(label: "Model", key: "llm.model").secret,
               "the runtime's secret-name markers mask the diff")
    }

    /// The offline fallback names what runtime 1.0.13's catalog names.
    private static func offlineCatalogCoversRuntime1013Sections() {
        let sections = ConfigEditorCatalog.sections(activeConnectors: ["codex"], config: .mapping([:]), runtimeVersion: "1.0.13")
        func keys(_ name: String) -> [String] { sections.first { $0.name == name }?.fields.map(\.key) ?? [] }
        expect(keys("Routing") == ["routing.enabled", "routing.classifier", "routing.default_alias", "routing.min_confidence",
                                   "routing.on_classifier_error", "routing.allow_user_override"], "Routing section")
        let routing = sections.first { $0.name == "Routing" }!
        expect(routing.fields.filter(\.interactive).map(\.key) == ["routing.min_confidence", "routing.on_classifier_error", "routing.allow_user_override"],
               "only the routing scalars the gateway reloads are editable")
        expect(keys("Tokenomics").count == 5 && sections.first { $0.name == "Tokenomics" }!.fields.allSatisfy { !$0.interactive },
               "Tokenomics is read-only")
        expect(keys("Guardrail").contains("guardrail.block_at") && keys("Guardrail").contains("guardrail.alert_at"), "guardrail levels")
        expect(keys("Decision Model").contains("decision_model.protocol") && keys("Decision Model").contains("decision_model.block_risk_score"),
               "decision model protocol and risk score")
        let names = sections.map(\.name)
        expect(names.firstIndex(of: "Observability")! < names.firstIndex(of: "Routing")!
               && names.firstIndex(of: "Tokenomics")! < names.firstIndex(of: "Webhooks")!, "sections keep the runtime's order")
        // A runtime older than a row never sees it offered.
        func offline(_ version: String?) -> [String] {
            ConfigEditorCatalog.sections(activeConnectors: ["codex"], config: .mapping([:]), runtimeVersion: version).flatMap(\.fields).map(\.key)
        }
        let before1010 = offline("1.0.9")
        expect(before1010.contains("guardrail.block_at") && !before1010.contains("routing.min_confidence")
               && !before1010.contains("decision_model.protocol") && !before1010.contains("decision_model.block_risk_score")
               && !before1010.contains("observability.tokenomics.enabled") && before1010.contains("decision_model.block_threshold"),
               "runtime 1.0.9 has guardrail levels, not routing or the decision protocol")
        let legacy = offline("0.8.10")
        expect(!legacy.contains("guardrail.block_at") && !legacy.contains("routing.min_confidence"), "runtime 0.8.10 has neither")
        expect(offline(nil).contains("routing.min_confidence") && offline("1.0.10").contains("decision_model.protocol"),
               "an unknown runtime is taken as current; 1.0.10 has them")
        expect(ConfigEditorCatalog.runtime("1.0.13", atLeast: [1, 0, 10]) && !ConfigEditorCatalog.runtime("1.0.9", atLeast: [1, 0, 10])
               && ConfigEditorCatalog.runtime("1.1.0-rc1", atLeast: [1, 0, 10]) && ConfigEditorCatalog.runtime("garbage", atLeast: [1, 0, 0]),
               "version comparison")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
        guard condition() else {
            fputs("FAILED: \(label)\n", stderr)
            exit(1)
        }
    }
}
