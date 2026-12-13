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

enum RegistryStore {
    struct Limits: Sendable {
        var maximumIndexBytes: Int
        var maximumEntriesPerIndex: Int
        var maximumAggregateIndexBytes: Int
        var maximumAggregateEntries: Int
        var maximumJSONNestingDepth: Int

        static let production = Limits(
            maximumIndexBytes: 4 * 1024 * 1024,
            maximumEntriesPerIndex: 10_000,
            maximumAggregateIndexBytes: 16 * 1024 * 1024,
            maximumAggregateEntries: 25_000,
            maximumJSONNestingDepth: 64
        )
    }

    static func load(config: DefenseClawConfig, dataDirectory: URL) -> RegistrySnapshot {
        load(
            sources: config.registrySources,
            dataDirectory: dataDirectory
        )
    }

    static func load(
        sources: [DefenseClawConfig.RegistrySourceConfig],
        dataDirectory: URL,
        limits: Limits = .production
    ) -> RegistrySnapshot {
        var loadedSources: [RegistrySource] = []
        var loadedEntries: [RegistryEntry] = []
        var aggregateIndexBytes = 0

        for sourceConfig in sources.sorted(by: { $0.id.localizedStandardCompare($1.id) == .orderedAscending }) {
            var source = RegistrySource(
                id: sourceConfig.id,
                kind: sourceConfig.kind,
                content: sourceConfig.content,
                url: sourceConfig.url,
                authEnv: sourceConfig.authEnv,
                enabled: sourceConfig.enabled,
                lastSync: sourceConfig.lastSync,
                lastStatus: sourceConfig.lastStatus
            )

            do {
                let cacheURL = try indexURL(dataDirectory: dataDirectory, sourceID: source.id)
                if FileManager.default.fileExists(atPath: cacheURL.path) {
                    let data = try readIndexData(at: cacheURL, maximumBytes: limits.maximumIndexBytes)
                    guard data.count <= limits.maximumAggregateIndexBytes,
                          aggregateIndexBytes <= limits.maximumAggregateIndexBytes - data.count
                    else {
                        throw RegistryStoreError.aggregateLimitExceeded(
                            kind: "index bytes",
                            maximum: limits.maximumAggregateIndexBytes
                        )
                    }
                    let index = try decodeIndex(data: data, sourceID: source.id, limits: limits)
                    guard index.entries.count <= limits.maximumAggregateEntries,
                          loadedEntries.count <= limits.maximumAggregateEntries - index.entries.count
                    else {
                        throw RegistryStoreError.aggregateLimitExceeded(
                            kind: "entries",
                            maximum: limits.maximumAggregateEntries
                        )
                    }
                    aggregateIndexBytes += data.count
                    source.fetchedAt = index.fetchedAt
                    source.publisher = index.publisher
                    source.entryCount = index.entryCount
                    source.cleanCount = index.cleanCount
                    source.warningCount = index.warningCount
                    source.blockedCount = index.blockedCount
                    source.errorCount = index.errorCount
                    source.rejectedCount = index.rejectedCount
                    loadedEntries.append(contentsOf: index.entries)
                }
            } catch {
                source.indexError = error.localizedDescription
            }

            loadedSources.append(source)
        }

        loadedEntries.sort {
            ($0.sourceID, $0.type, $0.name) < ($1.sourceID, $1.type, $1.name)
        }
        return RegistrySnapshot(sources: loadedSources, entries: loadedEntries)
    }

    static func indexURL(dataDirectory: URL, sourceID: String) throws -> URL {
        guard isSafeSourceID(sourceID) else {
            throw RegistryStoreError.unsafeSourceID(sourceID)
        }
        return dataDirectory
            .appendingPathComponent("registries", isDirectory: true)
            .appendingPathComponent(sourceID, isDirectory: true)
            .appendingPathComponent("index.json", isDirectory: false)
    }

    static func isSafeSourceID(_ sourceID: String) -> Bool {
        !sourceID.isEmpty && !sourceID.contains { "/\\.".contains($0) }
    }

    static func decodeIndex(data: Data, sourceID: String) throws -> RegistryIndex {
        try decodeIndex(data: data, sourceID: sourceID, limits: .production)
    }

    static func decodeIndex(data: Data, sourceID: String, limits: Limits) throws -> RegistryIndex {
        guard data.count <= limits.maximumIndexBytes else {
            throw RegistryStoreError.indexTooLarge(
                actual: data.count,
                maximum: limits.maximumIndexBytes
            )
        }
        try validateJSONNesting(data, maximumDepth: limits.maximumJSONNestingDepth)

        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw RegistryStoreError.invalidJSON(error.localizedDescription)
        }
        guard let document = raw as? [String: Any] else {
            throw RegistryStoreError.invalidDocument
        }

        let rawRows = document["verdicts"] as? [Any] ?? []
        guard rawRows.count <= limits.maximumEntriesPerIndex else {
            throw RegistryStoreError.tooManyEntries(
                actual: rawRows.count,
                maximum: limits.maximumEntriesPerIndex
            )
        }

        let rows = (document["verdicts"] as? [[String: Any]] ?? []).map { row in
            let rejected = boolean(row["rejected"])
            let rawStatus = string(row["status"])
            return RegistryEntry(
                sourceID: sourceID,
                type: string(row["type"]),
                name: string(row["name"]),
                // An older reject stored "blocked"; it reads as "rejected"
                // (registry_cache._entry_status).
                status: rawStatus == "blocked" && rejected ? "rejected" : rawStatus,
                severity: string(row["severity"]),
                findings: integer(row["findings"]),
                approved: boolean(row["approved"]),
                rejected: rejected,
                transport: string(row["transport"]),
                command: string(row["command"]),
                arguments: (row["args"] as? [Any] ?? []).map(string),
                url: string(row["url"]),
                sourceURL: string(row["source_url"]),
                error: RegistryPresentation.safeErrorDetail(string(row["error"]))
            )
        }

        let blockedRows = rows.filter { $0.status == "blocked" }.count
        return RegistryIndex(
            schemaVersion: integer(document["schema_version"], defaultValue: 1),
            fetchedAt: string(document["fetched_at"]),
            publisher: string(document["publisher"]),
            entryCount: integer(document["entry_count"], defaultValue: rows.count),
            cleanCount: integer(document["clean_count"], defaultValue: rows.filter { $0.status == "clean" }.count),
            warningCount: integer(document["warning_count"], defaultValue: rows.filter { $0.status == "warning" }.count),
            // An index written before `rejected_count` counted rejected entries
            // as blocked; recount from the rows (registry_cache.load_registry_index).
            blockedCount: document["rejected_count"] == nil
                ? blockedRows
                : integer(document["blocked_count"], defaultValue: blockedRows),
            errorCount: integer(document["error_count"], defaultValue: rows.filter { $0.status == "error" }.count),
            rejectedCount: rows.filter { $0.status == "rejected" }.count,
            entries: rows
        )
    }

    private static func readIndexData(at url: URL, maximumBytes: Int) throws -> Data {
        if let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           fileSize > maximumBytes {
            throw RegistryStoreError.indexTooLarge(actual: fileSize, maximum: maximumBytes)
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else {
            throw RegistryStoreError.indexTooLarge(actual: data.count, maximum: maximumBytes)
        }
        return data
    }

    private static func validateJSONNesting(_ data: Data, maximumDepth: Int) throws {
        var depth = 0
        var inString = false
        var escaped = false

        for byte in data {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == 0x5C {
                    escaped = true
                } else if byte == 0x22 {
                    inString = false
                }
                continue
            }

            switch byte {
            case 0x22:
                inString = true
            case 0x5B, 0x7B:
                depth += 1
                guard depth <= maximumDepth else {
                    throw RegistryStoreError.nestingTooDeep(maximum: maximumDepth)
                }
            case 0x5D, 0x7D:
                depth = max(0, depth - 1)
            default:
                break
            }
        }
    }

    private static func string(_ value: Any?) -> String {
        guard let value else { return "" }
        if let string = value as? String { return string }
        return String(describing: value)
    }

    private static func integer(_ value: Any?, defaultValue: Int = 0) -> Int {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String, let parsed = Int(value) { return parsed }
        return defaultValue
    }

    private static func boolean(_ value: Any?) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? String {
            return ["1", "true", "yes", "on"].contains(value.lowercased())
        }
        return false
    }
}

struct RegistryIndex: Sendable {
    var schemaVersion: Int
    var fetchedAt: String
    var publisher: String
    var entryCount: Int
    var cleanCount: Int
    var warningCount: Int
    var blockedCount: Int
    var errorCount: Int
    var rejectedCount: Int = 0
    var entries: [RegistryEntry]
}

enum RegistryStoreError: LocalizedError {
    case unsafeSourceID(String)
    case indexTooLarge(actual: Int, maximum: Int)
    case tooManyEntries(actual: Int, maximum: Int)
    case nestingTooDeep(maximum: Int)
    case aggregateLimitExceeded(kind: String, maximum: Int)
    case invalidJSON(String)
    case invalidDocument

    var errorDescription: String? {
        switch self {
        case .unsafeSourceID(let sourceID):
            "Unsafe registry source ID: \(sourceID)"
        case .indexTooLarge(let actual, let maximum):
            "Registry index is too large (\(actual) bytes; maximum \(maximum))."
        case .tooManyEntries(let actual, let maximum):
            "Registry index has too many entries (\(actual); maximum \(maximum))."
        case .nestingTooDeep(let maximum):
            "Registry index JSON nesting exceeds the maximum depth of \(maximum)."
        case .aggregateLimitExceeded(let kind, let maximum):
            "Registry cache exceeds the aggregate \(kind) limit of \(maximum)."
        case .invalidJSON(let detail):
            "Invalid registry index JSON: \(detail)"
        case .invalidDocument:
            "Registry index must contain a JSON object."
        }
    }
}

/// A Skills or MCPs row asked to be shown in Registries: the TUI's `R`
/// (catalog_state.RegistryFocus, RegistriesPanelModel.focus_entry).
struct RegistryEntryFocus: Equatable, Sendable {
    var type: String
    var name: String

    /// app._REGISTRY_FOCUS_FOUND / _REGISTRY_FOCUS_MISSING.
    func statusMessage(found: Bool) -> String {
        found ? "Showing registry entry \(name)."
              : "\(name) is not from a registry source. Showing all registry entries."
    }
}

/// The Registries panel's words: labels, confirmation text and result lines
/// (tui/panels/registries.py).
enum RegistryPresentation {
    /// SYNC_CONSEQUENCE / SYNC_ALL_CONSEQUENCE.
    static let syncConsequence = "Fetches the source, scans each entry and promotes clean or approved entries into policy. "
        + "A remote MCP scan connects to the server and runs the MCP scanner, so it can take up to a minute."
    static let syncAllConsequence = "Fetches every enabled source, scans each entry and promotes clean or approved entries into policy. "
        + "A remote MCP scan connects to the server and runs the MCP scanner, so it can take up to a minute per remote MCP entry."

    /// approve_entry_intent.
    static func approveConsequence(name: String) -> String {
        "Approved entries are promoted even without a clean scan and stay approved across syncs; "
            + "\(name) is promoted into policy now."
    }

    /// reject_entry_intent.
    static func rejectConsequence(name: String) -> String {
        "Rejected entries are never promoted; any policy rule this source gave \(name) is cleared now."
    }

    /// remove_source_intent.
    static func removeConsequence(sourceID: String) -> String {
        "Removes source \(sourceID) from config, drops the policy rules it promoted "
            + "and deletes its cached entries. Add and sync it again to bring them back."
    }

    /// require_type_intent: what toggling `asset_policy.<type>.registry_required`
    /// does. The requirement only refuses anything while asset policy is on in
    /// action mode, so the text says when nothing is blocked yet.
    static func requireConsequence(
        assetType: String,
        currentlyRequired: Bool,
        policyEnabled: Bool,
        policyMode: String,
        connectorCount: Int
    ) -> String {
        let mode = policyMode.trimmingCharacters(in: .whitespacesAndNewlines)
        let enforcing = policyEnabled && mode.lowercased() == "action"
        let scope = connectorCount > 1 ? " Applies to every active connector (\(connectorCount))." : ""
        if currentlyRequired {
            return "Making registry approval optional for \(assetType) assets.\(scope)"
        }
        if enforcing {
            return "Requiring registry approval: any \(assetType) not approved in a registry will be refused.\(scope)"
        }
        let noun = assetType == "mcp" ? "an MCP server" : "a \(assetType)"
        let state = policyEnabled
            ? "Asset policy mode is \(mode.isEmpty ? "observe" : mode): nothing is blocked yet, and"
            : "Asset policy is off: nothing is blocked yet, and"
        return "Requiring registry approval for \(assetType) assets.\(scope) \(state) \(noun) not in a registry is still added. "
            + "Turn enforcement on with: defenseclaw registry require --type \(assetType) --enabled --enforce"
    }

    /// RegistriesPanelModel._registry_required: whether every active
    /// connector effectively requires registry approval for the type
    /// (config.AssetPolicyConfig.effective_asset_type_policy: a connector's
    /// own `registry_required` overrides the global one). A mixed roster reads
    /// false, so the next toggle enables it everywhere.
    static func registryRequired(raw: YAMLNode, assetType: String, connectors: [String]) -> Bool {
        let global = raw["asset_policy.\(assetType).registry_required"]?.bool ?? false
        let active = connectors.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !active.isEmpty else { return global }
        let overrides = raw["asset_policy.connectors"]?.mapping ?? [:]
        return active.allSatisfy { connector in
            let wanted = connectorKey(connector)
            let entry = overrides[connector] ?? overrides.first { connectorKey($0.key) == wanted }?.value
            return entry?["\(assetType).registry_required"]?.bool ?? global
        }
    }

    /// RegistriesPanelModel._asset_policy_state: asset policy on/off and its
    /// global mode (config.AssetPolicyConfig.effective_mode("")).
    static func assetPolicyState(raw: YAMLNode) -> (enabled: Bool, mode: String) {
        let mode = raw["asset_policy.mode"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (raw["asset_policy.enabled"]?.bool ?? false, mode.isEmpty ? "observe" : mode)
    }

    private static func connectorKey(_ connector: String) -> String {
        let name = connector.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch name {
        case "open-hands", "open_hands": return "openhands"
        case "claude-code", "claude_code": return "claudecode"
        default: return name
        }
    }

    /// entry_severity_label: the word `mcp list` uses — CLEAN, not INFO, for
    /// a clean entry without findings.
    static func severityLabel(_ entry: RegistryEntry) -> String {
        let severity = entry.severity.trimmingCharacters(in: .whitespacesAndNewlines)
        if entry.findings == 0, ["", "INFO", "NONE", "CLEAN"].contains(severity.uppercased()) {
            return entry.status == "clean" ? "CLEAN" : "-"
        }
        return severity.isEmpty ? "-" : severity
    }

    /// entry_status_label: say what a pending entry waits on.
    static func statusLabel(_ status: String) -> String {
        if status == "pending" { return "pending (no scan verdict yet; sync the source to scan it)" }
        return status.isEmpty ? "-" : status
    }

    /// The entry detail's Error value (entry_detail_info,
    /// cmd_registry._safe_error_detail): whitespace collapsed and control
    /// characters written as \xNN, so a stored scan failure cannot break the
    /// layout or smuggle terminal controls into a copy.
    static func safeErrorDetail(_ raw: String) -> String {
        var words: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            // Python's str.split() also splits on the C0 separators FS..US.
            if scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value) {
                if !current.isEmpty { words.append(String(current)); current = String.UnicodeScalarView() }
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { words.append(String(current)) }
        var result = ""
        for scalar in words.joined(separator: " ").unicodeScalars {
            if scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) {
                result += String(format: "\\x%02x", scalar.value)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// registry_result_summary: one readable line for a registry command's
    /// `--json` result, or "" when the output is not a registry result. The
    /// output also holds stderr, so the gateway restart outcome is appended.
    static func resultSummary(_ output: String) -> String {
        guard let found = firstJSONDocument(in: output) else { return "" }
        let text = dataSummary(found.value)
        guard !text.isEmpty else { return "" }
        if found.rest.contains("gateway restart failed") {
            return "\(text) · gateway restart failed; run: defenseclaw-gateway restart"
        }
        if found.rest.contains("defenseclaw-gateway: restarting") { return "\(text) · gateway restarted" }
        return text
    }

    private static func dataSummary(_ data: Any) -> String {
        if let reports = data as? [Any] {
            if reports.isEmpty { return "nothing to sync" }
            return reports.compactMap { $0 as? [String: Any] }.filter { $0["source_id"] != nil }
                .map(syncReportSummary).joined(separator: "; ")
        }
        guard let object = data as? [String: Any] else { return "" }
        let action = text(object["action"])
        if let verdict = object["verdict"] as? [String: Any] {
            let done = ["approve": "approved", "reject": "rejected"][action] ?? action
            var line = "\(text(verdict["type"])):\(text(verdict["name"])) \(done)".trimmingCharacters(in: .whitespaces)
            if object["promoted_skills"] != nil || object["promoted_mcps"] != nil {
                line += " · policy now has \(promotedWords(object["promoted_skills"], object["promoted_mcps"])) from this source"
            }
            let warning = text(object["warning"])
            if !warning.isEmpty {
                line += " · \(warning)"
            } else if text(verdict["status"]) == "pending" {
                line += " · status pending until the next sync scans it"
            }
            return line
        }
        if action == "remove", !text(object["source_id"]).isEmpty {
            return "removed source \(text(object["source_id"]))"
        }
        if let required = object["registry_required"] as? Bool, !text(object["asset_type"]).isEmpty {
            var line = "registry approval now \(required ? "required" : "optional") for \(text(object["asset_type"])) assets"
            if required, (object["enforcing"] as? Bool) == false {
                // Nothing is refused while asset policy is off or observing.
                if (object["asset_policy_enabled"] as? Bool) == false {
                    line += " · not enforced: asset policy is off"
                } else {
                    let mode = text(object["asset_policy_mode"])
                    line += " · not enforced: asset policy mode is \(mode.isEmpty ? "observe" : mode)"
                }
            }
            return line
        }
        return ""
    }

    private static func syncReportSummary(_ report: [String: Any]) -> String {
        var line = "\(text(report["source_id"])): fetched \(int(report["fetched"])), scanned \(int(report["scanned"])), "
            + "promoted \(promotedWords(report["promoted_skills"], report["promoted_mcps"])), blocked \(int(report["blocked"]))"
        let errors = (report["errors"] as? [Any] ?? []).map(text)
        if let first = errors.first {
            line += " · \(errors.count) error\(errors.count == 1 ? "" : "s"): \(safeErrorDetail(first))"
        }
        return line
    }

    private static func promotedWords(_ skills: Any?, _ mcps: Any?) -> String {
        var parts: [String] = []
        for (count, noun) in [(int(skills), "skill"), (int(mcps), "MCP")] where count != 0 {
            parts.append("\(count) \(noun)\(count == 1 ? "" : "s")")
        }
        return parts.isEmpty ? "0" : parts.joined(separator: ", ")
    }

    private static func text(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }

    private static func int(_ value: Any?) -> Int {
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) ?? 0 }
        return 0
    }

    /// The first JSON document in mixed command output and the text around
    /// it (registries._json_document): a line that starts with `{` or `[`
    /// opens a candidate, which must parse on its own.
    private static func firstJSONDocument(in output: String) -> (value: Any, rest: String)? {
        let bytes = Array(output.utf8)
        guard bytes.count <= 4 * 1_024 * 1_024 else { return nil }
        var lineStart = 0
        var candidates = 0
        while lineStart < bytes.count, candidates < 64 {
            var first = lineStart
            while first < bytes.count, bytes[first] == 0x20 || bytes[first] == 0x09 { first += 1 }
            if first < bytes.count, bytes[first] == 0x7B || bytes[first] == 0x5B {
                candidates += 1
                if let end = documentEnd(bytes, from: first),
                   let value = try? JSONSerialization.jsonObject(with: Data(bytes[first...end])) {
                    let rest = String(decoding: bytes[..<first], as: UTF8.self)
                        + String(decoding: bytes[(end + 1)...], as: UTF8.self)
                    return (value, rest)
                }
            }
            guard let newline = bytes[lineStart...].firstIndex(of: 0x0A) else { break }
            lineStart = newline + 1
        }
        return nil
    }

    /// Index of the bracket that closes the document opened at `start`.
    private static func documentEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        var depth = 0
        var inString = false
        var escaped = false
        for index in start..<bytes.count {
            let byte = bytes[index]
            if inString {
                if escaped { escaped = false } else if byte == 0x5C { escaped = true } else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x5B, 0x7B: depth += 1
            case 0x5D, 0x7D:
                depth -= 1
                if depth == 0 { return index }
                if depth < 0 { return nil }
            default: break
            }
        }
        return nil
    }
}

enum RegistryCLIArguments {
    /// Entry names and types come from a fetched registry index. They reach
    /// argv as plain positionals (`registry approve SOURCE NAME --type T`), so
    /// an entry is actionable only when its source id is cache-safe, its type
    /// is one the CLI takes (cmd_registry approve/reject: skill or mcp) and
    /// its name cannot read as an option.
    static func isActionable(_ entry: RegistryEntry) -> Bool {
        RegistryStore.isSafeSourceID(entry.sourceID)
            && requirableTypes.contains(entry.type)
            && !entry.name.isEmpty
            && !entry.name.hasPrefix("-")
            && !entry.name.contains("\0")
    }

    /// `registry require --type` choices: the sync / promote pipeline is
    /// skill and MCP only (cmd_registry.require_cmd).
    static let requirableTypes = ["skill", "mcp"]

    static func sync(sourceID: String) -> [String] {
        ["registry", "sync", sourceID, "--json"]
    }

    static let syncAll = ["registry", "sync", "--all", "--json"]

    static func approve(_ entry: RegistryEntry) -> [String] {
        ["registry", "approve", entry.sourceID, entry.name, "--type", entry.type, "--json"]
    }

    static func reject(_ entry: RegistryEntry) -> [String] {
        ["registry", "reject", entry.sourceID, entry.name, "--type", entry.type, "--json"]
    }

    static func setRequired(type: String, required: Bool) -> [String] {
        ["registry", "require", "--type", type, required ? "--enabled" : "--disabled", "--json"]
    }

    static func setSourceEnabled(sourceID: String, enabled: Bool) -> [String] {
        ["registry", "edit", sourceID, enabled ? "--enabled" : "--disabled", "--non-interactive", "--json"]
    }

    static func remove(sourceID: String) -> [String] {
        ["registry", "remove", sourceID, "--non-interactive", "--json"]
    }

    static func add(
        sourceID: String,
        kind: String,
        content: String,
        url: String,
        authEnv: String,
        enabled: Bool
    ) -> [String] {
        var arguments = [
            "registry", "add", sourceID,
            "--kind", kind,
            "--content", content,
        ]
        if !url.isEmpty { arguments += ["--url", url] }
        if !authEnv.isEmpty { arguments += ["--auth-env", authEnv] }
        arguments += [enabled ? "--enabled" : "--disabled", "--non-interactive", "--json"]
        return arguments
    }
}
