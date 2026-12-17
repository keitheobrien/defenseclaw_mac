// Copyright 2026 Cisco Systems, Inc. and its affiliates
// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Bounded read-only projections of the 1.0 TUI's IDE and agent identity rows.
enum RuntimeV1Inventory {
    /// Enabled cell for an IDE plugin row, as `defenseclaw agent ide-plugins`
    /// and the TUI word it (inventory_state.IDE_PLUGIN_ENABLED_LABELS).
    static let idePluginEnabledLabels = [
        "enabled": "yes", "disabled": "no", "client_side_unknown": "client side", "unknown": "unknown",
    ]
    /// IDE cell suffix for a plugin of a remote install (IDE_REMOTE_LABELS).
    static let ideRemoteLabels = ["ssh_server": "ssh", "jetbrains_remote_dev": "remote dev"]

    static func idePluginEnabledLabel(_ raw: String) -> String {
        raw.isEmpty ? "unknown" : (idePluginEnabledLabels[raw] ?? raw)
    }

    /// "<product> <version> (<location>)" (the TUI's IDEPluginRow.ide_label).
    static func ideLabel(product: String, version: String, scope: String, remoteKind: String) -> String {
        var label = version.isEmpty ? product : "\(product) \(version)"
        let location = remoteKind.isEmpty ? (scope == "remote" ? "remote" : "") : (ideRemoteLabels[remoteKind] ?? "remote")
        if !location.isEmpty { label += " (\(location))" }
        return label
    }

    static func ideRows(_ document: [String: Any]) -> [InventoryItem] {
        ((document["ide_plugins"] as? [[String: Any]]) ?? []).prefix(10_000).map { row in
            let name = text(row, "plugin_id", "display_name")
            let user = text(row, "user", "user_name", "user_id")
            let product = text(row, "ide_product", "ide_family")
            let ide = ideLabel(product: product, version: text(row, "ide_version"), scope: text(row, "scope"), remoteKind: text(row, "remote_kind"))
            let fields = projectedFields(row, keys: ["plugin_id", "display_name", "publisher", "version", "user", "user_name", "user_id", "ide_family", "ide_product", "ide_version", "enabled", "enabled_source", "scope", "remote_kind", "is_ai", "ai_signature_id", "installed_at", "last_seen", "fingerprint"])
            return InventoryItem(category: .idePlugins, name: name, version: text(row, "version"),
                path: [user, product, text(row, "scope"), text(row, "fingerprint")].joined(separator: "/"),
                detail: [ide, user, (row["is_ai"] as? Bool) == true ? "AI extension" : ""].filter { !$0.isEmpty }.joined(separator: " · "),
                status: idePluginEnabledLabel(text(row, "enabled")), fields: fields)
        }
    }

    /// Whether a document's IDE plugin inventory stopped at its bound
    /// (summary.ide_plugins.partial): the tab count reads "N+".
    static func idePluginsPartial(_ document: [String: Any]) -> Bool {
        (((document["summary"] as? [String: Any])?["ide_plugins"] as? [String: Any])?["partial"] as? Bool) ?? false
    }

    /// The summary's IDE plugin line, "N (X AI, Y disabled, Z users)"
    /// (inventory_state._ide_count_summary).
    static func ideCountSummary(_ rows: [InventoryItem]) -> String {
        let plugins = rows.filter { $0.category == .idePlugins }
        let ai = plugins.filter { $0.detail.contains("AI extension") }.count
        let disabled = plugins.filter { $0.status == "no" }.count
        let users = Set(plugins.compactMap { item in
            ["User", "User Name", "User Id"].lazy.compactMap { label in item.fields.first { $0.label == label }?.value }.first { !$0.isEmpty }
        }).count
        return "\(plugins.count) (\(ai) AI, \(disabled) disabled, \(users) user\(users == 1 ? "" : "s"))"
    }

    /// The Skills and Plugins status chips, as the TUI filters them
    /// (inventory_state.filtered_skills / filtered_plugins): exact matches on
    /// the row's own state, never a word that happens to be in its detail.
    /// `eligible` is the skill's eligibility flag, which leads its detail.
    static func statusFilterMatches(_ item: InventoryItem, filter: String) -> Bool {
        switch (item.category, filter) {
        case (.skills, "eligible"): return item.detail == "eligible" || item.detail.hasPrefix("eligible · ")
        case (.skills, "warning"): return item.verdict == "warning"
        case (.skills, "blocked"), (.plugins, "blocked"): return item.verdict == "blocked"
        case (.plugins, "loaded"): return item.status == "loaded"
        case (.plugins, "disabled"): return item.status == "disabled"
        default: return true
        }
    }

    /// The categories a fast scan covers (inventory_state.FAST_SCAN_CATEGORIES).
    static let fastScanCategories = ["skills", "plugins", "mcp"]

    /// `aibom scan` argv for the Inventory panel (inventory_state.load_args,
    /// app._inventory_scan_args): IDE-only when no connector is active, the
    /// fast scope when chosen, otherwise every category.
    static func scanArguments(hasActiveConnector: Bool, fast: Bool) -> [String] {
        var arguments = ["aibom", "scan", "--json"]
        if !hasActiveConnector {
            arguments += ["--only", "ide_plugins"]
        } else if fast {
            arguments += ["--only", fastScanCategories.joined(separator: ",")]
        }
        return arguments
    }

    /// One connector's Summary rows in the TUI's order
    /// (inventory_state.summary_table_rows): where the snapshot came from, the
    /// category counts with their roll-ups, and the policy-verdict and
    /// scan-coverage lines. Rows without a value are left out.
    static func summaryRows(_ document: [String: Any]) -> [InventoryField] {
        let summary = document["summary"] as? [String: Any] ?? [:]
        func mapping(_ key: String) -> [String: Any] { summary[key] as? [String: Any] ?? [:] }
        func value(_ map: [String: Any], _ key: String) -> String {
            guard let raw = map[key], !(raw is NSNull) else { return "0" }
            if let text = raw as? String { return text }
            if let number = raw as? NSNumber { return number.stringValue }
            return "0"
        }
        func scalar(_ key: String) -> String {
            guard let raw = summary[key], !(raw is NSNull) else { return "0" }
            if let text = raw as? String { return text }
            if let number = raw as? NSNumber { return number.stringValue }
            return "0"
        }
        func verdicts(_ map: [String: Any]) -> String {
            ["blocked", "rejected", "allowed", "warning", "clean", "unscanned", "discovery-only"].compactMap { key in
                let count = value(map, key)
                return ["", "0"].contains(count) ? nil : "\(count) \(key)"
            }.joined(separator: "  ")
        }
        func coverage(_ map: [String: Any]) -> String {
            guard !map.isEmpty else { return "" }
            let scanned = value(map, "scanned"), unscanned = value(map, "unscanned"), findings = value(map, "total_findings")
            if scanned == "0", unscanned == "0", findings == "0" { return "" }
            return "\(scanned) scanned  \(unscanned) unscanned  \(findings) findings"
        }
        let connector = text(document, "connector", "claw_mode")
        let friendly = friendlyConnectorName(connector)
        let source = connector.isEmpty || friendly.lowercased() == connector.lowercased() ? friendly : "\(friendly) (\(connector))"
        let skills = mapping("skills"), plugins = mapping("plugins")
        let skillCount = value(skills, "count"), eligible = value(skills, "eligible")
        let pluginCount = value(plugins, "count"), loaded = value(plugins, "loaded"), disabled = value(plugins, "disabled")
        let rules = value(mapping("rules"), "count")
        var rows: [(String, String)] = [
            ("AIBOM version", text(document, "version")),
            ("Generated", text(document, "generated_at")),
            ("Source", source),
            ("Home", text(document, "connector_home", "claw_home")),
            ("Config", (document["connector_config_files"] as? [String])?.first ?? text(document, "openclaw_config")),
            ("Total items", scalar("total_items")),
            ("Skills", eligible == "0" ? skillCount : "\(skillCount) (\(eligible) eligible)"),
            ("Plugins", loaded != "0" || disabled != "0" ? "\(pluginCount) (\(loaded) loaded, \(disabled) disabled)" : pluginCount),
            ("MCPs", value(mapping("mcp"), "count")),
            ("Agents", value(mapping("agents"), "count")),
            ("Rules", rules == "0" ? "0" : "\(rules) (list them with: defenseclaw aibom scan)"),
            ("Tools", value(mapping("tools"), "count")),
            ("Models", value(mapping("model_providers"), "count")),
            ("Memory", value(mapping("memory"), "count")),
        ]
        let errors = scalar("errors"), limitations = scalar("limitations")
        if errors != "0" { rows.append(("Errors", errors)) }
        if limitations != "0" { rows.append(("Unsupported capabilities", "\(limitations) (informational)")) }
        rows.append(("Skill policy verdicts", verdicts(mapping("policy_skills"))))
        rows.append(("Plugin policy verdicts", verdicts(mapping("policy_plugins"))))
        rows.append(("Skill scan coverage", coverage(mapping("scan_skills"))))
        rows.append(("Plugin scan coverage", coverage(mapping("scan_plugins"))))
        return rows.filter { !$0.1.isEmpty }.map { InventoryField(label: $0.0, value: $0.1) }
    }

    /// Agent identity rows of `agent identities --json`
    /// (inventory_state.InventoryAgent.from_identity).
    ///
    /// Since runtime 1.0.13 the gateway returns one row per agent and claimed
    /// config root. The row key is `(agent_id, claimed_root_key(install_hint))`,
    /// as the CLI's pager de-dupes (gateway.OrchestratorClient
    /// .agent_identities_all) and the TUI keys its cursor
    /// (inventory_state._row_key): a hint spelled another way is still the
    /// same row, and two claimed roots of one agent are two rows.
    static func agentRows(_ output: String) -> (items: [InventoryItem], partial: Bool, note: String)? {
        guard let object = InventoryOutputParser.firstJSONObject(in: output),
              let rows = object["identities"] as? [[String: Any]] else { return nil }
        var seen = Set<String>()
        let items = rows.prefix(1000).compactMap { row -> InventoryItem? in
            let id = text(row, "agent_id")
            guard !id.isEmpty else { return nil }
            let installFP = text(row, "install_fp")
            let installHint = text(row, "install_hint")
            guard seen.insert(id + "\u{1f}" + claimedRootKey(installHint)).inserted else { return nil }
            // A claimed root leads its cell: the shared default root would hide
            // the only part that tells two rows apart. The inspector shows both.
            let workspace = installHint.isEmpty ? installFP : "(agent claims \(installHint))"
            return InventoryItem(category: .agents, name: id, version: "",
                // The path is part of InventoryItem.id, so it carries the row key.
                path: workspace.isEmpty ? "agent identity" : workspace,
                detail: text(row, "user", "user_name", "user_id"), connector: text(row, "connector"), status: "observed",
                fields: agentFields(row, installFP: installFP, installHint: installHint))
        }
        // A cursor is authoritative even without a total. A repeated claimed
        // root can reduce the displayed count without implying another page.
        let total = count(object["total"])
        let partial = !text(object, "next_cursor").isEmpty || rows.count > 1000 || total > rows.count
        let size = total > items.count ? "\(items.count) of \(total)" : "\(items.count)"
        let note = partial ? "Showing \(size) agent identities. + means more identities are available." : ""
        return (items, partial, note)
    }

    /// The identity detail in the TUI's order (inventory_state detail view):
    /// who, then "Config root" / "Claimed root" when set, the seen times and
    /// counts, and "Dropped roots" only when the gateway dropped some.
    private static func agentFields(_ row: [String: Any], installFP: String, installHint: String) -> [InventoryField] {
        var fields = projectedFields(row, keys: ["agent_id", "connector", "user", "user_name", "user_id"])
        if !installFP.isEmpty { fields.append(InventoryField(label: "Config root", value: installFP)) }
        if !installHint.isEmpty { fields.append(InventoryField(label: "Claimed root", value: installHint)) }
        fields += projectedFields(row, keys: ["first_seen", "last_seen", "sessions_seen"])
        fields.append(InventoryField(label: "Sub-agents", value: String(count(row["subagents_seen"]))))
        let dropped = count(row["dropped_roots"])
        if dropped > 0 { fields.append(InventoryField(label: "Dropped roots", value: String(dropped))) }
        return fields
    }

    /// inventory_state._safe_int: a count that is not a whole number reads 0.
    private static func count(_ value: Any?) -> Int {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return max(0, number.intValue) }
        if let text = value as? String, let parsed = Int(text.trimmingCharacters(in: .whitespaces)) { return max(0, parsed) }
        return 0
    }

    /// The gateway's row key for a claimed config root
    /// (gateway.claimed_root_key, Go agentidentity.NormalizeInstallFP): "/"
    /// separators, cleaned, no trailing separator, and case-folded for a
    /// Windows drive or UNC path.
    static func claimedRootKey(_ hint: String) -> String {
        let hint = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hint.isEmpty else { return "" }
        let scalars = Array(hint.unicodeScalars)
        let drive = scalars.count >= 2 && scalars[1] == ":" && scalars[0].isASCII
            && CharacterSet.letters.contains(scalars[0])
        let windows = hint.contains("\\") || drive
        var path = hint.replacingOccurrences(of: "\\", with: "/")
        let unc = path.hasPrefix("//")
        path = posixNormpath(path)
        if unc, !path.hasPrefix("//") { path = "/" + path }
        return windows || unc ? goLower(path) : path
    }

    /// Python `posixpath.normpath`: collapse separators and dot segments, keep
    /// exactly two leading slashes, drop a trailing one.
    private static func posixNormpath(_ path: String) -> String {
        guard !path.isEmpty else { return "." }
        let leading = path.prefix(while: { $0 == "/" }).count
        let initial = leading == 2 ? 2 : min(leading, 1)
        var components: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) where part != "." {
            if part != ".." || (initial == 0 && components.isEmpty) || components.last == ".." {
                components.append(part)
            } else if !components.isEmpty {
                components.removeLast()
            }
        }
        let joined = String(repeating: "/", count: initial) + components.joined(separator: "/")
        return joined.isEmpty ? "." : joined
    }

    /// Go `strings.ToLower`: the simple lowercase of each character (U+0130
    /// becomes "i", not "i" plus a combining dot).
    private static func goLower(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "\u{130}" {
                result.append("i")
            } else {
                result.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars)
            }
        }
        return String(result)
    }

    private static func text(_ row: [String: Any], _ keys: String...) -> String {
        keys.compactMap { row[$0] as? String }.first(where: { !$0.isEmpty }) ?? ""
    }

    private static func projectedFields(_ row: [String: Any], keys: [String]) -> [InventoryField] {
        keys.compactMap { key in
            guard let value = row[key], !(value is NSNull), value is String || value is NSNumber else { return nil }
            return InventoryField(label: key.replacingOccurrences(of: "_", with: " ").capitalized,
                                  value: String(describing: value))
        }
    }
}
