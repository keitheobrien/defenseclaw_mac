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

enum CatalogCLIError: LocalizedError {
    case commandFailed(String)
    case invalidJSON(String)

    var errorDescription: String? {
        switch self {
        case .commandFailed(let message): message
        case .invalidJSON(let message): "DefenseClaw returned invalid catalog JSON: \(message)"
        }
    }
}

struct CatalogListing<Item: Sendable>: Sendable {
    var items: [Item]
    var auditHistoryUnavailable: Bool
    var selectedBinaryPath: String?
    var discoveryWarning: String? = nil
}

private struct CatalogRows {
    var values: [(String, [String: Any])]
    var auditHistoryUnavailable: Bool
    var selectedBinaryPath: String?
    var discoveryWarning: String? = nil
}

enum CatalogCLI {
    static let auditHistoryUnavailableMessage = "Audit history is unavailable. Showing a read-only host catalog; repair the DefenseClaw audit store before running catalog actions."

    static func skills(using cli: CLIRunner) async throws -> CatalogListing<SkillItem> {
        let groups = try await rows(resource: "skill", collection: "skills", using: cli)
        let items = groups.values.map { skillItem(group: $0.0, row: $0.1) }
        return CatalogListing(
            items: items,
            auditHistoryUnavailable: groups.auditHistoryUnavailable,
            selectedBinaryPath: groups.selectedBinaryPath
        )
    }

    static func mcps(using cli: CLIRunner) async throws -> CatalogListing<MCPItem> {
        let groups = try await rows(resource: "mcp", collection: "mcp_servers", using: cli)
        let items = groups.values.map { mcpItem(group: $0.0, row: $0.1) }
        return CatalogListing(
            items: items,
            auditHistoryUnavailable: groups.auditHistoryUnavailable,
            selectedBinaryPath: groups.selectedBinaryPath,
            discoveryWarning: groups.discoveryWarning
        )
    }

    static func plugins(using cli: CLIRunner) async throws -> CatalogListing<PluginItem> {
        let groups = try await rows(resource: "plugin", collection: "plugins", using: cli)
        let items = groups.values.map { pluginItem(group: $0.0, row: $0.1) }
        return CatalogListing(
            items: items,
            auditHistoryUnavailable: groups.auditHistoryUnavailable,
            selectedBinaryPath: groups.selectedBinaryPath
        )
    }

    static func tools(using cli: CLIRunner) async throws -> [ToolItem] {
        let groups = try await rows(
            resource: "tool",
            collection: "tools",
            permitIsolatedAuditFallback: false,
            using: cli
        )
        return toolItems(groups.values)
    }

    // MARK: Row decoders (pure; unit-tested without a runtime)

    /// One `skill list --json` row (catalog_state.skill_list_to_row).
    static func skillItem(group: String, row: [String: Any]) -> SkillItem {
        let connector = string(row["connector"]).nonEmpty ?? group
        let name = string(row["name"])
        let actions = stringDict(row["actions"])
        let status = effectiveStatus(
            raw: string(row["status"]).nonEmpty ?? "inactive",
            actions: actions
        )
        return SkillItem(
            key: connector.isEmpty ? name : "\(connector)/\(name)",
            name: name,
            version: string(row["version"]),
            source: string(row["source"]),
            enabled: bool(row["eligible"]) && !bool(row["disabled"]),
            skillDescription: string(row["description"]),
            connector: connector,
            bundled: bool(row["bundled"]),
            status: status,
            verdict: string(row["verdict"]).nonEmpty ?? "-",
            scan: scan(row["scan"]),
            installAction: actions["install"] ?? "",
            fileAction: actions["file"] ?? "",
            runtimeAction: actions["runtime"] ?? "",
            globalDecision: bool(row["global_decision"])
        )
    }

    /// One `mcp list --json` row (catalog_state.mcp_list_to_row over
    /// cmd_mcp._mcp_list_json_items).
    static func mcpItem(group: String, row: [String: Any]) -> MCPItem {
        let connector = string(row["connector"]).nonEmpty ?? group
        let endpoint = string(row["server_url"]).nonEmpty
            ?? string(row["url"]).nonEmpty
            ?? string(row["command"])
        let actions = stringDict(row["actions"])
        // `mcp list --json` rows carry NO status field — governance state
        // lives solely in the actions dict (cmd_mcp._mcp_list_json_items).
        var status = effectiveStatus(
            raw: string(row["status"]).nonEmpty ?? "active",
            actions: actions
        )
        // The agent skips the entry, so it is not live: "not loaded"
        // (mcp_list_to_row). The repair step leads; the bare reason is the
        // fallback.
        let notLoaded = string(row["not_loaded_repair"]).nonEmpty ?? string(row["not_loaded"])
        if !notLoaded.isEmpty, status == "active" { status = "not loaded" }
        return MCPItem(
            name: string(row["name"]),
            transport: string(row["transport"]).nonEmpty ?? (endpoint.hasPrefix("http") ? "http" : "stdio"),
            endpoint: endpoint,
            version: string(row["version"]),
            enabled: status != "disabled",
            source: string(row["source"]),
            connector: connector,
            bundled: bool(row["bundled"]),
            status: status,
            verdict: string(row["verdict"]).nonEmpty ?? "-",
            scan: scan(row["scan"]) ?? mcpSeverityScan(string(row["severity"])),
            notLoaded: notLoaded,
            lastScanError: string(row["last_scan_error"]),
            lastGoodSeverity: string(row["last_good_severity"]),
            installAction: actions["install"] ?? "",
            fileAction: actions["file"] ?? "",
            runtimeAction: actions["runtime"] ?? ""
        )
    }

    /// `mcp list --json` reports its latest scan as one `severity` word and
    /// no `scan` object: "CLEAN" for a scan without findings, else the highest
    /// severity (cmd_mcp._build_mcp_scan_map, _mcp_list_severity). Absent
    /// means the server has no current scan.
    private static func mcpSeverityScan(_ severity: String) -> CatalogScanState? {
        let value = severity.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !value.isEmpty else { return nil }
        let clean = value == "CLEAN"
        return CatalogScanState(clean: clean, maxSeverity: clean ? "" : value)
    }

    /// One `plugin list --json` row (catalog_state.plugin_list_to_row).
    static func pluginItem(group: String, row: [String: Any]) -> PluginItem {
        let connector = string(row["connector"]).nonEmpty ?? group
        let commandID = string(row["id"]).nonEmpty ?? string(row["name"])
        return PluginItem(
            name: string(row["name"]).nonEmpty ?? commandID,
            version: string(row["version"]),
            category: string(row["origin"]),
            enabled: bool(row["enabled"]),
            source: string(row["source"]),
            connector: connector,
            commandID: commandID,
            status: string(row["status"]),
            verdict: string(row["verdict"]).nonEmpty ?? "-",
            scan: scan(row["scan"]),
            pluginDescription: string(row["description"])
        )
    }

    /// `tool list --json` rows (cmd_tool._tool_rows_json).
    ///
    /// The CLI repeats every global rule under each connector group and tags
    /// it with that group's connector (cmd_tool._tool_rows_for_connector,
    /// _tool_row_json_connector). It is still one rule: the TUI's own rows
    /// (catalog_state.tools_from_action_entries) carry no connector for it,
    /// so its actions run unscoped. `tool unblock NAME --connector C` clears
    /// only C's own entry and leaves the global rule in force
    /// (enforce/policy.unblock_tool_for_connector), so a global row is listed
    /// once and keeps no connector.
    static func toolItems(_ rows: [(String, [String: Any])]) -> [ToolItem] {
        var seenGlobal = Set<String>()
        var items: [ToolItem] = []
        for (group, row) in rows {
            let scope = string(row["scope"])
            let status = string(row["status"]).nonEmpty ?? "active"
            let name = string(row["name"]).nonEmpty ?? string(row["target_name"])
            let unscoped = scope == "global" || scope == "source"
            if scope == "global", !seenGlobal.insert("\(name)\u{1f}\(status)").inserted { continue }
            items.append(ToolItem(
                name: name,
                summary: string(row["reason"]),
                signature: "",
                state: toolState(status),
                usageCount: int(row["usage_count"]),
                connector: unscoped ? "" : (string(row["connector"]).nonEmpty ?? group),
                scope: scope,
                commandTarget: string(row["target_name"]).nonEmpty ?? name
            ))
        }
        return items
    }

    /// Flatten a catalog list payload into `(group connector, row)` pairs: the
    /// per-connector groups of a multi-connector install, or bare rows.
    static func flattenGroups(_ payload: [[String: Any]], collection: String) -> [(String, [String: Any])] {
        var flattened: [(String, [String: Any])] = []
        for group in payload {
            let connector = string(group["connector"])
            if let nested = group[collection] as? [[String: Any]] {
                flattened += nested.map { (connector, $0) }
            } else if group["name"] != nil || group["target_name"] != nil {
                flattened.append((connector, group))
            }
        }
        return flattened
    }

    /// Decode the rows of a `<resource> list --json` output.
    static func catalogRows(fromOutput output: String, collection: String) throws -> [(String, [String: Any])] {
        let data = try jsonData(from: output)
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CatalogCLIError.invalidJSON("expected a top-level array")
        }
        return flattenGroups(payload, collection: collection)
    }

    private static func rows(
        resource: String,
        collection: String,
        permitIsolatedAuditFallback: Bool = true,
        using cli: CLIRunner
    ) async throws -> CatalogRows {
        let command = permitIsolatedAuditFallback
            ? await cli.runReadOnlyCatalogList(resource: resource)
            : CatalogListCLIResult(
                result: await cli.run(arguments: [resource, "list", "--json"], mutation: false),
                usedIsolatedAuditStore: false,
                selectedBinaryPath: nil
            )
        let result = command.result
        let partialWarning = partialMCPWarning(resource: resource, result: result)
        guard result.succeeded || partialWarning != nil else {
            let detail = catalogFailureDetail(result)
            throw CatalogCLIError.commandFailed(
                detail.isEmpty
                    ? "DefenseClaw \(resource) list failed (exit \(result.exitCode))."
                    : detail
            )
        }
        let flattened = try catalogRows(fromOutput: result.output, collection: collection)
        return CatalogRows(
            values: flattened,
            auditHistoryUnavailable: command.usedIsolatedAuditStore,
            selectedBinaryPath: command.selectedBinaryPath,
            discoveryWarning: partialWarning
        )
    }

    /// The runtime deliberately exits 1 after emitting valid rows when one
    /// MCP discovery source cannot be read. Keep that explicit partial state;
    /// never treat other failures, cancellations or truncated JSON as success.
    static func partialMCPWarning(resource: String, result: CLIResult) -> String? {
        guard resource == "mcp", result.exitCode == 1, !result.cancelled, !result.outputTruncated,
              let parsed = InventoryOutputParser.parse(result.output),
              parsed.documents.allSatisfy({ $0["mcp_servers"] is [[String: Any]] || $0["name"] is String })
        else { return nil }
        let lines = parsed.diagnostics.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        guard !lines.isEmpty, lines.allSatisfy({
            $0.hasPrefix("error: MCP discovery source is unreadable for connector=")
                || $0.hasPrefix("error: MCP discovery source is malformed for connector=")
        }) else { return nil }
        return "MCP discovery is incomplete. Showing readable entries; catalog actions are disabled.\n"
            + lines.joined(separator: "\n")
    }

    static func catalogFailureDetail(_ result: CLIResult) -> String {
        if let parsed = InventoryOutputParser.parse(result.output) {
            let diagnostic = parsed.diagnostics.trimmingCharacters(in: .whitespacesAndNewlines)
            return diagnostic.isEmpty ? "Catalog command failed (exit \(result.exitCode)); returned rows could not be trusted." : diagnostic
        }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func jsonData(from output: String) throws -> Data {
        guard let data = InventoryOutputParser.firstJSONArrayData(in: output) else {
            throw CatalogCLIError.invalidJSON(String(output.prefix(240)))
        }
        return data
    }

    private static func scan(_ value: Any?) -> CatalogScanState? {
        guard let value = value as? [String: Any] else { return nil }
        var counts: [String: Int] = [:]
        if let raw = value["severity_counts"] as? [String: Any] {
            for (bucket, count) in raw where int(count) > 0 { counts[bucket.lowercased()] = int(count) }
        }
        return CatalogScanState(
            clean: bool(value["clean"]),
            maxSeverity: string(value["max_severity"]),
            totalFindings: int(value["total_findings"]),
            target: string(value["target"]),
            severityCounts: counts,
            scannedAt: string(value["scanned_at"])
        )
    }

    private static func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        // A JSON null is "no value" (Python's `str(raw.get(key) or "")`), never
        // the text "<null>": `tool list --json` emits `"connector": null` for
        // source-scope rows (cmd_tool._tool_row_json_connector).
        if value is NSNull { return "" }
        if let value { return String(describing: value) }
        return ""
    }

    private static func bool(_ value: Any?) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return ["true", "yes", "1", "enabled", "active"].contains(string(value).lowercased())
    }

    private static func int(_ value: Any?) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        return Int(string(value)) ?? 0
    }

    private static func toolState(_ status: String) -> ToolState {
        switch status.lowercased() {
        case "blocked", "block": .block
        case "allowed", "allow": .allow
        default: .observe
        }
    }

    /// Effective governance state for the Status column and action menus,
    /// mirroring the CLI's `_skill_status_display` precedence: the raw roster
    /// status (disabled flag / allowlist block) wins, then explicit action
    /// entries in `compute_verdict` order — quarantine > block > disable >
    /// allow. Skills' raw status is only disabled/blocked/active/inactive and
    /// MCP rows have no raw status at all, so quarantined/allowed can ONLY
    /// come from the actions dict.
    private static func effectiveStatus(raw: String, actions: [String: String]) -> String {
        let rawStatus = raw.lowercased()
        if rawStatus == "disabled" || rawStatus == "blocked" { return rawStatus }
        if actions["file"] == "quarantine" { return "quarantined" }
        if actions["install"] == "block" { return "blocked" }
        if actions["runtime"] == "disable" { return "disabled" }
        if actions["install"] == "allow" { return "allowed" }
        return raw
    }

    private static func stringDict(_ value: Any?) -> [String: String] {
        guard let value = value as? [String: Any] else { return [:] }
        return value.reduce(into: [:]) { result, item in
            let text = string(item.value)
            if !text.isEmpty { result[item.key] = text }
        }
    }
}

struct CatalogResourceAction: Identifiable, Hashable {
    var verb: String
    var label: String
    var detail: String
    var systemImage: String
    var readOnly: Bool = false
    /// Whether running this action can change installation-owned state. This
    /// is intentionally independent from confirmation: scans are one-click
    /// operations, but they still refresh on-disk catalog caches.
    var changesState: Bool = true
    var destructive: Bool = false
    var id: String { verb }
}

struct CatalogInvocation: Identifiable {
    var id = UUID()
    var title: String
    var arguments: [String]
    var detail: String
    var requiresConfirmation: Bool
    var changesState: Bool = true
    var destructive: Bool
    /// Variables handed to the child process only, never argv: the TUI routes
    /// the MCP form's `KEY=VAL` pairs this way so a secret is not visible in a
    /// process listing (mcp_set_form.MCPSetResult.env). Activity masks values.
    var environment: [String: String] = [:]

    var displayCommand: String {
        let masked = environment.keys.sorted().map { "\($0)=••••••" }
        return (masked + ["defenseclaw"] + arguments).map(ShellQuoting.quote).joined(separator: " ")
    }
}

/// Why the Set MCP form cannot build a safe command
/// (mcp_set_form.MCPSetValidationError).
struct MCPSetValidationError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

enum CatalogActions {
    static func skills(_ item: SkillItem) -> [CatalogResourceAction] {
        if item.bundled {
            return [
                action("info", "Info", "Show bundled skill details", "info.circle", readOnly: true),
            ]
        }
        let status = item.status.lowercased()
        // A watcher block also disables (and may quarantine) the skill, so its
        // status reads "disabled"; it still needs Unblock, not Block
        // (catalog_state.skill_actions).
        if item.installAction == "block", status != "blocked" {
            return skillStatusActions(status).filter { !["block", "allow"].contains($0.verb) } + [
                action("unblock", "Unblock", "Remove from the block list", "lock.open"),
                action("allow", "Allow", "Pin as allow-listed", "checkmark.shield"),
            ]
        }
        return skillStatusActions(status)
    }

    private static func skillStatusActions(_ status: String) -> [CatalogResourceAction] {
        var actions = [
            action("scan", "Scan", "Run the skill security scan", "shield.lefthalf.filled", readOnly: true, changesState: true),
            action("info", "Info", "Show full skill details", "info.circle", readOnly: true),
        ]
        switch status {
        case "blocked":
            actions += [action("unblock", "Unblock", "Remove from the block list", "lock.open"),
                        action("allow", "Allow", "Pin as allow-listed", "checkmark.shield")]
        case "allowed":
            actions += [action("block", "Block", "Add to the block list", "nosign"),
                        action("disable", "Disable", "Disable at runtime", "pause.circle")]
        case "quarantined":
            // A quarantined skill is no longer in its skill folder, so a scan
            // cannot find it; restore it first (catalog_state.skill_actions).
            actions.removeAll { $0.verb == "scan" }
            actions += [action("restore", "Restore", "Restore from quarantine, then scan", "arrow.uturn.backward")]
        case "disabled":
            actions += [action("enable", "Enable", "Enable at runtime", "play.circle"),
                        action("block", "Block", "Add to the block list", "nosign")]
        default:
            actions += [
                action("block", "Block", "Add to the block list", "nosign"),
                action("allow", "Allow", "Add to the allow list", "checkmark.shield"),
                action("disable", "Disable", "Disable at runtime", "pause.circle"),
                action("quarantine", "Quarantine", "Move files to quarantine", "shippingbox.and.arrow.backward", destructive: true),
                action("install", "Install", "Install through ClawHub", "square.and.arrow.down"),
            ]
        }
        return actions
    }

    /// connector_paths.unset_mcp_server explicitly refuses these connectors.
    static let readOnlyMCPConfigurations: Set<String> = ["amp", "kiro", "zeptoclaw"]

    /// catalog_state.mcp_unset_target_for_connector. Describe the connector's
    /// expected file, leaving custom homes and workspace resolution to the CLI.
    static func mcpConfiguration(_ connector: String) -> String {
        switch connector.lowercased() {
        case "claudecode": "Claude Code .claude.json or legacy settings.json"
        case "codex": "Codex config.toml"
        case "hermes": "Hermes config.yaml"
        case "cursor": ".cursor/mcp.json"
        case "devin": "Devin mcp_config.json"
        case "copilot": "Copilot mcp-config.json or workspace .github/mcp.json"
        case "antigravity": "Antigravity mcp_config.json (user or workspace)"
        case "opencode": "opencode.json (user or workspace)"
        case "openclaw": "the OpenClaw configuration"
        case "zeptoclaw": "ZeptoClaw settings"
        case "kiro": "Kiro settings"
        case "amp": "Amp settings"
        default: "the connector configuration"
        }
    }

    static func mcps(_ item: MCPItem) -> [CatalogResourceAction] {
        if item.bundled {
            return [
                action("info", "Info", "Show bundled MCP details", "info.circle", readOnly: true),
            ]
        }
        var actions = [
            action("scan", "Scan", "Run the MCP security scan", "shield.lefthalf.filled", readOnly: true, changesState: true),
            action("info", "Info", "Show MCP list details", "info.circle", readOnly: true),
        ]
        switch item.status.lowercased() {
        case "blocked":
            actions += [action("unblock", "Unblock", "Remove from the block list", "lock.open"),
                        action("unset", "Unset", "Remove this server from \(mcpConfiguration(item.connector)).", "minus.circle", destructive: true)]
        case "allowed":
            actions += [action("block", "Block", "Add to the block list", "nosign"),
                        action("unset", "Unset", "Remove this server from \(mcpConfiguration(item.connector)).", "minus.circle", destructive: true)]
        default:
            actions += [action("block", "Block", "Add to the block list", "nosign"),
                        action("allow", "Allow", "Add to the allow list", "checkmark.shield")]
        }
        if readOnlyMCPConfigurations.contains(item.connector.lowercased()) {
            actions.removeAll { $0.verb == "unset" }
        }
        return actions
    }

    static func plugins(_ item: PluginItem) -> [CatalogResourceAction] {
        var actions = [
            action("scan", "Scan", "Run the plugin security scan", "shield.lefthalf.filled", readOnly: true, changesState: true),
            action("info", "Info", "Show full plugin details", "info.circle", readOnly: true),
        ]
        if item.verdict.lowercased() == "blocked" {
            actions.append(action("unblock", "Unblock", "Remove from the block list (runs plugin unblock)", "lock.open"))
        } else if item.verdict.lowercased() == "allowed" {
            actions.append(action("block", "Block", "Add to the install block list", "nosign"))
        } else {
            actions += [action("block", "Block", "Add to the install block list", "nosign"),
                        action("allow", "Allow", "Add to the install allow list", "checkmark.shield")]
        }
        actions.append(item.enabled
            ? action("disable", "Disable", "Disable at runtime", "pause.circle")
            : action("enable", "Enable", "Enable at runtime", "play.circle"))
        actions.append(item.status.lowercased().contains("quarantine")
            ? action("restore", "Restore", "Restore from quarantine", "arrow.uturn.backward")
            : action("quarantine", "Quarantine", "Move files to quarantine", "shippingbox.and.arrow.backward", destructive: true))
        actions.append(action("remove", "Remove", "Delete plugin files from disk", "trash", destructive: true))
        return actions
    }

    static func tools(_ item: ToolItem) -> [CatalogResourceAction] {
        var actions = [action("status", "Info", "Show tool policy status", "info.circle", readOnly: true)]
        switch item.status.lowercased() {
        case "blocked":
            actions += [action("unblock", "Unblock", "Remove from block and allow lists", "lock.open"),
                        action("allow", "Allow", "Pin as allow-listed", "checkmark.shield")]
        case "allowed":
            actions += [action("unblock", "Unblock", "Remove from block and allow lists", "lock.open"),
                        action("block", "Block", "Add to the tool block list", "nosign")]
        default:
            actions += [action("block", "Block", "Add to the tool block list", "nosign"),
                        action("allow", "Allow", "Pin as allow-listed", "checkmark.shield")]
        }
        return actions
    }

    static func invocation(_ action: CatalogResourceAction, skill: SkillItem) -> CatalogInvocation {
        // A connector-scoped unblock leaves an unscoped (every-connector)
        // block in force and only says so; the bare command clears it
        // (catalog_state.skill_action_intent).
        if action.verb == "unblock", skill.globalDecision {
            var command = invocation(action, resource: "skill", target: skill.name, connector: "")
            command.title += " (every connector)"
            return command
        }
        return invocation(action, resource: "skill", target: skill.name, connector: skill.connector)
    }

    static func invocation(_ action: CatalogResourceAction, mcp: MCPItem) -> CatalogInvocation {
        if action.verb == "info" {
            var args = ["mcp", "list"]
            appendConnector(mcp.connector, to: &args)
            return make(action, arguments: args, target: mcp.name)
        }
        return invocation(action, resource: "mcp", target: mcp.name, connector: mcp.connector)
    }

    static func invocation(_ action: CatalogResourceAction, plugin: PluginItem) -> CatalogInvocation {
        // `plugin unblock` clears enforcement without an allow entry; `plugin
        // allow` would allow-list the plugin over later scan verdicts
        // (catalog_state.plugin_action_intent).
        var command = invocation(action, resource: "plugin",
                                 target: plugin.commandID.nonEmpty ?? plugin.name, connector: plugin.connector)
        if let consequence = pluginConsequence(action.verb, plugin: plugin) { command.detail = consequence }
        return command
    }

    /// What Block and Unblock do to an installed copy
    /// (catalog_state._plugin_consequence, _PLUGIN_CONSEQUENCES).
    static func pluginConsequence(_ verb: String, plugin: PluginItem) -> String? {
        let name = plugin.name.nonEmpty ?? plugin.commandID
        switch verb {
        case "block" where !plugin.enabled && plugin.status != "quarantined":
            return "Block refuses new installs of \(name); the installed copy is disabled, so it does not load."
        case "block":
            return "Block refuses new installs of \(name); the installed copy keeps loading until you quarantine or disable it."
        case "unblock":
            return "Unblock clears DefenseClaw's block, allow, quarantine and disable entries for \(name); "
                + "it keeps the on/off setting from the agent's own config."
        default:
            return nil
        }
    }

    /// `defenseclaw mcp set` for the Set MCP form
    /// (mcp_set_form.MCPSetFormValues.build_result).
    ///
    /// Name is required and exactly one of Command or URL: a local command
    /// and a remote URL are scanned differently, so a mixed entry would scan
    /// one and install the other. `--transport` is sent only when chosen
    /// (blank = the CLI infers it, so a streamable-HTTP URL is not written as
    /// SSE). Env pairs go to the child's environment, never argv.
    static func mcpSet(
        name: String,
        command: String,
        arguments: String,
        url: String,
        transport: String,
        env: String,
        skipScan: Bool,
        connector: String
    ) throws -> CatalogInvocation {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let transport = transport.trimmingCharacters(in: .whitespacesAndNewlines)
        let connector = connector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw MCPSetValidationError(message: "name is required") }
        // The name is the first positional argument; it must not read as an option.
        guard !name.hasPrefix("-") else { throw MCPSetValidationError(message: "name cannot start with -") }
        if command.isEmpty && url.isEmpty {
            throw MCPSetValidationError(message: "one of Command or URL is required")
        }
        if !command.isEmpty && !url.isEmpty {
            throw MCPSetValidationError(message: "provide exactly one of Command or URL, not both")
        }
        var args = ["mcp", "set", name]
        if !command.isEmpty { args += ["--command", command] }
        if !arguments.isEmpty { args += ["--args", arguments] }
        if !url.isEmpty { args += ["--url", url] }
        if !transport.isEmpty { args += ["--transport", transport] }
        let environment = try mcpEnvironment(env)
        if skipScan { args.append("--skip-scan") }
        if !connector.isEmpty { args += ["--connector", connector] }
        return CatalogInvocation(title: "Set MCP server \(name)", arguments: args,
                                 detail: "Scan and write this MCP server to connector configuration.",
                                 requiresConfirmation: true, destructive: false, environment: environment)
    }

    /// Comma-separated `KEY=VAL` pairs (mcp_set_form.parse_env_pairs); the
    /// value keeps any later "=".
    static func mcpEnvironment(_ value: String) throws -> [String: String] {
        var environment: [String: String] = [:]
        for rawPair in value.split(separator: ",", omittingEmptySubsequences: false) {
            let pair = rawPair.trimmingCharacters(in: .whitespacesAndNewlines)
            if pair.isEmpty { continue }
            guard let separator = pair.firstIndex(of: "="), separator != pair.startIndex else {
                throw MCPSetValidationError(message: "env \"\(pair)\" is not KEY=VAL")
            }
            environment[String(pair[..<separator])] = String(pair[pair.index(after: separator)...])
        }
        return environment
    }

    static func invocation(_ action: CatalogResourceAction, tool: ToolItem) -> CatalogInvocation {
        invocation(action, resource: "tool", target: tool.commandTarget.nonEmpty ?? tool.name, connector: tool.connector)
    }

    private static func invocation(
        _ action: CatalogResourceAction,
        resource: String,
        verb: String? = nil,
        target: String,
        connector: String
    ) -> CatalogInvocation {
        var args = [resource, verb ?? action.verb]
        appendConnector(connector, to: &args)
        // Catalog names originate outside the app and may start with "-".
        // End option parsing before the positional target.
        args += ["--", target]
        return make(action, arguments: args, target: target)
    }

    private static func appendConnector(_ connector: String, to args: inout [String]) {
        if !connector.isEmpty { args += ["--connector", connector] }
    }

    private static func make(
        _ action: CatalogResourceAction,
        arguments: [String],
        target: String
    ) -> CatalogInvocation {
        CatalogInvocation(
            title: "\(action.label) \(target)",
            arguments: arguments,
            detail: action.detail,
            requiresConfirmation: !action.readOnly,
            changesState: action.changesState,
            destructive: action.destructive
        )
    }

    private static func action(
        _ verb: String,
        _ label: String,
        _ detail: String,
        _ image: String,
        readOnly: Bool = false,
        changesState: Bool? = nil,
        destructive: Bool = false
    ) -> CatalogResourceAction {
        CatalogResourceAction(verb: verb, label: label, detail: detail, systemImage: image,
                              readOnly: readOnly, changesState: changesState ?? !readOnly,
                              destructive: destructive)
    }
}

/// Why a catalog table is empty, in the TUI's order (catalog_state
/// `empty_state`, `connector_filter_empty_state`): a search that matches
/// nothing, then a connector filter that hides every row, then the panel's
/// own "nothing was reported" text.
enum CatalogEmptyState {
    /// The TUI's Tools hint (catalog_state.TOOLS_ADD_HINT), worded for the
    /// command palette that takes the same command here.
    static let toolsAddHint = "To add a rule, open the command palette and run: "
        + "tool block <tool-name> --connector <connector> (or tool allow)."

    static func message(
        noun: String,
        search: String,
        connectorFilter: String,
        totalCount: Int,
        fallback: String
    ) -> String {
        if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, totalCount > 0 {
            return "No \(noun) match the filter."
        }
        let connector = connectorFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        if !connector.isEmpty, totalCount > 0 {
            return "No \(noun) for \(friendlyConnectorName(connector)); \(totalCount) in other connectors. "
                + "Choose All connectors to see them."
        }
        return fallback
    }
}

/// The catalog row detail the TUI shows below its tables
/// (catalog_state.catalog_detail_text): identity, enforcement decisions, scan
/// posture and provenance, as label / value pairs for the inspector.
enum CatalogDetail {
    /// `install=block  runtime=-  file=-`: which of the three enforcement
    /// decisions drives the status (catalog_state._format_decisions).
    static func decisions(install: String, runtime: String, file: String) -> String {
        "install=\(install.isEmpty ? "-" : install)  runtime=\(runtime.isEmpty ? "-" : runtime)  file=\(file.isEmpty ? "-" : file)"
    }

    /// `blocked, quarantined` (catalog_state.CatalogActionState.summary).
    static func actionSummary(install: String, runtime: String, file: String) -> String {
        var parts: [String] = []
        if install == "block" { parts.append("blocked") }
        if install == "allow" { parts.append("allowed") }
        if file == "quarantine" { parts.append("quarantined") }
        if runtime == "disable" { parts.append("disabled") }
        return parts.isEmpty ? "-" : parts.joined(separator: ", ")
    }

    /// `crit 1 high 2 low 3`: non-zero buckets, worst first
    /// (catalog_state._format_severity_breakdown).
    static func severityBreakdown(_ counts: [String: Int]) -> String {
        [("critical", "crit"), ("high", "high"), ("medium", "med"), ("low", "low"), ("info", "info")].compactMap { bucket, label in
            let count = counts[bucket] ?? 0
            return count > 0 ? "\(label) \(count)" : nil
        }.joined(separator: " ")
    }

    /// `HIGH · 3 findings · high 2 low 1 · target=/path`
    /// (catalog_state._scan_line). A clean scan skips the count.
    static func scanLine(_ scan: CatalogScanState, includeTarget: Bool = true) -> String {
        let severity = scan.maxSeverity.isEmpty ? (scan.clean ? "CLEAN" : "UNKNOWN") : scan.maxSeverity.uppercased()
        var parts = [severity]
        if !scan.clean || scan.totalFindings > 0 {
            parts.append("\(scan.totalFindings) finding\(scan.totalFindings == 1 ? "" : "s")")
        }
        let breakdown = severityBreakdown(scan.severityCounts)
        if !breakdown.isEmpty { parts.append(breakdown) }
        if includeTarget, !scan.target.isEmpty { parts.append("target=\(scan.target)") }
        return parts.joined(separator: " · ")
    }

    /// Minutes since a plugin scan time ("YYYY-MM-DD HH:MM:SS UTC"), or nil
    /// when it does not parse (catalog_state._scan_age_minutes).
    static func scanAgeMinutes(_ scannedAt: String, now: Date) -> Int? {
        guard let when = scanDate(scannedAt) else { return nil }
        return max(0, Int(now.timeIntervalSince(when) / 60))
    }

    /// `2026-10-02 16:53Z (15 h ago)` (catalog_state._scanned_line): a verdict
    /// from a scan many builds old must not read as current.
    static func scannedLine(_ scannedAt: String, now: Date) -> String {
        guard let when = scanDate(scannedAt), let minutes = scanAgeMinutes(scannedAt, now: now) else { return scannedAt }
        let age = minutes < 60 ? "\(minutes) min" : (minutes < 48 * 60 ? "\(minutes / 60) h" : "\(minutes / (24 * 60)) d")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "\(formatter.string(from: when))Z (\(age) ago)"
    }

    private static func scanDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return formatter.date(from: text)
    }

    /// `registry:<id>` for an asset a registry sync promoted
    /// (panels/registries.registry_badge); "" for any other asset.
    static func registryBadge(_ sourceID: String, maximumIDCharacters: Int = 18) -> String {
        var source = sourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return "" }
        if source.count > maximumIDCharacters { source = String(source.prefix(max(0, maximumIDCharacters - 3))) + "..." }
        return "registry:\(source)"
    }

    /// Name → registry source id for the assets a registry sync promoted:
    /// the `asset_policy.<kind>.registry` rules whose reason is
    /// `registry:<id>` (app._registry_attribution_from_config). Rules an
    /// operator wrote are skipped, so the badge marks only promoted assets.
    static func registryAttribution(raw: YAMLNode, kind: String) -> [String: String] {
        var out: [String: String] = [:]
        for rule in raw["asset_policy.\(kind).registry"]?.sequence ?? [] {
            guard let fields = rule.mapping else { continue }
            let name = fields["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let reason = fields["reason"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty, reason.hasPrefix("registry:") else { continue }
            let sourceID = String(reason.dropFirst("registry:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !sourceID.isEmpty { out[name] = sourceID }
        }
        return out
    }

    /// catalog_state._format_skill_detail.
    static func skill(_ item: SkillItem, registrySource: String = "") -> [(String, String)] {
        var rows: [(String, String)] = [
            ("Status", item.status),
            ("Actions", actionSummary(install: item.installAction, runtime: item.runtimeAction, file: item.fileAction)),
            ("Decisions", decisions(install: item.installAction, runtime: item.runtimeAction, file: item.fileAction)),
            ("Scan", item.scan.map { scanLine($0) } ?? "Not scanned"),
            ("Connector", item.connector),
            ("Source", item.source),
            ("Registry", registryBadge(registrySource)),
        ]
        let severity = item.scan?.maxSeverity ?? ""
        if !item.verdict.isEmpty, item.verdict != "-", item.verdict != item.status, item.verdict != severity {
            rows.append(("Verdict", item.verdict))
        }
        return rows.filter { !$0.1.isEmpty }
    }

    /// catalog_state._format_mcp_detail.
    static func mcp(_ item: MCPItem, registrySource: String = "") -> [(String, String)] {
        let isURL = item.endpoint.contains("://")
        var rows: [(String, String)] = [
            ("Status", item.status),
            ("Actions", actionSummary(install: item.installAction, runtime: item.runtimeAction, file: item.fileAction)),
            ("Decisions", decisions(install: item.installAction, runtime: item.runtimeAction, file: item.fileAction)),
            ("Transport", item.transport.isEmpty ? "-" : item.transport),
            (isURL ? "URL" : "Command", item.endpoint),
            ("Scan", item.scan.map { scanLine($0) } ?? ""),
            ("Last scan error", item.lastScanError),
            ("Last good scan", item.lastGoodSeverity),
            ("Connector", item.connector),
            ("Registry", registryBadge(registrySource)),
        ]
        if !item.bundled && CatalogActions.readOnlyMCPConfigurations.contains(item.connector.lowercased()) {
            rows.append(("Unset", "Read-only here. Manage this entry in \(CatalogActions.mcpConfiguration(item.connector))."))
        }
        let severity = item.scan.map { $0.clean ? "CLEAN" : $0.maxSeverity } ?? ""
        if !item.verdict.isEmpty, item.verdict != "-", item.verdict != item.status, item.verdict.uppercased() != severity.uppercased() {
            rows.append(("Verdict", item.verdict))
        }
        rows.append(("Not loaded", item.notLoaded))
        return rows.filter { !$0.1.isEmpty }
    }

    /// A plugin scan younger than this is "just scanned"
    /// (catalog_state.PLUGIN_RECENT_SCAN_MINUTES).
    static let pluginRecentScanMinutes = 60

    /// catalog_state._format_plugin_detail.
    static func plugin(_ item: PluginItem, now: Date = Date()) -> [(String, String)] {
        let status = item.status.isEmpty ? (item.enabled ? "enabled" : "disabled") : item.status
        var rows: [(String, String)] = [("Status", status)]
        // "Status enabled  Enabled yes" would say the same thing twice.
        if !["enabled", "disabled"].contains(status.lowercased()) { rows.append(("Enabled", item.enabled ? "yes" : "no")) }
        rows.append(("Version", item.version))
        rows.append(("Origin", item.category))
        rows.append(("Connector", item.connector))
        let age = item.scan.flatMap { $0.scannedAt.isEmpty ? nil : scanAgeMinutes($0.scannedAt, now: now) }
        let recent = age.map { $0 < pluginRecentScanMinutes } ?? false
        if let scan = item.scan {
            rows.append(("Scan", scanLine(scan, includeTarget: false)))
            if !scan.scannedAt.isEmpty {
                rows.append(("Scanned", scannedLine(scan.scannedAt, now: now) + (recent ? "" : " · scan again to use this build")))
            }
        }
        if item.verdict == "rejected" {
            rows.append(("Verdict", "rejected: the policy refuses it at install; this copy still loads until you act (Quarantine)"))
        } else if !item.verdict.isEmpty, item.verdict != "-", item.verdict != status, item.verdict != (item.scan?.maxSeverity ?? "") {
            rows.append(("Verdict", item.verdict))
        }
        if let scan = item.scan, scan.totalFindings > 0 {
            // The list payload has only the counts; say where the findings are.
            rows.append(("Findings", recent ? "listed in the scan output in Activity" : "scan again to list them"))
        }
        rows.append(("Source", item.source))
        return rows.filter { !$0.1.isEmpty }
    }

    /// catalog_state._format_tool_detail.
    static func tool(_ item: ToolItem) -> [(String, String)] {
        var rows: [(String, String)] = [
            ("Status", item.status),
            ("Scope", item.scope.isEmpty ? "(global)" : item.scope),
            ("Connector", item.connector),
            ("Reason", item.summary),
        ]
        if !item.commandTarget.isEmpty, item.commandTarget != item.name { rows.append(("Target", item.commandTarget)) }
        return rows.filter { !$0.1.isEmpty }
    }
}
