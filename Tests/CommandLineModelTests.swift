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

/// The palette's command line against the TUI's (tui/command_line.py,
/// tui/screens/command_preview.py). The script feeds a table computed by the
/// installed runtime's own functions when one is available, so the port is
/// checked case by case rather than by hand-written expectations alone.
@main
enum CommandLineModelTests {
    static func main() {
        riskFollowsTheRuntimeModel()
        secretsAreMaskedAndMovedOutOfArgv()
        confirmationKeepsCancelOnRiskyCommands()
        typedCommandsAreParsedNeverShelled()
        registryEntriesPreviewMasked()
        readOnlyGateIsStricterThanTheRiskModel()
        agreesWithTheInstalledRuntime()
        print("CommandLineModelTests passed")
    }

    private static func riskFollowsTheRuntimeModel() {
        func risk(_ category: String, _ arguments: String...) -> CommandRisk {
            CommandLineModel.risk(category: category, arguments: arguments)
        }
        expect(risk("other", "rollback", "--yes") == .restart, "rollback replaces the binaries and restarts the gateway")
        expect(risk("other", "upgrade", "--yes") == .restart, "upgrade is a restart command")
        expect(risk("setup", "uninstall", "--yes") == .destructive, "uninstall is destructive")
        expect(risk("setup", "uninstall", "--dry-run") == .setup, "a dry run only reports")
        expect(risk("daemon", "restart") == .restart && risk("daemon", "status") == .readOnly, "gateway lifecycle")
        expect(risk("setup", "setup") == .setup, "bare setup is the interactive picker, never read-only")
        expect(risk("setup", "setup", "observability", "list") == .readOnly, "setup listings are read-only")
        expect(risk("setup", "keys", "list") == .readOnly && risk("setup", "keys", "remove", "X") == .destructive, "keys")
        expect(risk("info", "alerts", "acknowledge", "--id", "a") == .mutation, "acknowledge changes alert state")
        expect(risk("setup", "setup", "llm", "--api-key", "sk-abc") == .secret, "a secret flag value")
        expect(risk("setup", "setup", "llm", "--api-key-env", "OPENAI_API_KEY") == .setup, "an env var NAME is not a secret")
        expect(risk("info", "status") == .readOnly && risk("other", "config", "migrate") == .readOnly, "config reads as read-only to the model")
        expect(risk("info") == .readOnly, "no arguments")
        expect(CommandLineModel.category(forArguments: ["rollback"]) == "other"
               && CommandLineModel.category(forArguments: ["config", "migrate"]) == "setup"
               && CommandLineModel.category(forArguments: ["skill", "block", "x"]) == "mutation"
               && CommandLineModel.category(forArguments: ["status"]) == "info", "_category_for_args")
    }

    private static func secretsAreMaskedAndMovedOutOfArgv() {
        let masked = CommandLineModel.maskedArguments(
            ["defenseclaw", "setup", "observability", "add", "otlp", "--token", "s3cr3t", "--endpoint", "https://x"]
        )
        expect(masked == ["defenseclaw", "setup", "observability", "add", "otlp", "--token", "<redacted>", "--endpoint", "https://x"],
               "a secret flag's value is redacted")
        expect(CommandLineModel.maskedArguments(["defenseclaw", "setup", "llm", "--api-key=sk-abc"])
               == ["defenseclaw", "setup", "llm", "--api-key=<redacted>"], "--flag=value form")
        expect(CommandLineModel.maskedArguments(["defenseclaw", "setup", "llm", "--api-key-env", "OPENAI_API_KEY"])
               == ["defenseclaw", "setup", "llm", "--api-key-env", "OPENAI_API_KEY"], "an env var name stays visible")
        expect(CommandLineModel.maskedArguments(["defenseclaw", "setup", "llm", "--api-key-env", "sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"])
               == ["defenseclaw", "setup", "llm", "--api-key-env", "<redacted>"], "a key pasted into a name field is redacted")
        expect(CommandLineModel.maskedArguments(["defenseclaw", "sandbox", "run", "--env", "TOKEN=abc", "claude"])
               == ["defenseclaw", "sandbox", "run", "--env", "TOKEN=<redacted>", "claude"], "--env keeps the key")
        expect(CommandLineModel.maskedArguments(["defenseclaw", "status"]) == ["defenseclaw", "status"], "nothing to mask")

        let moved = CommandLineModel.secretsToEnvironment(["setup", "observability", "add", "otlp", "--token", "s3cr3t", "--name", "x"])
        expect(moved.arguments == ["setup", "observability", "add", "otlp", "--name", "x"], "the token leaves argv")
        expect(moved.environment == ["DEFENSECLAW_SETUP_OBSERVABILITY_TOKEN": "s3cr3t"], "and travels in the child environment")
        let equals = CommandLineModel.secretsToEnvironment(["setup", "splunk", "--hec-token=abc", "--enterprise"])
        expect(equals.arguments == ["setup", "splunk", "--enterprise"]
               && equals.environment == ["DEFENSECLAW_SETUP_SPLUNK_HEC_TOKEN": "abc"], "--flag=value form")
        let other = CommandLineModel.secretsToEnvironment(["setup", "webhook", "add", "slack", "--token", "abc"])
        expect(other.arguments.contains("abc") && other.environment.isEmpty, "only flags the CLI reads from the environment move")
    }

    private static func confirmationKeepsCancelOnRiskyCommands() {
        func cancel(_ binary: String, _ category: String, _ arguments: String...) -> Bool {
            CommandLineModel.cancelByDefault(
                binary: binary, arguments: arguments, risk: CommandLineModel.risk(category: category, arguments: arguments)
            )
        }
        expect(cancel("defenseclaw", "other", "rollback", "--yes"), "rollback")
        expect(cancel("defenseclaw", "other", "upgrade", "--yes"), "upgrade")
        expect(cancel("defenseclaw-gateway", "daemon", "stop"), "gateway stop takes hooks offline")
        expect(cancel("defenseclaw-gateway", "daemon", "restart"), "gateway restart")
        expect(cancel("defenseclaw", "mutation", "registry", "require", "--type", "skill", "--enabled"), "registry require")
        expect(cancel("defenseclaw", "setup", "uninstall", "--yes"), "destructive")
        expect(!cancel("defenseclaw-gateway", "daemon", "start"), "gateway start keeps Run as the default")
        expect(!cancel("defenseclaw", "setup", "setup", "guardrail", "--mode", "observe"), "an ordinary setup command")
        expect(CommandLineModel.summary(binary: "defenseclaw", arguments: ["rollback", "--yes"], category: "other", risk: .restart, installedVersion: "1.0.13")
               == "Rollback command. Restores the previous release's binaries and restarts the gateway.", "rollback summary")
        expect(CommandLineModel.summary(binary: "defenseclaw", arguments: ["upgrade", "--yes", "--version", "1.0.13"], category: "other", risk: .restart, installedVersion: "1.0.12")
               .hasPrefix("Upgrade command. Installs release 1.0.13 over DefenseClaw 1.0.12"), "upgrade summary names both versions")
        expect(CommandLineModel.restartEffect(risk: .setup, arguments: ["agent", "discovery", "enable", "--yes"]) == "yes"
               && CommandLineModel.restartEffect(risk: .setup, arguments: ["agent", "discovery", "enable", "--yes", "--no-restart"]) == "no"
               && CommandLineModel.restartEffect(risk: .mutation, arguments: ["registry", "sync", "corp"]) == "possible"
               && CommandLineModel.restartEffect(risk: .readOnly, arguments: ["setup", "observability", "list"]) == "no", "restart effect")
    }

    private static func typedCommandsAreParsedNeverShelled() {
        let roots: Set<String> = ["status", "rollback", "config", "setup", "sandbox", "keys", "uninstall", "tui"]
        let registry = CommandRegistry.all
        func parse(_ text: String) -> Result<TypedCommand, CommandLineModel.ParseError> {
            do { return .success(try CommandLineModel.parse(text, rootCommands: roots, registry: registry)) }
            catch let error as CommandLineModel.ParseError { return .failure(error) }
            catch { return .failure(.init(message: "\(error)")) }
        }
        func message(_ text: String) -> String? {
            if case .failure(let error) = parse(text) { return error.message }
            return nil
        }
        guard case .success(let rollback) = parse("defenseclaw rollback --yes") else { return expect(false, "rollback parses") }
        expect(rollback.binary == "defenseclaw" && rollback.arguments == ["rollback", "--yes"] && rollback.risk == .restart, "raw rollback")
        guard case .success(let implicit) = parse("rollback --yes") else { return expect(false, "implicit binary parses") }
        expect(implicit == rollback, "a root command may be typed without the binary name")
        guard case .success(let quoted) = parse(#"defenseclaw sandbox run --name "my box" claude"#) else { return expect(false, "quotes parse") }
        expect(quoted.arguments == ["sandbox", "run", "--name", "my box", "claude"], "quoted arguments are one argv entry")
        expect(message("defenseclaw status | cat") != nil && message("defenseclaw status; rm -rf /") != nil
               && message("defenseclaw status > out") != nil && message("defenseclaw status $(id)") != nil, "shell operators are refused")
        expect(message("FOO=bar defenseclaw status") == "Environment-prefixed commands are not allowed.", "environment prefix")
        expect(message("defenseclaw frobnicate") == "Unknown defenseclaw command: frobnicate", "unknown root command")
        expect(message("defenseclaw") == "Raw defenseclaw commands require a subcommand.", "no subcommand")
        expect(message("rm -rf /") != nil && message("") == "Type a DefenseClaw command.", "other binaries and empty input")
        expect(message("defenseclaw-gateway frobnicate") == "Raw defenseclaw-gateway commands must be backed by the command registry.",
               "gateway commands must be registry-backed")
        guard case .success(let gateway) = parse("defenseclaw-gateway status") else { return expect(false, "gateway status parses") }
        expect(gateway.category == "daemon" && gateway.risk == .readOnly, "a registry-backed gateway command takes its category")
        guard case .success(let migrate) = parse("defenseclaw config migrate") else { return expect(false, "config migrate parses") }
        expect(migrate.category == "setup" || migrate.registryTitle != nil, "an unlisted command takes _category_for_args")
    }

    private static func registryEntriesPreviewMasked() {
        guard let add = CommandRegistry.all.first(where: { $0.arguments == ["setup", "observability", "add"] }) else {
            return expect(false, "setup observability add is in the registry")
        }
        let preview = add.previewCommand(extraArguments: ["otlp", "--token", "s3cr3t"])
        expect(!preview.contains("s3cr3t") && preview.contains("<redacted>"), "a typed secret never shows in the preview or pasteboard")
        expect(add.risk(extraArguments: ["otlp", "--token", "s3cr3t"]) == .secret, "and the entry reads as secret-bearing")
        guard let keysSet = CommandRegistry.all.first(where: { $0.arguments == ["keys", "set"] }) else {
            return expect(false, "keys set is in the registry")
        }
        expect(keysSet.previewCommand(extraArguments: ["OPENAI_API_KEY", "--value", "sk-abc"]) == "defenseclaw keys set OPENAI_API_KEY",
               "keys set shows only the variable name")
        expect(CommandRegistry.all.first { $0.arguments == ["keys", "fill-missing", "--yes"] }?.requiresTerminal != false,
               "keys fill-missing prompts per key: terminal-only")
    }

    /// The app's read-only gate: a managed or invalid installation must
    /// never be written through a typed command, whatever the TUI's risk
    /// model calls it.
    private static func readOnlyGateIsStricterThanTheRiskModel() {
        let registry = CommandRegistry.all
        func readsOnly(_ binary: String, _ arguments: String...) -> Bool {
            CommandLineModel.readsOnly(binary: binary, arguments: arguments, registry: registry)
        }
        expect(readsOnly("defenseclaw", "status") && readsOnly("defenseclaw", "config", "show")
               && readsOnly("defenseclaw", "config", "get", "guardrail.mode") && readsOnly("defenseclaw", "config"),
               "plain reads")
        expect(!readsOnly("defenseclaw", "config", "set", "guardrail.mode", "action"), "config set writes, though its risk reads read-only")
        expect(!readsOnly("defenseclaw", "config", "unset", "guardrail.mode") && !readsOnly("defenseclaw", "config", "migrate"),
               "config unset and migrate write")
        expect(!readsOnly("defenseclaw", "doctor"), "doctor rewrites its cache")
        expect(!readsOnly("defenseclaw", "aibom", "scan", "--json"), "an inventory scan writes to the audit store")
        expect(!readsOnly("defenseclaw", "audit", "compact") && !readsOnly("defenseclaw", "settings", "save"), "unlisted writers")
        expect(!readsOnly("defenseclaw", "rollback", "--yes"), "rollback")
        expect(!readsOnly("defenseclaw", "alerts", "acknowledge", "--id", "a"), "acknowledge")
        expect(readsOnly("defenseclaw", "sandbox", "backends", "--help") && readsOnly("defenseclaw", "rollback", "--help"), "--help only prints")
        expect(readsOnly("defenseclaw", "sandbox", "list", "--json") && readsOnly("defenseclaw", "sandbox", "backends", "--json") == false,
               "a read verb reads; an unlisted subcommand without one is confirmed (conservative)")
        expect(!readsOnly("defenseclaw", "sandbox", "stage-images", "--from", "/tmp/x"), "an unlisted command without a read verb is a write")
        expect(!readsOnly("defenseclaw-gateway", "restart") && !readsOnly("defenseclaw-gateway", "stop"), "gateway lifecycle")
        // A registry entry outside the "info" category keeps the palette's
        // existing conservative gate (CommandDefinition.changesState).
        expect(!readsOnly("defenseclaw-gateway", "status"), "non-info registry entries stay confirmed")
    }

    /// DEFENSECLAW_COMMAND_LINE_CASES_JSON: cases computed by the installed
    /// runtime (infer_command_risk, mask_argv, build_command_preview,
    /// wizard_secrets_to_env).
    private static func agreesWithTheInstalledRuntime() {
        guard let raw = ProcessInfo.processInfo.environment["DEFENSECLAW_COMMAND_LINE_CASES_JSON"],
              let data = raw.data(using: .utf8),
              let cases = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !cases.isEmpty else {
            print("  (installed-runtime comparison skipped: no cases exported)")
            return
        }
        for item in cases {
            guard let binary = item["binary"] as? String, let arguments = item["args"] as? [String],
                  let category = item["category"] as? String else { continue }
            let label = ([binary] + arguments).joined(separator: " ")
            let risk = CommandLineModel.risk(category: category, arguments: arguments)
            expect(risk.rawValue == item["risk"] as? String, "risk of `\(label)` [\(category)]: app \(risk.rawValue), runtime \(item["risk"] ?? "?")")
            expect(CommandLineModel.maskedArguments([binary] + arguments) == (item["masked"] as? [String] ?? []),
                   "mask_argv of `\(label)`")
            expect(CommandLineModel.restartEffect(risk: risk, arguments: arguments) == item["restart"] as? String,
                   "restart effect of `\(label)`")
            expect(CommandLineModel.cancelByDefault(binary: binary, arguments: arguments, risk: risk) == (item["cancel"] as? Bool ?? false),
                   "cancel-by-default of `\(label)`")
            let moved = CommandLineModel.secretsToEnvironment(arguments)
            expect(moved.arguments == (item["env_args"] as? [String] ?? []) && moved.environment == (item["env"] as? [String: String] ?? [:]),
                   "wizard_secrets_to_env of `\(label)`")
            if binary == "defenseclaw", item["raw_category"] != nil {
                expect(CommandLineModel.category(forArguments: arguments) == item["raw_category"] as? String, "_category_for_args of `\(label)`")
            }
        }
        print("  (compared \(cases.count) commands with the installed runtime's command-line model)")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
