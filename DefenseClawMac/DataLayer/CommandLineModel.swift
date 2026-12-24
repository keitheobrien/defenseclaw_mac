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

// The TUI's command line (`:`), ported as pure logic: what a typed command
// may be (tui/command_line.py parse_command_line), how risky it is
// (infer_command_risk), what the confirmation says and which button it
// focuses (tui/screens/command_preview.py), which argv values are secrets
// (mask_argv) and which of them travel in the child environment instead
// (tui/panels/setup.py wizard_secrets_to_env). No command is ever handed to a
// shell: the result is always a binary and an argv array.

import Foundation

/// infer_command_risk's vocabulary.
enum CommandRisk: String, Sendable {
    case readOnly = "read-only"
    case setup
    case mutation
    case destructive
    case secret
    case restart
}

/// One command typed into the palette's command line.
struct TypedCommand: Equatable, Sendable {
    var binary: String
    var arguments: [String]
    var category: String
    var risk: CommandRisk
    /// The registry entry the argv extends, when there is one.
    var registryTitle: String?
}

enum CommandLineModel {
    struct ParseError: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    /// command_line.SHELL_OPERATORS.
    static let shellOperators = ["|", ">", "<", "&&", "||", ";", "$(", "`"]

    // MARK: - Secrets in argv

    /// command_preview.SECRET_FLAG_FRAGMENTS.
    private static let secretFlagFragments = ["key", "token", "secret", "password", "credential"]
    /// command_preview.ENV_FLAGS: `--env KEY=VALUE` pairs routinely carry
    /// tokens; the value is redacted and the key kept for context.
    private static let environmentFlags: Set<String> = ["--env", "-e"]

    private static func normalizedFlag(_ flag: String) -> String {
        flag.lowercased().replacingOccurrences(of: "-", with: "_")
    }

    /// command_preview._flag_is_secret.
    static func flagIsSecret(_ flag: String) -> Bool {
        let normalized = normalizedFlag(flag)
        return normalized == "__value" || secretFlagFragments.contains { normalized.contains($0) }
    }

    /// command_line._flag_is_secret: the risk model also counts `--value`.
    private static func flagMarksSecretRisk(_ flag: String) -> Bool {
        let normalized = normalizedFlag(flag)
        return normalized == "__value" || normalized == "__api_key"
            || (secretFlagFragments + ["value"]).contains { normalized.contains($0) }
    }

    /// llm_keys.looks_like_key_shape: starts like a known API key or token.
    static func looksLikeKeyShape(_ value: String) -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:(?:sk-|ghp_|gho_|ghs_|xoxb-|xoxp-)|(?:AKIA|ASIA)[A-Z0-9]{16}|AIza[0-9A-Za-z_-]{30}|eyJ[A-Za-z0-9_-]+\.)"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    /// setup_state.looks_like_secret_value.
    static func looksLikeSecretValue(_ value: String) -> Bool {
        let stripped = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return false }
        if looksLikeKeyShape(stripped) || stripped.lowercased().contains("bearer ") || stripped.contains("-----BEGIN ") {
            return true
        }
        if stripped.filter({ $0 == "." }).count == 2, stripped.count > 40 { return true }
        let envName = stripped.range(of: "^[A-Z_][A-Z0-9_]*$", options: .regularExpression) != nil
        return stripped.count >= 32 && !envName
    }

    /// command_line.env_name_value_in_clear: a `--*-env` flag's value is an
    /// env var NAME, safe to show — unless it looks like a pasted key.
    static func envNameValueInClear(flag: String, value: String) -> Bool {
        normalizedFlag(flag).hasSuffix("_env")
            && value.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
            && !looksLikeSecretValue(value)
    }

    private static func redactedEnvironmentPair(_ pair: String) -> String {
        guard let equals = pair.firstIndex(of: "=") else { return "<redacted>" }
        return "\(pair[..<equals])=<redacted>"
    }

    /// command_preview.mask_argv: likely secret values replaced before argv
    /// is rendered anywhere (preview, pasteboard, Activity).
    static func maskedArguments(_ argv: [String]) -> [String] {
        var masked: [String] = []
        var maskNext = false
        var maskNextEnvironment = false
        for (index, argument) in argv.enumerated() {
            if maskNext {
                masked.append("<redacted>")
                maskNext = false
                continue
            }
            if maskNextEnvironment {
                masked.append(redactedEnvironmentPair(argument))
                maskNextEnvironment = false
                continue
            }
            if argument.hasPrefix("-"), let equals = argument.firstIndex(of: "=") {
                let flag = String(argument[..<equals])
                let value = String(argument[argument.index(after: equals)...])
                if environmentFlags.contains(flag) {
                    masked.append("\(flag)=\(redactedEnvironmentPair(value))")
                    continue
                }
                if flagIsSecret(flag) {
                    masked.append(envNameValueInClear(flag: flag, value: value) ? argument : "\(flag)=<redacted>")
                    continue
                }
            }
            masked.append(argument)
            if environmentFlags.contains(argument) {
                maskNextEnvironment = true
            } else if argument.hasPrefix("--"), flagIsSecret(argument) {
                let following = index + 1 < argv.count ? argv[index + 1] : ""
                maskNext = !envNameValueInClear(flag: argument, value: following)
            }
        }
        return masked
    }

    /// command_line._secret_arg_indexes: whether argv carries a secret value.
    static func carriesSecret(_ arguments: [String]) -> Bool {
        for (index, argument) in arguments.enumerated() where argument.hasPrefix("--") {
            let parts = argument.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let flag = parts[0]
            guard flagMarksSecretRisk(flag) else { continue }
            if parts.count == 2 {
                if !envNameValueInClear(flag: flag, value: parts[1]) { return true }
            } else if index + 1 < arguments.count, !envNameValueInClear(flag: flag, value: arguments[index + 1]) {
                return true
            }
        }
        return false
    }

    /// tui/panels/setup.py WIZARD_SECRET_ENV: (argv prefix, flag, variable).
    static let secretEnvironmentTable: [(prefix: [String], flag: String, variable: String)] = [
        (["setup", "observability", "add"], "--token", "DEFENSECLAW_SETUP_OBSERVABILITY_TOKEN"),
        (["setup", "llm"], "--api-key", "DEFENSECLAW_SETUP_LLM_API_KEY"),
        (["setup", "gateway"], "--token", "DEFENSECLAW_SETUP_GATEWAY_TOKEN"),
        (["setup", "splunk"], "--access-token", "DEFENSECLAW_SETUP_SPLUNK_ACCESS_TOKEN"),
        (["setup", "splunk"], "--hec-token", "DEFENSECLAW_SETUP_SPLUNK_HEC_TOKEN"),
        (["setup", "splunk", "dashboards"], "--o11y-api-token", "SFX_AUTH_TOKEN"),
    ]

    /// wizard_secrets_to_env: move secret `--flag value` pairs the CLI also
    /// reads from the environment out of argv, so the value never reaches a
    /// process listing or Activity.
    static func secretsToEnvironment(_ arguments: [String]) -> (arguments: [String], environment: [String: String]) {
        var names: [String: String] = [:]
        for row in secretEnvironmentTable where Array(arguments.prefix(row.prefix.count)) == row.prefix {
            names[row.flag] = row.variable
        }
        guard !names.isEmpty else { return (arguments, [:]) }
        var out: [String] = []
        var environment: [String: String] = [:]
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if let name = names[argument], index + 1 < arguments.count {
                environment[name] = arguments[index + 1]
                index += 2
                continue
            }
            if let equals = argument.firstIndex(of: "="), let name = names[String(argument[..<equals])] {
                environment[name] = String(argument[argument.index(after: equals)...])
                index += 1
                continue
            }
            out.append(argument)
            index += 1
        }
        return (out, environment)
    }

    // MARK: - Risk

    private static func hasAny(_ arguments: [String], _ needles: Set<String>) -> Bool {
        arguments.contains { needles.contains($0) }
    }

    /// command_line._setup_args_read_only. Bare `setup` is the interactive
    /// connector picker, never read-only.
    private static func setupArgumentsReadOnly(_ arguments: [String]) -> Bool {
        guard arguments.count > 1 else { return false }
        if hasAny(arguments, ["show", "list", "status", "url", "logs", "--show"]) { return true }
        return ["--help", "-h"].contains(arguments[arguments.count - 1])
    }

    /// command_line.infer_command_risk.
    static func risk(category: String, arguments: [String]) -> CommandRisk {
        let lowered = arguments.map { $0.lowercased() }
        // Only the verb determines access. An issuer, ID or reason can
        // itself be "status", "--help" or any other token.
        if lowered.first == "emergency-stop" {
            return CommandRegistry.emergencyStopReads(lowered.dropFirst().first ?? "") ? .readOnly : .destructive
        }
        if carriesSecret(lowered) { return .secret }
        guard let first = lowered.first else { return .readOnly }
        if hasAny(lowered, ["uninstall", "reset", "remove", "delete", "quarantine", "wipe"]) {
            // A dry run only reports what would be removed.
            return lowered.contains("--dry-run") ? .setup : .destructive
        }
        if hasAny(lowered, ["restart", "rotate-token"]) { return .restart }
        // They replace the binaries and restart the gateway.
        if ["upgrade", "rollback"].contains(first) { return .restart }
        if hasAny(lowered, ["block", "disable", "teardown", "stop", "down", "approve", "reject", "allow",
                            "unblock", "unset", "acknowledge", "dismiss"]) {
            return .mutation
        }
        if first == "doctor", lowered.contains("--fix") { return .setup }
        if first == "keys" {
            return lowered.count > 1 && ["list", "check"].contains(lowered[1]) ? .readOnly : .setup
        }
        if first == "setup" { return setupArgumentsReadOnly(lowered) ? .readOnly : .setup }
        if ["config", "status", "version", "doctor"].contains(first) { return .readOnly }
        if ["info", "scan"].contains(category) { return .readOnly }
        if category == "daemon" {
            return ["status", "list-backups"].contains(lowered[lowered.count - 1]) ? .readOnly : .mutation
        }
        if ["setup", "install"].contains(category) { return .setup }
        if ["enforce", "policy", "sandbox", "other", "mutation"].contains(category) {
            if hasAny(lowered, ["info", "list", "scan", "show", "status", "validate", "test", "evaluate",
                                "domains", "export", "dry-run"]) {
                return .readOnly
            }
            return .mutation
        }
        return .readOnly
    }

    /// command_line._category_for_args: the category of a raw command no
    /// registry entry covers.
    static func category(forArguments arguments: [String]) -> String {
        guard let first = arguments.first else { return "info" }
        if ["setup", "init", "config", "keys", "uninstall", "reset", "upgrade"].contains(first) { return "setup" }
        if ["skill", "mcp", "plugin", "tool", "registry", "policy"].contains(first) { return "mutation" }
        if ["doctor", "version", "status", "alerts", "audit", "agent", "aibom"].contains(first) { return "info" }
        return "other"
    }

    // MARK: - Confirmation copy (command_preview.py)

    private static func gatewayVerbs(binary: String, arguments: [String]) -> [String] {
        guard binary.lowercased().hasSuffix("defenseclaw-gateway") else { return [] }
        return arguments.filter { !$0.hasPrefix("-") }.map { $0.lowercased() }
    }

    /// command_preview._upgrade_summary.
    static func upgradeSummary(arguments: [String], installedVersion: String?) -> String {
        let verb = arguments.first?.lowercased() ?? ""
        if verb == "upgrade" {
            let current = installedVersion.map { "DefenseClaw \($0)" } ?? "the installed DefenseClaw"
            let lowered = arguments.map { $0.lowercased() }
            if let index = lowered.firstIndex(of: "--version"), index + 1 < arguments.count {
                return "Upgrade command. Installs release \(arguments[index + 1]) over \(current): "
                    + "replaces the DefenseClaw binaries and restarts the gateway."
            }
            return "Upgrade command. Checks the latest release first. If it is newer than \(current), "
                + "installs it, replaces the DefenseClaw binaries and restarts the gateway; "
                + "if you are up to date, nothing changes."
        }
        if verb == "rollback" {
            let summary = "Rollback command. Restores the previous release's binaries and restarts the gateway."
            guard let installedVersion, installedVersion.compare("1.0.14", options: .numeric) != .orderedAscending else {
                return summary
            }
            return summary + " Rolling back to an earlier 1.0.x release below 1.0.14 sets aside Emergency Stop settings. Verify protection after rollback."
        }
        return ""
    }

    /// command_preview._restart_effect: "yes", "possible" or "no".
    static func restartEffect(risk: CommandRisk, arguments: [String]) -> String {
        let lowered = arguments.map { $0.lowercased() }
        if risk == .restart || hasAny(lowered, ["restart", "rotate-token"]) { return "yes" }
        if risk == .readOnly { return "no" }
        if Array(lowered.prefix(2)) == ["agent", "discovery"], !lowered.contains("--no-restart") {
            let verbs = Set(lowered.dropFirst(2).prefix(2).filter { !$0.hasPrefix("-") })
            if !verbs.isDisjoint(with: ["enable", "disable", "setup"]) { return "yes" }
        }
        if lowered.first == "registry" {
            let verb = lowered.count > 1 ? lowered[1] : ""
            if ["approve", "reject", "require"].contains(verb), !lowered.contains("--no-repromote") { return "yes" }
            if ["sync", "remove"].contains(verb), !lowered.contains("--no-promote") { return "possible" }
        }
        if lowered.first == "setup", !lowered.contains("--no-restart") { return "possible" }
        return "no"
    }

    /// build_command_preview's summary line.
    static func summary(
        binary: String, arguments: [String], category: String, risk: CommandRisk, installedVersion: String?
    ) -> String {
        if arguments.first == "emergency-stop" {
            switch arguments.dropFirst().first {
            case "engage":
                return "Blocks all agents unless scoped. A stop persists until expiry or release. Halt can end turns, contain can freeze processes and terminate can lose unsaved work."
            case "release":
                return arguments.contains("--reset-store")
                    ? "Quarantines invalid state and releases all stops. Agent activity may resume."
                    : "Releases the selected stops. Suspended agents may resume immediately."
            case "resync": return "Permanently advances the issuer’s sequence floor. Earlier directives will be refused."
            default: break
            }
        }
        let upgrade = upgradeSummary(arguments: arguments, installedVersion: installedVersion)
        if !upgrade.isEmpty { return upgrade }
        let verbs = gatewayVerbs(binary: binary, arguments: arguments)
        if verbs == ["stop"] {
            return "Stops the gateway and its watchdog. Hooks are not checked until you start it again: "
                + "fail-open connectors run unchecked and fail-closed connectors refuse tool calls."
        }
        if verbs == ["start"] {
            return "Starts the gateway (and its watchdog, if enabled). Agent hooks are checked again."
        }
        let restart = restartEffect(risk: risk, arguments: arguments)
        if [.setup, .mutation].contains(risk), restart != "no", arguments.first == "registry" {
            let when = restart == "yes" ? "" : " only if it changes policy,"
            return "This registries command restarts a running gateway\(when) so agent hooks use the new policy. "
                + "Runtime traffic may briefly pause."
        }
        if [.setup, .mutation].contains(risk), restart == "yes" {
            return "This \(category) command restarts the gateway. Runtime traffic may briefly pause."
        }
        switch risk {
        case .destructive: return "Destructive command. Review carefully before running."
        case .secret: return "Secret-bearing command. Values are redacted before display."
        case .restart: return "Restart command. Runtime traffic may briefly pause."
        case .setup, .mutation: return "This \(category) command can change DefenseClaw state."
        case .readOnly: return "Read-only command."
        }
    }

    /// CommandPreview.cancel_by_default: destructive, secret-bearing and
    /// restart commands (upgrade and rollback among them), gateway stop and
    /// `registry require` keep the default button on Cancel, so a reflexive
    /// Return cancels instead of running them.
    static func cancelByDefault(binary: String, arguments: [String], risk: CommandRisk) -> Bool {
        if [.destructive, .secret, .restart].contains(risk) { return true }
        if gatewayVerbs(binary: binary, arguments: arguments) == ["stop"] { return true }
        let lowered = arguments.map { $0.lowercased() }
        if Array(lowered.prefix(2)) == ["registry", "require"] { return true }
        return !upgradeSummary(arguments: arguments, installedVersion: nil).isEmpty
    }

    /// The dialog title for a risk.
    static func confirmationTitle(_ risk: CommandRisk) -> String {
        switch risk {
        case .destructive: "Run destructive command?"
        case .secret: "Run command that carries a secret?"
        case .restart: "Run command that restarts the gateway?"
        case .setup, .mutation: "Run command that changes state?"
        case .readOnly: "Run command?"
        }
    }

    // MARK: - Typed commands (parse_command_line)

    private static func isEnvironmentPrefix(_ token: String) -> Bool {
        guard let equals = token.firstIndex(of: "=") else { return false }
        let name = token[..<equals]
        let value = token[token.index(after: equals)...]
        return !name.isEmpty && !value.isEmpty
            && name.replacingOccurrences(of: "_", with: "").allSatisfy { $0.isLetter || $0.isNumber }
    }

    /// registry.match_cli_args: the longest registry entry of `binary` whose
    /// argv the typed argv starts with.
    static func registryEntry(
        binary: String, arguments: [String], registry: [CommandDefinition]
    ) -> CommandDefinition? {
        var best: CommandDefinition?
        for entry in registry where entry.binary == binary {
            guard arguments.count >= entry.arguments.count,
                  Array(arguments.prefix(entry.arguments.count)) == entry.arguments else { continue }
            if best == nil || entry.arguments.count > best!.arguments.count { best = entry }
        }
        return best
    }

    /// Whether argv only reads, for the app's own gates: a read-only or
    /// managed installation refuses everything else, and everything else is
    /// confirmed and recorded as a mutation.
    ///
    /// Deliberately stricter than infer_command_risk, which calls every
    /// `config …`, `doctor` and `audit …` command read-only (the TUI runs
    /// `config set` from its command line without a preview). Here a command
    /// counts as read-only only when the risk model agrees AND either its
    /// registry entry is a non-mutating one or it carries an explicit read
    /// verb.
    static func readsOnly(binary: String, arguments: [String], registry: [CommandDefinition]) -> Bool {
        let lowered = arguments.map { $0.lowercased() }
        if lowered.first == "emergency-stop" {
            return CommandRegistry.emergencyStopReads(lowered.dropFirst().first ?? "")
        }
        if lowered.contains("--help") || lowered.contains("-h") { return true }
        let entry = registryEntry(binary: binary, arguments: arguments, registry: registry)
        let category = entry?.category ?? self.category(forArguments: arguments)
        guard risk(category: category, arguments: arguments) == .readOnly else { return false }
        if lowered.first == "config" {
            // set, unset and migrate go through the config writer.
            return lowered.count == 1 || ["show", "get", "validate", "path", "reference"].contains(lowered[1])
        }
        // A registry entry vouches for its own argv, and for the operand an
        // entry that needs one takes ("config get KEY", "skill info NAME").
        // Words typed after an entry that takes none ("audit" + "compact")
        // are a different command: judged by the read verbs below.
        if let entry, arguments.count == entry.arguments.count || entry.requiresInput {
            return !entry.changesState && !entry.isDestructive
        }
        if ["status", "version"].contains(lowered.first ?? "") { return true }
        return hasAny(lowered, ["list", "show", "status", "get", "validate", "explain", "check", "--check", "--dry-run"])
    }

    /// A raw `defenseclaw …` or `defenseclaw-gateway …` command typed into
    /// the palette (parse_command_line's raw-binary path). `rootCommands` is
    /// the installed CLI's own command list (`defenseclaw --help`); a first
    /// word it does not have is refused before anything runs. A gateway
    /// command must be backed by a registry entry, as in the TUI.
    static func parse(
        _ text: String, rootCommands: Set<String>, registry: [CommandDefinition]
    ) throws -> TypedCommand {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw ParseError(message: "Type a DefenseClaw command.") }
        if shellOperators.contains(where: raw.contains) {
            throw ParseError(message: "Shell operators are not allowed: the command runs directly, not through a shell.")
        }
        var tokens: [String]
        do { tokens = try CommandArgumentParser.parse(raw) } catch {
            throw ParseError(message: error.localizedDescription)
        }
        guard let first = tokens.first else { throw ParseError(message: "Type a DefenseClaw command.") }
        if isEnvironmentPrefix(first) {
            throw ParseError(message: "Environment-prefixed commands are not allowed.")
        }
        // "rollback --yes" reads as "defenseclaw rollback --yes": the first
        // word is still checked against the installed CLI's command list.
        if !["defenseclaw", "defenseclaw-gateway"].contains(first), rootCommands.contains(first) {
            tokens.insert("defenseclaw", at: 0)
        }
        let binary = tokens[0]
        guard ["defenseclaw", "defenseclaw-gateway"].contains(binary) else {
            throw ParseError(message: "Unknown command: \(first). Type a defenseclaw command, such as: defenseclaw status")
        }
        let arguments = Array(tokens.dropFirst())
        let entry = registryEntry(binary: binary, arguments: arguments, registry: registry)
        if binary == "defenseclaw" {
            guard let first = arguments.first else {
                throw ParseError(message: "Raw defenseclaw commands require a subcommand.")
            }
            guard rootCommands.contains(first) else {
                throw ParseError(message: "Unknown defenseclaw command: \(first)")
            }
        } else if entry == nil {
            throw ParseError(message: "Raw defenseclaw-gateway commands must be backed by the command registry.")
        }
        if let entry, entry.requiresInput, arguments.count == entry.arguments.count {
            throw ParseError(message: "\(entry.title) needs \(entry.usage.isEmpty ? "an argument" : entry.usage)")
        }
        let category = entry?.category ?? self.category(forArguments: arguments)
        return TypedCommand(
            binary: binary, arguments: arguments, category: category,
            risk: risk(category: category, arguments: arguments), registryTitle: entry?.title
        )
    }
}

extension CommandDefinition {
    /// The entry's argv with the typed extras, as the runtime's risk model
    /// reads it (infer_command_risk over `cli_args + extra_args`).
    func risk(extraArguments: [String] = []) -> CommandRisk {
        CommandLineModel.risk(category: category, arguments: arguments + extraArguments)
    }

    /// The command as shown in the palette, the confirmation and the
    /// pasteboard: secret values redacted (mask_argv). `keys set` keeps its
    /// own rule — only the variable name is ever shown.
    func previewCommand(extraArguments: [String] = []) -> String {
        if requiresSecretStandardInput { return displayCommand(extraArguments: extraArguments) }
        return CommandLineModel.maskedArguments([binary] + arguments + extraArguments)
            .map(ShellQuoting.quote).joined(separator: " ")
    }
}

extension TypedCommand {
    /// The typed command with secret values redacted.
    var previewCommand: String {
        CommandLineModel.maskedArguments([binary] + arguments).map(ShellQuoting.quote).joined(separator: " ")
    }
}
