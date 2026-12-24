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

// Read-only access to ~/.defenseclaw/audit.db via the SDK's SQLite3 module.
// The gateway owns all writes; this store never opens the DB writable.
// Schema-tolerant: missing tables/columns degrade features, never crash.

import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

actor AuditStore {
    private struct FileIdentity: Equatable {
        let device: UInt64
        let inode: UInt64
    }

    private struct DatabaseFamilyIdentity: Equatable {
        let database: FileIdentity
        let wal: FileIdentity?
        let sharedMemory: FileIdentity?
    }

    private var suspendedForUpgrade = false

    func setSuspendedForUpgrade(_ suspended: Bool) {
        suspendedForUpgrade = suspended
        close()
    }

    /// Size and modification time of the database file.
    private struct FileSnapshot: Equatable {
        let size: UInt64
        let modified: Date
    }

    private var db: OpaquePointer?
    private var openedIdentity: DatabaseFamilyIdentity?
    /// Set while the handle is an immutable one (see `needsImmutableOpen`).
    /// Such a handle does not notice a writer that came and went between two
    /// reads, so any change to the file reopens it.
    private var immutableSnapshot: FileSnapshot?
    private var lastQuerySucceeded = false
    private let path: String

    init(url: URL) {
        self.path = url.path
    }

    var isAvailable: Bool {
        ensureOpen()
        return db != nil
    }

    /// Release the path-bound SQLite handle before AppState swaps to another
    /// installation. Actor serialization waits for any in-flight query first.
    func close() {
        if let db { sqlite3_close_v2(db) }
        self.db = nil
        openedIdentity = nil
        immutableSnapshot = nil
    }

    /// Whether the database has to be opened with `immutable=1`.
    ///
    /// The gateway keeps audit.db in WAL mode and removes the `-wal` and
    /// `-shm` sidecars on a clean stop. macOS's own libsqlite3 will not
    /// create them for a read-only connection, so every statement on a plain
    /// read-only handle fails with SQLITE_CANTOPEN while the gateway is
    /// stopped, and Alerts, Audit and the Overview counters go blank (the
    /// runtime's bundled SQLite creates the sidecars, so the TUI keeps
    /// reading). With no `-wal` there is nothing a reader could miss, so the
    /// file is read as it stands. The database is never opened read-write.
    ///
    /// `header` is the first 20 bytes of the file: bytes 18 and 19 are the
    /// write and read format versions, both 2 for WAL.
    static func needsImmutableOpen(header: Data?, walExists: Bool) -> Bool {
        guard !walExists, let header, header.count >= 20 else { return false }
        return header[header.startIndex + 18] == 2 && header[header.startIndex + 19] == 2
    }

    private func databaseHeader() -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 20)
    }

    private func databaseSnapshot() -> FileSnapshot? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber,
              let modified = attributes[.modificationDate] as? Date else { return nil }
        return FileSnapshot(size: size.uint64Value, modified: modified)
    }

    private func ensureOpen() {
        guard !suspendedForUpgrade else { return }
        let currentIdentity = databaseFamilyIdentity()
        if db != nil, currentIdentity != openedIdentity {
            close()
        }
        if db != nil, let immutableSnapshot, databaseSnapshot() != immutableSnapshot {
            close()
        }
        guard db == nil, var expectedIdentity = currentIdentity else { return }

        // A runtime recovery replaces audit.db at the same path. Capture the
        // identity on both sides of open so this actor never retains a handle
        // to the retired database family or races a replacement in progress.
        for _ in 0..<2 {
            var handle: OpaquePointer?
            let immutable = Self.needsImmutableOpen(header: databaseHeader(), walExists: expectedIdentity.wal != nil)
            let snapshot = immutable ? databaseSnapshot() : nil
            let opened = immutable
                ? sqlite3_open_v2(
                    URL(fileURLWithPath: path).absoluteString + "?mode=ro&immutable=1", &handle,
                    SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil
                )
                : sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY, nil)
            // A writer that appeared while the file was being opened shows
            // as a changed identity (its -wal) or snapshot: open again.
            if opened == SQLITE_OK,
               let afterOpenIdentity = databaseFamilyIdentity(),
               afterOpenIdentity == expectedIdentity,
               !immutable || (snapshot != nil && databaseSnapshot() == snapshot) {
                db = handle
                openedIdentity = afterOpenIdentity
                immutableSnapshot = snapshot
                sqlite3_busy_timeout(db, 500)
                Self.registerHookDecisionFunction(handle)
                return
            }
            sqlite3_close(handle)
            guard let retryIdentity = databaseFamilyIdentity(), retryIdentity != expectedIdentity else {
                return
            }
            expectedIdentity = retryIdentity
        }
    }

    private func databaseFamilyIdentity() -> DatabaseFamilyIdentity? {
        guard let database = fileIdentity(atPath: path) else { return nil }
        return DatabaseFamilyIdentity(
            database: database,
            wal: fileIdentity(atPath: path + "-wal"),
            sharedMemory: fileIdentity(atPath: path + "-shm")
        )
    }

    private func fileIdentity(atPath candidatePath: String) -> FileIdentity? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: candidatePath),
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else {
            return nil
        }
        return FileIdentity(device: device.uint64Value, inode: inode.uint64Value)
    }

    private func tableExists(_ name: String) -> Bool {
        ensureOpen()
        guard db != nil else { return false }
        let rows = query("SELECT name FROM sqlite_master WHERE type='table' AND name=?", binds: [name])
        return !rows.isEmpty
    }

    private func columnNames(in table: String) -> Set<String> {
        guard table.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil else {
            return []
        }
        return Set(query("PRAGMA table_info(\(table))").compactMap { $0["name"] as? String })
    }

    /// Runs a query, returning rows as [column: value] dictionaries.
    private func query(_ sql: String, binds: [Any] = [], maximumBytes: Int = .max) -> [[String: Any]] {
        ensureOpen()
        lastQuerySucceeded = false
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        for (i, bind) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch bind {
            case let v as String: sqlite3_bind_text(stmt, idx, v, -1, SQLITE_TRANSIENT)
            case let v as Int: sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Double: sqlite3_bind_double(stmt, idx, v)
            default: sqlite3_bind_null(stmt, idx)
            }
        }

        var rows: [[String: Any]] = []
        var retainedBytes = 0
        var attempts = 0
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                var row: [String: Any] = [:]
                for col in 0..<sqlite3_column_count(stmt) {
                    let name = String(cString: sqlite3_column_name(stmt, col))
                    switch sqlite3_column_type(stmt, col) {
                    case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(stmt, col))
                    case SQLITE_FLOAT: row[name] = sqlite3_column_double(stmt, col)
                    case SQLITE_TEXT:
                        if let text = sqlite3_column_text(stmt, col) { row[name] = String(cString: text) }
                    default: break
                    }
                }
                let rowBytes = row.values.reduce(0) { $0 + (($1 as? String)?.utf8.count ?? 8) }
                if rowBytes > maximumBytes - retainedBytes {
                    // A first row that exceeds the budget is not an empty history.
                    lastQuerySucceeded = !rows.isEmpty
                    break
                }
                retainedBytes += rowBytes
                rows.append(row)
            } else if rc == SQLITE_BUSY && attempts < 5 {
                attempts += 1
                usleep(50_000)
                continue
            } else {
                lastQuerySucceeded = rc == SQLITE_DONE
                break
            }
        }
        return rows
    }

    /// `legacySeverity` keeps the pre-1.x rule (ERROR is never alert-counted)
    /// for the legacy alert queue; every other reader uses the 1.0.x bucket.
    private func decodeAuditEvent(_ r: [String: Any], legacySeverity: Bool = false) -> AuditEvent {
        let details = (r["details"] as? String) ?? ""
        let target = (r["target"] as? String) ?? ""
        // Connector attribution as tui/panels/audit.py::event_connector: the
        // dedicated column, else the `connector=` kv in details; a row older
        // than both falls back to the "<connector>:<event>" target prefix —
        // never the actor, which is the hook name.
        let connector: String = {
            let column = ((r["connector"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !column.isEmpty { return column }
            let kv = ConnectorAttribution.fromDetails(details)
            return kv.isEmpty ? ConnectorAttribution.fromTarget(target) : kv
        }()
        let action = (r["action"] as? String) ?? ""
        let severity = r["severity"] as? String
        return AuditEvent(
            id: (r["id"] as? String) ?? String(describing: r["id"] ?? UUID().uuidString),
            timestamp: DCDates.fastParse(r["timestamp"]) ?? Date(timeIntervalSince1970: 0),
            action: action,
            // audit_events has no type column; the TUI's TYPE cell is derived
            // from the action (tui/panels/audit.py::_target_type_from_action).
            eventType: AuditPresentation.targetType(action: action),
            connector: connector,
            target: target,
            actor: (r["actor"] as? String) ?? "",
            details: details,
            structuredJSON: (r["structured_json"] as? String) ?? "",
            severity: legacySeverity ? Severity.parse(severity) : Severity.parseBucket(severity),
            runID: (r["run_id"] as? String) ?? "",
            traceID: (r["trace_id"] as? String) ?? "",
            requestID: (r["request_id"] as? String) ?? "",
            sessionID: (r["session_id"] as? String) ?? "",
            enforced: ((r["enforced"] as? Int) ?? 0) != 0,
            semanticEventID: (r["semantic_event_id"] as? String) ?? ""
        )
    }

    /// The scalar audit_events columns a list or detail row needs, limited to
    /// the ones this schema has. Never `SELECT *`: a native v8 row carries
    /// its whole record twice (payload_json, projected_record_json), far more
    /// than a table row shows.
    private func auditRowColumns(_ columns: Set<String>, alias: String = "") -> String {
        let prefix = alias.isEmpty ? "" : alias + "."
        var parts = [
            "\(prefix)id AS id", "\(prefix)timestamp AS timestamp", "\(prefix)action AS action",
            "COALESCE(\(prefix)target, '') AS target", "COALESCE(\(prefix)actor, '') AS actor",
            "substr(COALESCE(\(prefix)details, ''), 1, 4096) AS details",
            "COALESCE(\(prefix)severity, '') AS severity",
        ]
        for optional in ["run_id", "connector", "trace_id", "request_id", "session_id"] {
            parts.append(columns.contains(optional)
                ? "COALESCE(\(prefix)\(optional), '') AS \(optional)" : "'' AS \(optional)")
        }
        parts.append(columns.contains("enforced") ? "\(prefix)enforced AS enforced" : "NULL AS enforced")
        return parts.joined(separator: ", ")
    }

    /// db.py::_structured_sql / get_event — where a row's structured fields
    /// live: its own structured_json (legacy and `legacy.audit.*` rows), else
    /// the record body of a native v8 row (payload_json, else `$.body` of the
    /// projected record — hook_metrics.hook_decision_body_sql).
    private func recordBodySQL(_ columns: Set<String>, alias: String = "") -> String {
        let prefix = alias.isEmpty ? "" : alias + "."
        var sources: [String] = []
        if columns.contains("structured_json") { sources.append("NULLIF(\(prefix)structured_json, '')") }
        if columns.contains("payload_json") { sources.append("NULLIF(\(prefix)payload_json, '')") }
        if columns.contains("projected_record_json") {
            sources.append("""
                CASE WHEN json_valid(COALESCE(\(prefix)projected_record_json, ''))
                     THEN json_extract(\(prefix)projected_record_json, '$.body') END
                """)
        }
        return sources.isEmpty ? "NULL" : "COALESCE(" + sources.joined(separator: ", ") + ")"
    }

    /// db.py::_audit_event_order — newest first by the exact instant the
    /// gateway indexes, with the insert order breaking ties so pages neither
    /// skip nor repeat a row.
    private func auditOrder(_ columns: Set<String>, alias: String = "") -> String {
        // Qualified, so a select-list alias of the same name can never
        // stand in for the indexed column.
        let prefix = (alias.isEmpty ? "audit_events" : alias) + "."
        let instant = columns.contains("retention_timestamp_unix_nano")
            ? "\(prefix)retention_timestamp_unix_nano" : "\(prefix)timestamp"
        return "\(instant) DESC, \(prefix)rowid DESC"
    }

    // MARK: - Queries used by panels

    /// Newest canonical logs, bounded in SQL before decoding. Nil/locked data
    /// is distinct from an empty snapshot and must not revive a retired file.
    func canonicalHistory(limit: Int = 1000) -> CanonicalEventHistory {
        ensureOpen()
        guard db != nil else { return .unavailable }
        let columns = columnNames(in: "audit_events")
        guard lastQuerySucceeded else { return .unavailable }
        let required: Set<String> = [
            "id", "timestamp", "bucket", "event_name", "source", "signal", "severity",
            "action", "actor", "details", "connector", "payload_json", "projected_record_json",
        ]
        guard required.isSubset(of: columns) else {
            // A partly migrated v8 table is not evidence of a legacy runtime.
            return columns.contains("bucket") || columns.contains("payload_json")
                ? .unavailable : .unsupported
        }
        // Correlation columns arrived after the canonical ones; a schema
        // without them still reads (services/v8_event_history.py selects the
        // same set for the Logs detail rows).
        let optional = ["run_id", "trace_id", "request_id", "session_id", "redaction_profile", "target"]
        let metadata = (["id", "timestamp", "bucket", "event_name", "source", "severity",
                         "action", "actor", "details", "connector"]
            .map { "substr(COALESCE(\($0), ''), 1, 4096) AS \($0)" }
            + optional.map { columns.contains($0) ? "substr(COALESCE(\($0), ''), 1, 512) AS \($0)" : "'' AS \($0)" })
            .joined(separator: ", ")
        // ORDER BY names the table's own columns: the select list aliases
        // `timestamp` to a bounded substr(), and a bare `timestamp` in ORDER
        // BY means that alias, which no index orders — the whole table was
        // sorted on every pulse (hundreds of milliseconds on a large store).
        let rows = query("""
            SELECT \(metadata),
                CASE WHEN length(CAST(payload_json AS BLOB)) <= 65536
                     THEN payload_json ELSE '' END AS payload_json,
                CASE WHEN length(CAST(projected_record_json AS BLOB)) <= 65536
                     THEN projected_record_json ELSE '' END AS projected_record_json,
                CASE WHEN length(CAST(payload_json AS BLOB)) > 65536 THEN 1 ELSE 0 END AS omitted
            FROM audit_events
            WHERE signal = 'logs' AND bucket IS NOT NULL AND bucket <> ''
            ORDER BY audit_events.timestamp DESC, audit_events.rowid DESC LIMIT ?
            """, binds: [max(1, min(limit, 1000))], maximumBytes: 4 * 1024 * 1024)
        guard lastQuerySucceeded else { return .unavailable }
        return .available(rows.map { row in
            func text(_ key: String) -> String { row[key] as? String ?? "" }
            return CanonicalEvent(
                id: text("id"), timestamp: DCDates.fastParse(row["timestamp"]), bucket: text("bucket"),
                eventName: text("event_name"), source: text("source"),
                severity: Severity.parseBucket(text("severity")), action: text("action"),
                actor: text("actor"), details: text("details"), connector: text("connector"),
                payloadJSON: text("payload_json"), projectionJSON: text("projected_record_json"),
                payloadOmitted: (row["omitted"] as? Int) == 1,
                rawSeverity: text("severity").trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
                runID: text("run_id"), traceID: text("trace_id"), requestID: text("request_id"),
                sessionID: text("session_id"), redactionProfile: text("redaction_profile"),
                target: text("target")
            )
        })
    }

    /// db.py::_ACTIONABLE_EVENT_WHERE — the rows the default Audit view
    /// shows; everything else counts as routine.
    private static let actionableEventWhere = """
        (severity IN ('CRITICAL','HIGH','ERROR')
         OR (action = 'connector-hook'
             AND (details LIKE '%severity=CRITICAL%' OR details LIKE '%severity=HIGH%')))
        """

    /// db.py::list_block_event_summaries — block / deny rows from the whole
    /// trail. A hook or guardrail block is a `connector-hook`,
    /// `hook_decision` or `guardrail-verdict` row whose decision is block;
    /// the action name alone never says so. Matching "block" anywhere in the
    /// details would list every allow row, which carries would_block=false.
    private func blockEventWhere(_ columns: Set<String>) -> String {
        var parts = [
            "(action = 'connector-hook' AND ((' ' || COALESCE(details, '')) LIKE '% action=block%' OR (' ' || COALESCE(details, '')) LIKE '% action=action_block%'))",
            "action LIKE '%block%'", "action LIKE '%deny%'", "action LIKE '%quarantine%'", "action LIKE '%reject%'",
        ]
        if columns.contains("enforced") { parts.insert("COALESCE(enforced, 0) = 1", at: 0) }
        let body = recordBodySQL(columns)
        if body != "NULL" {
            parts.append("""
                (action IN ('hook_decision', 'guardrail-verdict')
                 AND CASE WHEN json_valid(COALESCE(\(body), ''))
                          THEN LOWER(COALESCE(json_extract(\(body), '$."defenseclaw.guardrail.effective_action"'), ''))
                     END IN ('block', 'action_block'))
                """)
        }
        return "(" + parts.joined(separator: " OR ") + ")"
    }

    /// SQL pre-filter for an Audit chip. It may only err towards keeping a
    /// row: AuditPresentation.matches applies the exact
    /// tui/panels/audit.py::_matches_common_filter rule to what it returns.
    private func presetWhere(_ preset: AuditPreset, columns: Set<String>) -> String? {
        func anyLike(_ fields: [String], _ tokens: [String]) -> String {
            fields.flatMap { field in tokens.map { "\(field) LIKE '%\($0)%'" } }.joined(separator: " OR ")
        }
        switch preset {
        case .all:
            return nil
        case .emergencyStop:
            return """
                (action GLOB 'emergency-stop-*' OR action GLOB 'emergency_stop.*'
                 OR instr(details, 'EMERGENCY-STOP') > 0 OR instr(details, 'EMERGENCY_STOP') > 0)
                """
        case .actionable:
            return Self.actionableEventWhere
        case .blocks:
            return blockEventWhere(columns)
        case .risk:
            return """
                (severity IN ('CRITICAL','HIGH','ERROR')
                 OR \(blockEventWhere(columns))
                 OR (action = 'connector-hook'
                     AND (details LIKE '%severity=CRITICAL%' OR details LIKE '%severity=HIGH%'
                          OR details LIKE '%would_block=true%'))
                 OR \(anyLike(["action", "COALESCE(details, '')", "COALESCE(target, '')", "COALESCE(actor, '')"],
                              ["fail", "error", "panic", "timeout"])))
                """
        case .scans:
            return "(" + anyLike(["action"], ["scan", "finding", "analyze"]) + ")"
        case .credentials:
            return "(" + anyLike(["action", "COALESCE(details, '')", "COALESCE(target, '')", "COALESCE(actor, '')"],
                                 ["credential", "api key", "apikey", "token", "secret", "key"]) + ")"
        }
    }

    /// The action words behind each derived type
    /// (AuditPresentation.targetType).
    private static let typeActionTokens: [(type: String, tokens: [String])] = [
        ("skill", ["skill"]), ("mcp", ["mcp"]), ("plugin", ["plugin"]), ("tool", ["tool"]),
        ("scan", ["scan", "finding"]), ("credential", ["credential", "key", "token", "secret"]),
        ("alert", ["alert"]), ("config", ["config", "setup", "init"]),
    ]

    /// LIKE pattern for a literal substring: % and _ in operator-typed text
    /// are text, not wildcards.
    private static func likePattern(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }

    /// SQL for an Audit search (tui/panels/audit.py::_matches_search_query):
    /// every term must match. `type:` and `decision:` are not columns, so
    /// their SQL is a superset that AuditSearchQuery.matches narrows.
    private func searchWhere(_ query: AuditSearchQuery, columns: Set<String>) -> (sql: [String], binds: [Any]) {
        var sql: [String] = []
        var binds: [Any] = []
        func like(_ expressions: [String], _ value: String) {
            sql.append("(" + expressions.map { "\($0) LIKE ? ESCAPE '\\'" }.joined(separator: " OR ") + ")")
            binds.append(contentsOf: expressions.map { _ in Self.likePattern(value) })
        }
        let connector = columns.contains("connector") ? "COALESCE(connector, '')" : "''"
        let runID = columns.contains("run_id") ? "COALESCE(run_id, '')" : "''"
        let details = "COALESCE(details, '')"
        for term in query.freeTerms {
            like(["id", "action", "COALESCE(target, '')", "COALESCE(actor, '')", "COALESCE(severity, '')",
                  connector, details, runID], term)
        }
        for (field, value) in query.fieldTerms {
            switch field {
            case "actor": like(["COALESCE(actor, '')"], value)
            case "connector": like([connector, details], value)
            case "details": like([details], value)
            case "id": like(["id"], value)
            case "run", "run_id": like([runID], value)
            case "severity":
                // The stored word, or the decision severity a hook row
                // carries in its details (what the SEVERITY cell shows).
                sql.append("(COALESCE(severity, '') LIKE ? ESCAPE '\\' OR (action = 'connector-hook' AND \(details) LIKE ? ESCAPE '\\'))")
                binds.append(contentsOf: [Self.likePattern(value), Self.likePattern("severity=" + value)])
            case "action", "decision":
                // The action, or the decision a row records ("action:block"
                // finds a hook block whose action is connector-hook). The
                // exact check runs on the loaded rows.
                var parts: [String] = []
                if field == "action" {
                    parts.append("action LIKE ? ESCAPE '\\'")
                    binds.append(Self.likePattern(value))
                }
                if "block".contains(value) { parts.append(blockEventWhere(columns)) }
                if ["allow", "alert", "block"].contains(where: { $0.contains(value) }) {
                    parts.append("action IN ('connector-hook', 'hook_decision', 'guardrail-verdict')")
                }
                sql.append(parts.isEmpty ? "0 = 1" : "(" + parts.joined(separator: " OR ") + ")")
            case "target":
                // The row's own target, else what its record names (the
                // changed setting, the hook point, the ACP method, the judge).
                let recordBody = recordBodySQL(columns)
                if recordBody == "NULL" {
                    like(["COALESCE(target, '')"], value)
                } else {
                    sql.append("(COALESCE(target, '') LIKE ? ESCAPE '\\' OR (COALESCE(target, '') = '' AND COALESCE(\(recordBody), '') LIKE ? ESCAPE '\\'))")
                    binds.append(contentsOf: [Self.likePattern(value), Self.likePattern(value)])
                }
            case "type":
                // audit.py::_target_type_from_action: the type is derived
                // from words in the action.
                let tokens = Self.typeActionTokens.filter { $0.type.contains(value) }.flatMap(\.tokens)
                sql.append(tokens.isEmpty ? "0 = 1" : "(" + tokens.map { "action LIKE '%\($0)%'" }.joined(separator: " OR ") + ")")
            default: continue
            }
        }
        return (sql, binds)
    }

    /// One page of the audit trail for a chip and a search, newest first.
    /// List rows carry only the summary fields of their record body
    /// (db.py::_summary_structured_sql); `event(id:)` loads the whole record
    /// for the inspector.
    func auditPage(preset: AuditPreset, search: String = "", limit: Int, offset: Int = 0) -> AuditPage {
        ensureOpen()
        guard db != nil else { return AuditPage(available: false) }
        let columns = columnNames(in: "audit_events")
        guard lastQuerySucceeded else { return AuditPage(available: false) }
        guard columns.contains("id") else { return AuditPage() }
        let searchQuery = AuditSearchQuery(search)
        var conditions: [String] = []
        var binds: [Any] = []
        if let where_ = presetWhere(preset, columns: columns) { conditions.append(where_) }
        let searchSQL = searchWhere(searchQuery, columns: columns)
        conditions.append(contentsOf: searchSQL.sql)
        binds.append(contentsOf: searchSQL.binds)

        let body = recordBodySQL(columns)
        var summary = "NULL"
        if body != "NULL" {
            let pairs = AuditPresentation.summaryKeys.map { "'\($0)', json_extract(\(body), '$.\"\($0)\"')" }
            summary = "CASE WHEN json_valid(COALESCE(\(body), '')) THEN json_object(\(pairs.joined(separator: ", "))) END"
        }
        // hook_metrics.hook_semantic_event_id_sql: pairs the two rows of one
        // hook decision, so Blocks lists the decision once.
        let semantic = columns.contains("projected_record_json")
            ? """
              CASE WHEN action IN ('connector-hook', 'hook_decision', 'connector-hook-synthetic')
                        AND json_valid(COALESCE(projected_record_json, ''))
                   THEN json_extract(projected_record_json, '$.correlation.semantic_event_id') END
              """
            : "NULL"
        var sql = """
            SELECT \(auditRowColumns(columns)), \(summary) AS structured_json, \(semantic) AS semantic_event_id
            FROM audit_events
            """
        if !conditions.isEmpty { sql += " WHERE " + conditions.joined(separator: " AND ") }
        sql += " ORDER BY \(auditOrder(columns)) LIMIT ? OFFSET ?"
        binds.append(contentsOf: [max(1, min(limit, 1000)), max(0, offset)])
        let rows = query(sql, binds: binds, maximumBytes: 8 * 1024 * 1024)
        guard lastQuerySucceeded || !rows.isEmpty else { return AuditPage(available: false) }

        var events = rows.map { decodeAuditEvent($0) }.filter { event in
            let body = AuditPresentation.body(event)
            return AuditPresentation.matches(event, body: body, preset: preset) && searchQuery.matches(event, body: body)
        }
        if preset == .blocks { events = AuditPresentation.withoutDuplicateHookDecisions(events) }
        return AuditPage(events: events, available: true, fetched: rows.count)
    }

    /// db.py::count_routine_events — the rows the default view leaves out,
    /// for its "N routine hidden" line. Counted from indexes (the severity
    /// index, and only the connector-hook rows are read) rather than with
    /// the runtime's negated scan of every row. nil when the store is
    /// unreadable.
    func countRoutineEvents() -> Int? {
        ensureOpen()
        guard db != nil else { return nil }
        func count(_ sql: String) -> Int? {
            let rows = query(sql)
            guard lastQuerySucceeded else { return nil }
            return rows.first?["n"] as? Int
        }
        guard let total = count("SELECT COUNT(*) AS n FROM audit_events"),
              let severe = count("SELECT COUNT(*) AS n FROM audit_events WHERE severity IN ('CRITICAL','HIGH','ERROR')"),
              let hooks = count("""
                  SELECT COUNT(*) AS n FROM audit_events
                  WHERE action = 'connector-hook'
                    AND COALESCE(severity, '') NOT IN ('CRITICAL','HIGH','ERROR')
                    AND (details LIKE '%severity=CRITICAL%' OR details LIKE '%severity=HIGH%')
                  """)
        else { return nil }
        return max(total - severe - hooks, 0)
    }

    /// tui/panels/audit.py::_list_related_events — rows of the same run
    /// within 120 seconds of the event, nearest first, then rows of the same
    /// target. A run id is the whole gateway session, so "the newest rows of
    /// the run" would be unrelated activity from minutes later.
    func relatedEvents(for event: AuditEvent, limit: Int = 12) -> [AuditEvent] {
        ensureOpen()
        guard db != nil else { return [] }
        let columns = columnNames(in: "audit_events")
        guard columns.contains("id") else { return [] }
        var sameRun: [AuditEvent] = []
        if !event.runID.isEmpty, columns.contains("run_id"), event.timestamp.timeIntervalSince1970 > 0 {
            // Whole-second bounds as text prefixes: stored timestamps carry
            // a variable number of fractional digits, and "…38.5Z" sorts
            // before "…38Z". The exact window is applied on parsed dates.
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            let lower = formatter.string(from: event.timestamp.addingTimeInterval(-AuditPresentation.relatedWindow - 1))
            let upper = formatter.string(from: event.timestamp.addingTimeInterval(AuditPresentation.relatedWindow + 2))
            sameRun = query("""
                SELECT \(auditRowColumns(columns)) FROM audit_events
                WHERE timestamp >= ? AND timestamp < ? AND run_id = ?
                ORDER BY audit_events.timestamp DESC, audit_events.rowid DESC LIMIT 2000
                """, binds: [lower, upper, event.runID]).map { decodeAuditEvent($0) }
        }
        let target = event.storedTarget.isEmpty ? event.target : event.storedTarget
        let sameTarget = eventsByTarget(target, limit: limit, columns: columns)
        return AuditPresentation.rankRelated(event: event, sameRun: sameRun, sameTarget: sameTarget, limit: limit)
    }

    /// db.py::list_events_by_target — the newest rows naming a target (the
    /// alert inspector's "History for This Target").
    func relatedEvents(target: String, limit: Int = 20) -> [AuditEvent] {
        ensureOpen()
        guard db != nil else { return [] }
        let columns = columnNames(in: "audit_events")
        guard columns.contains("id") else { return [] }
        return eventsByTarget(target, limit: limit, columns: columns)
    }

    private func eventsByTarget(_ target: String, limit: Int, columns: Set<String>) -> [AuditEvent] {
        guard !target.isEmpty else { return [] }
        return query("""
            SELECT \(auditRowColumns(columns)) FROM audit_events
            WHERE target = ? ORDER BY \(auditOrder(columns)) LIMIT ?
            """, binds: [target, max(limit, 1)]).map { decodeAuditEvent($0) }
    }

    /// db.py::get_event — the complete record for an inspector selection.
    /// A native v8 row keeps its fields in payload_json and leaves
    /// structured_json empty; the detail view needs them, so the record body
    /// is selected as `structured_json`. A body over 256 KiB is left out
    /// rather than rendered.
    func event(id: String) -> AuditEvent? {
        ensureOpen()
        guard db != nil, !id.isEmpty else { return nil }
        let columns = columnNames(in: "audit_events")
        guard columns.contains("id") else { return nil }
        let body = recordBodySQL(columns)
        let bounded = body == "NULL" ? "''"
            : "CASE WHEN length(CAST(COALESCE(\(body), '') AS BLOB)) <= 262144 THEN COALESCE(\(body), '') ELSE '' END"
        // The list row's details are a 4 KiB preview; the inspector shows
        // the stored value (bounded so one row cannot exhaust memory).
        let selection = auditRowColumns(columns)
            .replacingOccurrences(of: "substr(COALESCE(details, ''), 1, 4096) AS details",
                                  with: "substr(COALESCE(details, ''), 1, 65536) AS details")
        return query(
            "SELECT \(selection), \(bounded) AS structured_json FROM audit_events WHERE id = ? LIMIT 1",
            binds: [id]
        ).first.map { decodeAuditEvent($0) }
    }

    func scanFindings(runID: String? = nil, target: String? = nil, limit: Int = 20) -> [ScanFindingEvent] {
        guard tableExists("scan_results") else { return [] }
        var conditions = ["raw_json IS NOT NULL", "raw_json != ''"]
        var binds: [Any] = []
        if let runID, !runID.isEmpty {
            conditions.append("run_id = ?")
            binds.append(runID)
        } else if let target, !target.isEmpty {
            conditions.append("target = ?")
            binds.append(target)
        }
        binds.append(limit)
        let rows = query(
            "SELECT * FROM scan_results WHERE \(conditions.joined(separator: " AND ")) ORDER BY timestamp DESC, rowid DESC LIMIT ?",
            binds: binds
        )
        return rows.flatMap { row -> [ScanFindingEvent] in
            guard let raw = row["raw_json"] as? String,
                  let data = raw.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let findings = object["findings"] as? [[String: Any]]
            else { return [] }
            let scanID = (row["id"] as? String) ?? UUID().uuidString
            let timestamp = DCDates.parse(row["timestamp"]) ?? .distantPast
            let scanner = (row["scanner"] as? String) ?? ""
            let scanTarget = (row["target"] as? String) ?? ""
            let eventRunID = (row["run_id"] as? String) ?? ""
            return findings.enumerated().map { index, finding in
                ScanFindingEvent(
                    id: "\(scanID)-\((finding["id"] as? String) ?? String(index))",
                    timestamp: timestamp,
                    scanner: (finding["scanner"] as? String) ?? scanner,
                    target: scanTarget,
                    title: (finding["title"] as? String) ?? "Finding \(index + 1)",
                    detail: (finding["description"] as? String) ?? "",
                    location: (finding["location"] as? String) ?? "",
                    remediation: (finding["remediation"] as? String) ?? "",
                    severity: Severity.parse(finding["severity"] as? String),
                    runID: eventRunID,
                    connector: (object["connector"] as? String) ?? ""
                )
            }
        }
    }

    /// The TUI's alert queue: db.py::list_alert_summaries(500) excludes rows
    /// hidden by the v8 acknowledgement projection and non-finding telemetry
    /// buckets before applying the bounded window. Older schemas omit those
    /// surfaces, so add each condition only when its table/columns exist.
    func alertQueueEvents(limit: Int = 500) -> [AuditEvent] {
        guard tableExists("audit_events") else { return [] }
        let columns = columnNames(in: "audit_events")
        var conditions = [
            "UPPER(severity) IN ('CRITICAL','HIGH','MEDIUM','LOW','ERROR','INFO')",
            "action NOT LIKE 'dismiss%'",
        ]
        if columns.contains("bucket"), columns.contains("event_name") {
            conditions.append("(bucket IS NULL OR (bucket = 'security.finding' AND event_name = 'finding.observed'))")
        }
        if tableExists("alert_acknowledgement_projection"),
           columnNames(in: "alert_acknowledgement_projection").contains("alert_id") {
            conditions.append("""
                NOT EXISTS (
                    SELECT 1 FROM alert_acknowledgement_projection AS projection
                    WHERE projection.alert_id = audit_events.id
                )
                """)
        }
        let rows = query("""
            SELECT \(auditRowColumns(columns))
            FROM audit_events
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY audit_events.timestamp DESC, audit_events.rowid DESC LIMIT ?
            """, binds: [max(limit, 1)])
        return rows.map { decodeAuditEvent($0, legacySeverity: true) }
            .filter { $0.severity != .info }
    }

    /// db.py::get_enforcement_counts(cfg=) — Overview ENFORCEMENT summary.
    ///
    /// The skill/MCP block and allow counts are the journal rows with the
    /// operator decisions of config.yaml `asset_policy` folded in
    /// (asset_lists.install_counts): on runtime 1.0.x `skill block` and
    /// `mcp allow` write config.yaml, not audit.db, so the actions table
    /// alone shows 0 after every operator decision. Pass `nil` (or a Secure
    /// Client snapshot) to count the journal only, as the runtime does there.
    func enforcementSummary(
        operatorLists: OperatorAssetLists? = nil
    ) -> (blockedSkills: Int, allowedSkills: Int, blockedMCPs: Int, allowedMCPs: Int, totalScans: Int, activeAlerts: Int) {
        func count(_ sql: String) -> Int {
            (query(sql).first?["n"] as? Int) ?? 0
        }
        let hasActions = tableExists("actions")
        let hasScans = tableExists("scan_results")
        let hasAudit = tableExists("audit_events")
        let skills = hasActions ? installJournalRows(targetType: "skill") : []
        let mcps = hasActions ? installJournalRows(targetType: "mcp") : []
        let lists = operatorLists ?? OperatorAssetLists(secureClient: true, allowed: [:], denied: [:])
        let installs = lists.installCounts(skills: skills, mcps: mcps)
        return (
            blockedSkills: installs.blockedSkills,
            allowedSkills: installs.allowedSkills,
            blockedMCPs: installs.blockedMCPs,
            allowedMCPs: installs.allowedMCPs,
            totalScans: hasScans ? count("SELECT COUNT(*) AS n FROM scan_results") : 0,
            activeAlerts: hasAudit ? count("SELECT COUNT(*) AS n FROM audit_events WHERE UPPER(severity) IN ('CRITICAL','HIGH','MEDIUM','LOW')") : 0
        )
    }

    /// db.py::count_detection_only_findings: the findings tagged
    /// detection-only (a rule matched but could not decide the call) recorded
    /// at or after `since`. Alerts leave them out, so the Alerts panel says
    /// how many there are and where to read them (GAP-0176, GAP-0314).
    /// Needs the payload_json column; 0 on older schemas.
    func countDetectionOnlyFindings(since: Date) -> Int {
        guard tableExists("audit_events"), columnNames(in: "audit_events").contains("payload_json") else { return 0 }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let tags = "$.\"defenseclaw.finding.tags\""
        let safeTextTags = "CASE WHEN json_valid(COALESCE(payload_json, '')) THEN json_extract(payload_json, '\(tags)') END"
        let rows = query("""
            SELECT COUNT(*) AS n FROM audit_events
            WHERE timestamp >= ?
              AND COALESCE(payload_json, '') LIKE '%detection-only%'
              AND (
                EXISTS (
                    SELECT 1 FROM json_each(
                        CASE WHEN json_valid(COALESCE(payload_json, ''))
                              AND json_type(payload_json, '\(tags)') = 'array'
                             THEN json_extract(payload_json, '\(tags)')
                             ELSE '[]' END
                    ) AS finding_tag
                    WHERE LOWER(TRIM(CAST(finding_tag.value AS TEXT), CHAR(9, 10, 11, 12, 13, 32))) = 'detection-only'
                )
                OR LOWER(TRIM(COALESCE(\(safeTextTags), ''), CHAR(9, 10, 11, 12, 13, 32))) = 'detection-only'
              )
            """, binds: [formatter.string(from: since)])
        return (rows.first?["n"] as? Int) ?? 0
    }

    /// db.py::list_actions_by_type reduced to the install decision: every
    /// `actions` row of one target type with its connector ("" = global on
    /// schemas before the connector column) and `actions_json.install`.
    func installJournalRows(targetType: String) -> [InstallJournalRow] {
        guard tableExists("actions") else { return [] }
        let hasConnector = columnNames(in: "actions").contains("connector")
        let rows = query("""
            SELECT target_name, \(hasConnector ? "connector" : "'' AS connector"),
                   json_extract(actions_json, '$.install') AS install
            FROM actions WHERE target_type = ? ORDER BY updated_at DESC
            """, binds: [targetType])
        return rows.compactMap { row in
            guard let name = row["target_name"] as? String else { return nil }
            let install = ((row["install"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return InstallJournalRow(name: name, connector: (row["connector"] as? String) ?? "", install: install)
        }
    }

    // MARK: - Hook counters (db.py::connector_hook_event_stats)

    /// What the hook counter has counted so far: the counted rows with
    /// `low < rowid <= high`. `low` reaches 0 once the whole trail is in.
    private struct HookStatsCache {
        var schema: String
        var high: Int
        var highID: String
        var low: Int
        var totals: [String: HookCallTotals]
        /// Counted connector-hook and proxy rows, and listed lone rows, for
        /// the retention check.
        var countedRows: Int
        var countedLone: Int
        var verifiedAt: Date
    }

    // MARK: Actionable alerts

    /// alert_semantics.py — the runtime's alert vocabulary.
    private static let alertActionableSeverities = "'CRITICAL','HIGH','ERROR'"
    private static let alertNonAllowOutcomes = [
        "alert", "ask", "block", "blocked", "confirm", "deny", "denied", "fail", "failed", "failure",
        "quarantine", "quarantined", "reject", "rejected", "revoked", "terminated", "timed_out",
    ].map { "'\($0)'" }.joined(separator: ",")
    private static let alertLegacyFindingActions = [
        "alert", "connector-hook-tampered", "gateway-multi-turn-injection", "gateway-session-prompt-alert",
        "gateway-tool-call-flagged", "gateway-tool-call-judge-flagged", "protected-file-changed",
        "scan-finding", "tool-result-pii-alert",
    ].map { "'\($0)'" }.joined(separator: ",")
    private static let alertAuditOnlyDecisionCodes = "'SANDBOX_EGRESS_HARNESS_FETCH','SANDBOX_EGRESS_LOOKUP_REFUSED'"

    /// db.py registers `dc_hook_decision` on its connection so the alert
    /// predicate can ask whether a hook row was an enforced block
    /// (hook_metrics.aggregate_connector_hook_decision). The same function
    /// here, on this read-only handle; it reads its arguments only.
    private static func registerHookDecisionFunction(_ db: OpaquePointer?) {
        sqlite3_create_function(db, "dc_hook_decision", 3, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nil, { context, _, arguments in
            guard let arguments else {
                sqlite3_result_null(context)
                return
            }
            func text(_ index: Int) -> String {
                guard let value = arguments[index], sqlite3_value_type(value) != SQLITE_NULL,
                      let raw = sqlite3_value_text(value) else { return "" }
                return String(cString: raw)
            }
            var enforced: Any?
            if let value = arguments[2] {
                switch sqlite3_value_type(value) {
                case SQLITE_NULL: enforced = nil
                case SQLITE_INTEGER: enforced = Int(sqlite3_value_int64(value))
                default: enforced = text(2)
                }
            }
            let details = text(0)
            let structured = text(1)
            let needsEnvelope = (enforced == nil && structured.contains("\"enforced\""))
                || HookDecision.detailTokens(details)["action"] == nil
            let decision = HookDecision.connectorHook(
                details: details, structured: needsEnvelope ? CanonicalPayload.object(structured) : [:], enforced: enforced
            )
            sqlite3_result_text(context, decision.rawValue, -1, SQLITE_TRANSIENT)
        }, nil, nil)
    }

    /// Run `body` with a wall-clock limit on its SQLite work: a statement
    /// still running at the deadline is interrupted and reports failure. The
    /// actor serves every panel, so one slow read must not hold the rest.
    private func withTimeBudget<T>(_ seconds: TimeInterval, _ body: () -> T) -> T {
        ensureOpen()
        guard let db else { return body() }
        let deadline = UnsafeMutablePointer<Double>.allocate(capacity: 1)
        deadline.initialize(to: CFAbsoluteTimeGetCurrent() + seconds)
        sqlite3_progress_handler(db, 10_000, { context in
            guard let context else { return 0 }
            return CFAbsoluteTimeGetCurrent() > context.assumingMemoryBound(to: Double.self).pointee ? 1 : 0
        }, deadline)
        defer {
            // A handle replaced meanwhile was closed with its handler.
            if self.db == db { sqlite3_progress_handler(db, 0, nil, nil) }
            deadline.deallocate()
        }
        return body()
    }

    /// db.py::_alert_where_clause(actionable=True) and
    /// _alert_display_severity_sql, clause for clause: the rows the TUI's
    /// default Alerts view lists, and the severity it shows for each.
    private func actionableAlertSQL(_ columns: Set<String>) -> (where: String, severity: String) {
        func safe(_ column: String, _ path: String) -> String {
            "CASE WHEN json_valid(COALESCE(\(column), '')) THEN json_extract(\(column), '\(path)') END"
        }
        let severityClause = "UPPER(COALESCE(severity, '')) IN (\(Self.alertActionableSeverities))"
        let details = "COALESCE(details, '')"
        let enforced = columns.contains("enforced") ? "enforced" : "NULL"
        // hook_metrics.hook_decision_may_block_sql: a cheap pre-check before
        // the classifier, which may only err towards "maybe". A block needs
        // the enforced column or key, or a block / deny action.
        func mayBlock(_ structured: String) -> String {
            """
            (\(enforced) IS NOT NULL OR \(details) LIKE '%block%' OR \(details) LIKE '%deny%'
             OR COALESCE(\(structured), '') LIKE '%block%' OR COALESCE(\(structured), '') LIKE '%deny%'
             OR COALESCE(\(structured), '') LIKE '%"enforced"%')
            """
        }
        // db.py::_structured_sql: a native v8 row keeps its fields in
        // payload_json (else the projected record's body).
        var structured = "NULL"
        if columns.contains("structured_json") {
            if columns.isSuperset(of: ["payload_json", "event_name"]) {
                let native = columns.contains("projected_record_json")
                    ? "COALESCE(NULLIF(payload_json, ''), \(safe("projected_record_json", "$.body")))"
                    : "payload_json"
                structured = """
                    COALESCE(NULLIF(structured_json, ''),
                             CASE WHEN event_name IS NOT NULL AND event_name NOT LIKE 'legacy.audit.%' THEN \(native) END)
                    """
            } else {
                structured = "structured_json"
            }
        }
        let legacyExplicit = """
            (LOWER(COALESCE(action, '')) IN (\(Self.alertNonAllowOutcomes))
             OR LOWER(COALESCE(action, '')) LIKE '%-failure'
             OR LOWER(COALESCE(action, '')) LIKE '%-failed'
             OR (\(mayBlock(structured)) AND dc_hook_decision(\(details), \(structured), \(enforced)) = 'block'))
            """
        let hookStructured = columns.contains("structured_json") ? "structured_json" : "NULL"
        let connectorHook = columns.isSuperset(of: ["connector", "enforced"])
            ? """
              (LOWER(COALESCE(action, '')) = 'connector-hook'
               AND LENGTH(TRIM(COALESCE(connector, ''))) > 0
               AND \(mayBlock(hookStructured))
               AND dc_hook_decision(\(details), \(hookStructured), enforced) = 'block')
              """
            : "0 = 1"
        let legacyFinding = "(\(severityClause) AND LOWER(COALESCE(action, '')) IN (\(Self.alertLegacyFindingActions)))"

        var eligible = "(\(legacyFinding) OR \(legacyExplicit))"
        var display = """
            CASE WHEN UPPER(COALESCE(severity, 'INFO')) = 'INFO' AND \(legacyExplicit) THEN 'HIGH'
                 ELSE COALESCE(severity, 'INFO') END
            """
        if columns.isSuperset(of: ["bucket", "event_name"]) {
            var outcomes: [String] = []
            if columns.contains("payload_json") {
                outcomes = ["enforcement.effective_action", "guardrail.decision", "network.decision",
                            "network.policy_outcome", "scan.verdict"]
                    .map { safe("payload_json", "$.\"defenseclaw.\($0)\"") }
            }
            if columns.contains("projected_record_json") { outcomes.append(safe("projected_record_json", "$.outcome")) }
            let outcome = "LOWER(COALESCE(" + (outcomes + ["action", "''"]).joined(separator: ",") + "))"
            let auditOnly = columns.contains("payload_json")
                ? "COALESCE(\(safe("payload_json", "$.\"defenseclaw.network.decision_code\"")), '') NOT IN (\(Self.alertAuditOnlyDecisionCodes))"
                : "1 = 1"
            let finding = "(bucket = 'security.finding' AND event_name = 'finding.observed' AND \(severityClause))"
            let canonicalAction = """
                (bucket IN ('enforcement.action', 'network.egress')
                 AND \(outcome) IN (\(Self.alertNonAllowOutcomes))
                 AND (\(severityClause) OR (bucket = 'enforcement.action' AND UPPER(COALESCE(severity, 'INFO')) = 'INFO'))
                 AND \(auditOnly))
                """
            let healthFailure = "(bucket IN ('platform.health', 'diagnostic') AND \(severityClause))"
            let legacy = "(bucket IS NULL AND (\(legacyFinding) OR \(legacyExplicit)))"
            let compatFinding = "(bucket = 'security.finding' AND event_name LIKE 'legacy.audit.%' AND \(legacyFinding))"
            eligible = "(\(finding) OR \(canonicalAction) OR \(connectorHook) OR \(healthFailure) OR \(legacy) OR \(compatFinding))"
            // An enforced hook block keeps the outer INFO severity; show the
            // matched rule's CRITICAL instead of the generic HIGH.
            let hookSeverity = columns.contains("structured_json")
                ? "CASE WHEN UPPER(COALESCE(\(safe("structured_json", "$.severity")), '')) = 'CRITICAL' THEN 'CRITICAL' ELSE 'HIGH' END"
                : "'HIGH'"
            display = """
                CASE WHEN UPPER(COALESCE(severity, 'INFO')) <> 'INFO' THEN severity
                     WHEN bucket = 'network.egress' AND \(outcome) IN (\(Self.alertNonAllowOutcomes)) THEN 'WARNING'
                     WHEN bucket = 'enforcement.action' AND \(outcome) IN (\(Self.alertNonAllowOutcomes)) THEN 'HIGH'
                     WHEN \(connectorHook) THEN \(hookSeverity)
                     WHEN bucket IS NULL AND \(legacyExplicit) THEN 'HIGH'
                     ELSE COALESCE(severity, 'INFO') END
                """
        }

        var predicates = [eligible, "action NOT LIKE 'dismiss%'"]
        if columns.contains("request_id") {
            // A block that a rule finding explains is one alert: the finding.
            predicates.append("""
                NOT (LOWER(COALESCE(action, '')) = 'connector-hook' AND COALESCE(request_id, '') <> ''
                     AND EXISTS (SELECT 1 FROM audit_events AS finding
                                 WHERE finding.request_id = audit_events.request_id AND finding.action = 'scan-finding'))
                """)
        }
        if columns.contains("payload_json") {
            let tags = "$.\"defenseclaw.finding.tags\""
            predicates.append("""
                NOT (EXISTS (SELECT 1 FROM json_each(
                                 CASE WHEN json_valid(COALESCE(payload_json, ''))
                                           AND json_type(payload_json, '\(tags)') = 'array'
                                      THEN json_extract(payload_json, '\(tags)') ELSE '[]' END) AS finding_tag
                             WHERE LOWER(TRIM(CAST(finding_tag.value AS TEXT), CHAR(9, 10, 11, 12, 13, 32))) = 'detection-only')
                     OR LOWER(TRIM(COALESCE(\(safe("payload_json", tags)), ''), CHAR(9, 10, 11, 12, 13, 32))) = 'detection-only')
                """)
        }
        if tableExists("alert_acknowledgement_projection") {
            predicates.append("""
                NOT EXISTS (SELECT 1 FROM alert_acknowledgement_projection AS projection
                            WHERE projection.alert_id = audit_events.id)
                """)
        }
        return (predicates.map { "(\($0))" }.joined(separator: " AND "), display)
    }

    /// db.py::list_actionable_alert_summaries — the newest high-signal alert
    /// rows, which the TUI's default Alerts view reads on their own: the
    /// newest alerts of every severity can be all MEDIUM and LOW while older
    /// CRITICAL and HIGH ones are still open. Nil when the store cannot
    /// answer in time (the caller keeps what it has).
    func actionableAlertEvents(limit: Int = 500, budget: TimeInterval = 0.5) -> [AuditEvent]? {
        guard tableExists("audit_events") else { return nil }
        let columns = columnNames(in: "audit_events")
        guard lastQuerySucceeded, columns.isSuperset(of: ["id", "timestamp", "action", "severity"]) else { return nil }
        let sql = actionableAlertSQL(columns)
        return withTimeBudget(budget) {
            let rows = query("""
                SELECT \(auditRowColumns(columns)), \(sql.severity) AS display_severity
                FROM audit_events WHERE \(sql.where)
                ORDER BY \(auditOrder(columns)) LIMIT ?
                """, binds: [max(1, min(limit, 500))])
            guard lastQuerySucceeded else { return nil }
            return rows.map { row in
                var event = decodeAuditEvent(row, legacySeverity: false)
                event.severity = Severity.parseBucket(row["display_severity"] as? String)
                event.eventType = "runtime-alert"
                return event
            }
        }
    }

    private var hookStatsCache: HookStatsCache?

    /// How many rowids one backfill step covers, and how long a call may
    /// spend catching up on an old, large trail before it returns what it
    /// has (the next pulse continues).
    private static let hookStatsSliceSpan = 250_000
    private static let hookStatsBudget: TimeInterval = 0.15
    private static let hookStatsVerifyInterval: TimeInterval = 60

    /// db.py::connector_hook_event_stats — exact all-time hook counters by
    /// connector: every `connector-hook` row, every `hook_decision` row that
    /// is its decision's only local row (a benign allow since runtime
    /// 1.0.10, listed in audit_hook_lone), and the tool inspections and LLM
    /// evaluations of the proxy connectors. Decisions are classified with
    /// hook_metrics.connector_hook_decision.
    ///
    /// Like the runtime, the rows are classified once: the store remembers
    /// the newest rowid it counted, and a later call reads only the rows
    /// written since (an index range on `action`, `rowid`). Audit rows are
    /// append-only between retention passes, which only delete; an
    /// index-only count once a minute notices a pass and counts again. A
    /// rewritten table (the row at the mark is gone or another row) or a
    /// schema change also counts again.
    func hookCallStats(now: Date = Date()) -> HookCallStats {
        ensureOpen()
        guard let db else { return HookCallStats() }
        let columns = columnNames(in: "audit_events")
        guard lastQuerySucceeded, columns.isSuperset(of: ["id", "action", "details", "timestamp"]) else {
            return HookCallStats()
        }
        let tracked = columns.isSuperset(of: ["payload_json", "projected_record_json"])
            && tableExists(HookDecision.loneRowsTable)
        let schema = columns.sorted().joined(separator: ",") + "|\(tracked)"

        // One call reads one snapshot of the store (a read transaction), as
        // the runtime's does: the gateway keeps writing, and the retention
        // check below compares counts that must describe the same instant.
        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { return HookCallStats() }
        // Every query re-checks the database family and may replace the
        // handle (a recovered or restarted store). The transaction belongs
        // to the handle it began on: never touch a handle that was closed,
        // and never keep totals read partly from another one.
        func sameHandle() -> Bool { self.db == db }
        defer { if sameHandle() { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) } }

        let newestRows = query("SELECT rowid AS row_id, id FROM audit_events ORDER BY rowid DESC LIMIT 1")
        guard lastQuerySucceeded else { return HookCallStats() }
        guard let newest = newestRows.first, let newestRow = newest["row_id"] as? Int else {
            hookStatsCache = nil
            return HookCallStats(available: true)
        }
        let newestID = (newest["id"] as? String) ?? ""

        var cache = hookStatsCache
        if let current = cache {
            let atMark = query("SELECT id FROM audit_events WHERE rowid = ?", binds: [current.high]).first?["id"] as? String
            if current.schema != schema || atMark != current.highID || newestRow < current.high { cache = nil }
        }
        let previous = cache
        func lastGood() -> HookCallStats {
            HookCallStats(connectors: previous?.totals ?? [:], complete: previous?.low == 0, available: previous != nil)
        }

        let started = Date()
        // A second pass runs only when the retention check finds that
        // counted rows were deleted: the totals are then counted again.
        for _ in 0..<2 {
            var working = cache ?? HookStatsCache(
                schema: schema, high: newestRow, highID: newestID, low: newestRow,
                totals: [:], countedRows: 0, countedLone: 0, verifiedAt: now
            )
            // Rows written since the last call.
            if cache != nil, newestRow > working.high {
                guard hookStatsPass(low: working.high, high: newestRow, columns: columns, tracked: tracked, into: &working)
                else { return lastGood() }
                working.high = newestRow
                working.highID = newestID
            }
            // Older rows not yet counted, newest slice first, within the budget.
            while working.low > 0 {
                let sliceLow = max(working.low - Self.hookStatsSliceSpan, 0)
                guard hookStatsPass(low: sliceLow, high: working.low, columns: columns, tracked: tracked, into: &working)
                else { return lastGood() }
                working.low = sliceLow
                if Date().timeIntervalSince(started) > Self.hookStatsBudget { break }
            }
            if cache != nil, working.low == 0,
               now.timeIntervalSince(working.verifiedAt) >= Self.hookStatsVerifyInterval {
                // Audit rows are append-only between retention passes, which
                // only delete (the lone table follows by trigger).
                guard let counted = hookStatsRowCount(upTo: working.high, columns: columns, tracked: tracked) else {
                    return lastGood()
                }
                if counted != (working.countedRows, tracked ? working.countedLone : 0) {
                    cache = nil
                    continue
                }
                working.verifiedAt = now
            }
            guard sameHandle() else { return lastGood() }
            hookStatsCache = working
            return HookCallStats(connectors: working.totals, complete: working.low == 0, available: true)
        }
        return lastGood()
    }

    /// The counted rows up to a mark, from indexes only: (connector-hook and
    /// proxy rows, listed lone hook_decision rows).
    private func hookStatsRowCount(upTo mark: Int, columns: Set<String>, tracked: Bool) -> (Int, Int)? {
        let actions = ([HookDecision.connectorHookAction] + HookDecision.proxyActions)
            .map { "'\($0)'" }.joined(separator: ",")
        let rows = query("SELECT COUNT(*) AS n FROM audit_events WHERE action IN (\(actions)) AND rowid <= ?", binds: [mark])
        guard lastQuerySucceeded, let counted = rows.first?["n"] as? Int else { return nil }
        guard tracked else { return (counted, 0) }
        let lone = query("SELECT COUNT(*) AS n FROM \(HookDecision.loneRowsTable)")
        guard lastQuerySucceeded, let loneCount = lone.first?["n"] as? Int else { return nil }
        return (counted, loneCount)
    }

    /// db.py::_hook_stats_pass — classify the counted rows with
    /// `low < rowid <= high` into `cache`. False when a read failed, so no
    /// half-merged totals are kept.
    private func hookStatsPass(low: Int, high: Int, columns: Set<String>, tracked: Bool, into cache: inout HookStatsCache) -> Bool {
        var totals = cache.totals
        var counted = 0
        var lone = 0
        let connectorColumn = columns.contains("connector") ? "COALESCE(connector, '')" : "''"
        let structured = columns.contains("structured_json")
            ? "CASE WHEN length(CAST(COALESCE(structured_json, '') AS BLOB)) <= 16384 THEN COALESCE(structured_json, '') ELSE '' END"
            : "''"
        let enforced = columns.contains("enforced") ? "enforced" : "NULL"

        // connector-hook rows: the legacy action tokens decide; the
        // structured envelope only when it states `enforced` or the details
        // carry no action (hook_metrics.aggregate_connector_hook_decision).
        let hookRows = query("""
            SELECT \(connectorColumn) AS connector, substr(COALESCE(details, ''), 1, 4096) AS details,
                   \(structured) AS structured_json, \(enforced) AS enforced, timestamp
            FROM audit_events
            WHERE action = '\(HookDecision.connectorHookAction)' AND rowid > ? AND rowid <= ?
            """, binds: [low, high])
        guard lastQuerySucceeded else { return false }
        for row in hookRows {
            let details = (row["details"] as? String) ?? ""
            let structuredText = (row["structured_json"] as? String) ?? ""
            let needsEnvelope = (row["enforced"] == nil && structuredText.contains("\"enforced\""))
                || HookDecision.detailTokens(details)["action"] == nil
            let envelope = needsEnvelope ? CanonicalPayload.object(structuredText) : [:]
            let decision = HookDecision.connectorHook(details: details, structured: envelope, enforced: row["enforced"])
            var name = HookDecision.connector(column: (row["connector"] as? String) ?? "", structured: envelope, details: details)
            if name.isEmpty { name = HookCallStats.unattributed }
            totals[name, default: HookCallTotals()].record(decision, at: DCDates.fastParse(row["timestamp"]))
            counted += 1
        }

        if tracked {
            // A decision whose only local row is its hook_decision row counts
            // once, from that row (hook_metrics.lone_hook_decision_range_sql:
            // each row of the range is looked up in audit_hook_lone by key).
            let body = """
                COALESCE(NULLIF(lone.payload_json, ''),
                         CASE WHEN json_valid(COALESCE(lone.projected_record_json, ''))
                              THEN json_extract(lone.projected_record_json, '$.body') END)
                """
            // The five verdict keys in one json_extract (one array per row):
            // the body is parsed once, not once per key.
            let paths = ["effective_action", "raw_action", "mode", "would_block", "enforced"]
                .map { "'$.\"defenseclaw.guardrail.\($0)\"'" }.joined(separator: ", ")
            let loneRows = query("""
                SELECT \(connectorColumn.replacingOccurrences(of: "connector", with: "lone.connector")) AS connector,
                       \(enforced == "NULL" ? "NULL" : "lone.enforced") AS enforced, lone.timestamp AS timestamp,
                       CASE WHEN json_valid(COALESCE(\(body), '')) THEN json_extract(\(body), \(paths)) END AS verdict
                FROM audit_events AS lone
                WHERE lone.action = '\(HookDecision.hookDecisionAction)' AND lone.rowid > ? AND lone.rowid <= ?
                  AND EXISTS (SELECT 1 FROM \(HookDecision.loneRowsTable) AS hook_lone
                              WHERE hook_lone.audit_event_id = lone.id)
                """, binds: [low, high])
            guard lastQuerySucceeded else { return false }
            for row in loneRows {
                let verdict = ((row["verdict"] as? String)?.data(using: .utf8))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [Any] ?? []
                func value(_ index: Int) -> Any? {
                    guard index < verdict.count, !(verdict[index] is NSNull) else { return nil }
                    return verdict[index]
                }
                func text(_ index: Int) -> String {
                    (value(index) as? String) ?? (value(index) as? NSNumber)?.stringValue ?? ""
                }
                let decision = HookDecision.hookDecisionRow(
                    effectiveAction: text(0), rawAction: text(1), mode: text(2),
                    wouldBlock: value(3), bodyEnforced: value(4), enforcedColumn: row["enforced"]
                )
                var name = ((row["connector"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if name.isEmpty { name = HookCallStats.unattributed }
                totals[name, default: HookCallTotals()].record(decision, at: DCDates.fastParse(row["timestamp"]))
                lone += 1
            }
        }

        if columns.contains("connector") {
            // Proxy connectors write no connector-hook rows: their guardrail
            // records tool inspections and LLM evaluations, and a blocked
            // LLM turn adds a `block` row. A check that timed out is a call
            // with no verdict, never a block.
            func list(_ values: [String]) -> String { values.map { "'\($0)'" }.joined(separator: ",") }
            let proxyRows = query("""
                SELECT LOWER(TRIM(connector)) AS connector,
                       SUM(CASE WHEN action IN (\(list(HookDecision.proxyCallActions))) THEN 1 ELSE 0 END) AS calls,
                       SUM(CASE WHEN action IN (\(list(HookDecision.proxyBlockActions))) THEN 1 ELSE 0 END) AS blocks,
                       SUM(CASE WHEN action IN (\(list(HookDecision.proxyAlertActions))) THEN 1 ELSE 0 END) AS alerts,
                       COUNT(*) AS counted, MAX(timestamp) AS newest
                FROM audit_events
                WHERE action IN (\(list(HookDecision.proxyActions)))
                  AND rowid > ? AND rowid <= ?
                  AND LOWER(TRIM(COALESCE(connector, ''))) IN (\(list(HookDecision.proxyConnectors)))
                GROUP BY 1
                """, binds: [low, high])
            guard lastQuerySucceeded else { return false }
            for row in proxyRows {
                guard let name = row["connector"] as? String, !name.isEmpty else { continue }
                totals[name, default: HookCallTotals()].add(HookCallTotals(
                    calls: (row["calls"] as? Int) ?? 0, blocks: (row["blocks"] as? Int) ?? 0,
                    alerts: (row["alerts"] as? Int) ?? 0, newest: DCDates.parse(row["newest"])
                ))
            }
            // The retention check counts every proxy-action row, attributed
            // to a proxy connector or not.
            let proxyCount = query("""
                SELECT COUNT(*) AS n FROM audit_events
                WHERE action IN (\(list(HookDecision.proxyActions))) AND rowid > ? AND rowid <= ?
                """, binds: [low, high])
            guard lastQuerySucceeded else { return false }
            counted += (proxyCount.first?["n"] as? Int) ?? 0
        }

        cache.totals = totals
        cache.countedRows += counted
        cache.countedLone += lone
        return true
    }

    /// The Connectors table's audit totals, by connector — the same
    /// persisted counters as the Hook Calls tile. [:] while the store or the
    /// needed columns are unavailable (callers fall back to the windowed
    /// stats).
    func connectorStatsAllTime() -> [String: ConnectorStats] {
        let stats = hookCallStats()
        guard stats.available else { return [:] }
        var out: [String: ConnectorStats] = [:]
        for (name, totals) in stats.connectors where name != HookCallStats.unattributed {
            out[name] = ConnectorStats(
                hookCalls: totals.calls, blocks: totals.blocked, alerts: totals.warned, lastActivity: totals.newest
            )
        }
        return out
    }

    /// db.py::count_scan_results_since — the ACTIVITY card's session-scoped
    /// "Total scans". nil since = all-time. Current schemas keep an indexed
    /// integer instant beside `timestamp`; the second branch stays correct
    /// while a legacy database's backfill of it is still running (the same
    /// index restricts that branch to the NULL rows).
    func countScanResultsSince(_ since: Date?) -> Int {
        guard tableExists("scan_results") else { return 0 }
        guard let since else {
            return (query("SELECT COUNT(*) AS n FROM scan_results").first?["n"] as? Int) ?? 0
        }
        let iso = DCDates.iso.string(from: since)
        if columnNames(in: "scan_results").contains("retention_timestamp_unix_nano"),
           let nanos = DCSafeNumbers.intTruncating(since.timeIntervalSince1970 * 1_000_000_000) {
            return (query("""
                SELECT (SELECT COUNT(*) FROM scan_results WHERE retention_timestamp_unix_nano >= ?)
                     + (SELECT COUNT(*) FROM scan_results
                        WHERE retention_timestamp_unix_nano IS NULL AND datetime(timestamp) >= datetime(?)) AS n
                """, binds: [nanos, iso]).first?["n"] as? Int) ?? 0
        }
        return (query(
            "SELECT COUNT(*) AS n FROM scan_results WHERE datetime(timestamp) >= datetime(?)",
            binds: [iso]
        ).first?["n"] as? Int) ?? 0
    }

    /// Connector breakdown parity with the TUI:
    /// `AuditPanelModel.refresh()` loads the latest 500 audit rows, and the
    /// hook-call tile's `_connector_hook_breakdown()` scans `items[-200:]`.
    /// The descending DB sort means that is the oldest 200 rows within the
    /// loaded 500-row window. Mirroring that keeps per-connector stats aligned
    /// with the TUI instead of showing a much larger 24h total.
    func overviewHookBreakdown(limit: Int = 500, breakdownWindow: Int = 200) -> (allow: Int, alert: Int, block: Int) {
        guard tableExists("audit_events") else { return (0, 0, 0) }
        let rows = query("""
            SELECT action, details FROM audit_events
            ORDER BY timestamp DESC, rowid DESC LIMIT ?
            """, binds: [limit])
        let window = rows.suffix(max(breakdownWindow, 1))
        var allow = 0
        var alert = 0
        var block = 0
        for row in window {
            guard ((row["action"] as? String) ?? "") == "connector-hook" else { continue }
            switch detailValue("action", in: (row["details"] as? String) ?? "").lowercased() {
            case "allow":
                allow += 1
            case "alert", "warn":
                alert += 1
            case "block", "deny":
                block += 1
            default:
                break
            }
        }
        return (allow, alert, block)
    }

    /// TUI Hook Calls tile parity: `_hook_event_timestamps()` counts every
    /// connector-hook event in the latest loaded 500 audit rows.
    func overviewHookCallCount(limit: Int = 500) -> Int {
        guard tableExists("audit_events") else { return 0 }
        let rows = query("""
            SELECT action FROM audit_events
            ORDER BY timestamp DESC, rowid DESC LIMIT ?
            """, binds: [limit])
        return rows.reduce(0) { total, row in
            total + (((row["action"] as? String) == "connector-hook") ? 1 : 0)
        }
    }

    /// TUI Blocks tile parity: `_block_event_timestamps()` scans the latest
    /// loaded 500 audit rows and treats block-class actions or hook details
    /// with `action=block|deny` as block events.
    func overviewBlockCount(limit: Int = 500) -> Int {
        guard tableExists("audit_events") else { return 0 }
        let rows = query("""
            SELECT action, details FROM audit_events
            ORDER BY timestamp DESC, rowid DESC LIMIT ?
            """, binds: [limit])
        return rows.reduce(0) { total, row in
            let action = ((row["action"] as? String) ?? "").lowercased()
            let decision = detailValue("action", in: (row["details"] as? String) ?? "").lowercased()
            let isBlock = ["block", "guardrail-block", "deny", "quarantine"].contains(action)
                || decision == "block"
                || decision == "deny"
            return total + (isBlock ? 1 : 0)
        }
    }

    /// Hourly allowed/blocked histogram for the last 24h (Overview enhancement).
    func hourlyEnforcement24h() -> [(hour: Date, action: String, count: Int)] {
        guard tableExists("audit_events") else { return [] }
        let since = DCDates.iso.string(from: Date().addingTimeInterval(-24 * 3600))
        let rows = query("""
            SELECT substr(timestamp, 1, 13) AS hour_bucket,
                   CASE WHEN action LIKE '%block%' OR action LIKE '%reject%' THEN 'blocked' ELSE 'allowed' END AS klass,
                   COUNT(*) AS n
            FROM audit_events WHERE timestamp >= ?
            GROUP BY hour_bucket, klass ORDER BY hour_bucket
            """, binds: [since])
        let hourFormat = DateFormatter()
        hourFormat.dateFormat = "yyyy-MM-dd'T'HH"
        hourFormat.timeZone = TimeZone(identifier: "UTC")
        return rows.compactMap { r in
            guard let bucket = r["hour_bucket"] as? String,
                  let date = hourFormat.date(from: bucket),
                  let klass = r["klass"] as? String,
                  let n = r["n"] as? Int else { return nil }
            return (date, klass, n)
        }
    }

    func countBySeverity(blockClassOnly: Bool) -> [Severity: Int] {
        guard tableExists("audit_events") else { return [:] }
        var sql = "SELECT UPPER(severity) AS sev, COUNT(*) AS n FROM audit_events"
        if blockClassOnly {
            sql += " WHERE action LIKE '%block%' OR action LIKE '%reject%' OR action LIKE '%quarantine%'"
        }
        sql += " GROUP BY sev"
        var out: [Severity: Int] = [:]
        for r in query(sql) {
            if let sev = r["sev"] as? String, let n = r["n"] as? Int {
                out[Severity.parse(sev)] = n
            }
        }
        return out
    }

    /// Full tool override rows (actions table) — the data the Tools panel
    /// governs. In hook mode this is the only tool surface: the catalog
    /// endpoint needs an OpenClaw agent, but overrides still enforce.
    func toolOverrideRows() -> [ToolItem] {
        guard tableExists("actions") else { return [] }
        let rows = query("""
            SELECT target_name, actions_json, reason, updated_at
            FROM actions WHERE target_type = 'tool' ORDER BY target_name
            """)
        return rows.compactMap { r in
            guard let name = r["target_name"] as? String else { return nil }
            let state = toolState(from: r["actions_json"] as? String)
            let reason = (r["reason"] as? String) ?? ""
            let updated = (r["updated_at"] as? String) ?? ""
            return ToolItem(
                name: name,
                summary: reason.isEmpty ? "override" : reason,
                signature: updated.isEmpty ? "" : "updated \(updated)",
                state: state,
                usageCount: 0
            )
        }
    }

    /// Tool allow/block overrides from the actions table.
    func toolOverrides() -> [String: ToolState] {
        guard tableExists("actions") else { return [:] }
        let rows = query("SELECT target_name, actions_json FROM actions WHERE target_type = 'tool'")
        var out: [String: ToolState] = [:]
        for r in rows {
            guard let name = r["target_name"] as? String else { continue }
            out[name] = toolState(from: r["actions_json"] as? String)
        }
        return out
    }

    private func toolState(from actionsJSON: String?) -> ToolState {
        guard let actionsJSON,
              let data = actionsJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return .allow }
        let action = (object["install"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch action {
        case "block", "deny": return .block
        case "observe", "audit": return .observe
        default: return .allow
        }
    }

    func activityEvents(limit: Int) -> [ActivityMutation] {
        guard tableExists("activity_events") else { return [] }
        return query("SELECT * FROM activity_events ORDER BY timestamp DESC, rowid DESC LIMIT ?", binds: [limit]).map { r in
            ActivityMutation(
                id: (r["id"] as? String) ?? String(describing: r["id"] ?? UUID().uuidString),
                timestamp: DCDates.parse(r["timestamp"]) ?? Date(timeIntervalSince1970: 0),
                actor: (r["actor"] as? String) ?? "",
                action: (r["action"] as? String) ?? "",
                targetType: (r["target_type"] as? String) ?? "",
                targetID: (r["target_id"] as? String) ?? "",
                reason: (r["reason"] as? String) ?? "",
                versionFrom: (r["version_from"] as? String) ?? "",
                versionTo: (r["version_to"] as? String) ?? "",
                beforeJSON: (r["before_json"] as? String) ?? "",
                afterJSON: (r["after_json"] as? String) ?? "",
                connector: (r["connector"] as? String) ?? ConnectorAttribution.fromDetails((r["reason"] as? String) ?? "")
            )
        }
    }

    /// tui/services/v8_event_history.py::V8EventHistoryReader.load_mutations
    /// — the newest operator / config changes and enforcement actions
    /// (Activity → Mutations). They are a small share of the history, so
    /// taking them from the newest mixed rows shows almost none. One
    /// index-ordered read per bucket (bucket, timestamp), merged newest
    /// first. nil when the store is unreadable or predates canonical rows.
    func mutationHistory(limit: Int = 500) -> [ActivityMutation]? {
        ensureOpen()
        guard db != nil else { return nil }
        let columns = columnNames(in: "audit_events")
        guard lastQuerySucceeded,
              columns.isSuperset(of: ["id", "timestamp", "bucket", "event_name", "signal", "payload_json"])
        else { return nil }
        let bounded = max(1, min(limit, 1000))
        func column(_ name: String, _ width: Int) -> String {
            columns.contains(name) ? "substr(COALESCE(\(name), ''), 1, \(width)) AS \(name)" : "'' AS \(name)"
        }
        // Only the body fields the mutation projection reads cross into the
        // app (ActivityMutation.payloadKeys), not the whole record.
        let body = columns.contains("projected_record_json")
            ? """
              COALESCE(NULLIF(payload_json, ''),
                       CASE WHEN json_valid(COALESCE(projected_record_json, ''))
                            THEN json_extract(projected_record_json, '$.body') END)
              """
            : "NULLIF(payload_json, '')"
        let fields = ActivityMutation.payloadKeys.map { "'\($0)', json_extract(\(body), '$.\"\($0)\"')" }.joined(separator: ", ")
        var merged: [ActivityMutation] = []
        for bucket in ["compliance.activity", "enforcement.action"] {
            let rows = query("""
                SELECT id, timestamp, \(column("action", 512)), \(column("event_name", 512)),
                       \(column("actor", 512)), \(column("source", 512)), \(column("details", 4096)),
                       \(column("connector", 128)),
                       CASE WHEN length(CAST(COALESCE(\(body), '') AS BLOB)) <= 65536
                                 AND json_valid(COALESCE(\(body), ''))
                            THEN json_object(\(fields)) ELSE '' END AS payload_json
                FROM audit_events
                WHERE bucket = ? AND signal = 'logs'
                ORDER BY audit_events.timestamp DESC, audit_events.rowid DESC LIMIT ?
                """, binds: [bucket, bounded], maximumBytes: 4 * 1024 * 1024)
            guard lastQuerySucceeded || !rows.isEmpty else { return nil }
            for row in rows {
                func text(_ key: String) -> String { row[key] as? String ?? "" }
                merged.append(ActivityMutation.canonical(
                    id: text("id"), timestamp: DCDates.fastParse(row["timestamp"]), bucket: bucket,
                    eventName: text("event_name"), action: text("action"), actor: text("actor"),
                    source: text("source"), details: text("details"), connector: text("connector"),
                    payload: CanonicalPayload.object(text("payload_json"))
                ))
            }
        }
        return Array(merged.sorted { $0.timestamp > $1.timestamp }.prefix(bounded))
    }

    // MARK: - Judge responses

    /// tui/services/judge_history.py::_read_history_source — the newest
    /// retained judge rows of whichever store this is (the judge-bodies
    /// store, or the audit database of an install upgraded across the v8
    /// cutover). Values are returned as text; `hasTable` is false when the
    /// store has no judge_responses table yet. nil when the store is missing
    /// or cannot be read.
    func judgeResponseRecords(limit: Int = 20) -> (rows: [[String: String]], hasTable: Bool)? {
        ensureOpen()
        guard db != nil else { return nil }
        let columns = columnNames(in: "judge_responses")
        guard lastQuerySucceeded else { return nil }
        guard !columns.isEmpty else { return ([], false) }
        let bounded = max(1, min(limit, 200))
        var selected: [String] = []
        for canonical in JudgeHistoryColumns.all {
            var actual = canonical
            if canonical == "raw", !columns.contains("raw"), columns.contains("raw_response") { actual = "raw_response" }
            guard columns.contains(actual) else { continue }
            // A retained judge body is bounded for display; the stores keep
            // the whole value.
            selected.append(canonical == "raw"
                ? "substr(COALESCE(\"\(actual)\", ''), 1, 65536) AS \"raw\""
                : "\"\(actual)\" AS \"\(canonical)\"")
        }
        guard !selected.isEmpty else { return ([], true) }
        let hasNanos = columns.contains("timestamp_unix_nano")
        if hasNanos { selected.append("timestamp_unix_nano AS timestamp_unix_nano") }
        let tie = columns.contains("id") ? ", \"id\" DESC" : ""
        var statements: [String] = []
        if hasNanos, columns.contains("timestamp") {
            // The runtime orders by COALESCE(timestamp_unix_nano, parsed
            // timestamp); without its SQL function the two kinds of row are
            // read separately and merged by JudgeHistory on parsed instants.
            statements = [
                "WHERE timestamp_unix_nano IS NOT NULL ORDER BY timestamp_unix_nano DESC\(tie)",
                "WHERE timestamp_unix_nano IS NULL ORDER BY \"timestamp\" DESC\(tie)",
            ]
        } else if columns.contains("timestamp") {
            statements = ["ORDER BY \"timestamp\" DESC\(tie)"]
        } else {
            statements = ["ORDER BY rowid DESC"]
        }
        var out: [[String: String]] = []
        for clause in statements {
            let rows = query(
                "SELECT \(selected.joined(separator: ", ")) FROM judge_responses \(clause) LIMIT ?",
                binds: [bounded], maximumBytes: 4 * 1024 * 1024
            )
            guard lastQuerySucceeded || !rows.isEmpty else { return nil }
            out.append(contentsOf: rows.map { row in
                row.mapValues { value in
                    if let text = value as? String { return text }
                    if let number = value as? Int { return String(number) }
                    if let number = value as? Double { return String(number) }
                    return String(describing: value)
                }
            })
        }
        return (out, true)
    }

    // MARK: - Alert change probe

    /// What the alert list depends on, cheaply: the newest audit row, how
    /// many dispositions exist, and whether any row written since `sinceRow`
    /// could be an alert. The alert rows themselves come from the runtime's
    /// own projection (`defenseclaw alerts --json`, a CLI start of most of a
    /// second); this lets a pulse skip that start when nothing it would list
    /// has changed. The candidate test is a superset of db.py::
    /// _alert_where_clause (a finding has a non-INFO severity; enforcement,
    /// egress and health rows are named by bucket; legacy rows have none), so
    /// it can only cause an unnecessary reload, never miss an alert. nil when
    /// the store is unreadable.
    func alertChangeProbe(sinceRow: Int?) -> (newestRow: Int, dispositions: Int, mayHaveNewAlerts: Bool)? {
        ensureOpen()
        guard db != nil else { return nil }
        let columns = columnNames(in: "audit_events")
        guard lastQuerySucceeded, columns.contains("id") else { return nil }
        let newestRows = query("SELECT rowid AS row_id FROM audit_events ORDER BY rowid DESC LIMIT 1")
        guard lastQuerySucceeded else { return nil }
        let newest = (newestRows.first?["row_id"] as? Int) ?? 0
        var dispositions = 0
        if tableExists("alert_acknowledgement_projection") {
            dispositions = (query("SELECT COUNT(*) AS n FROM alert_acknowledgement_projection").first?["n"] as? Int) ?? 0
            guard lastQuerySucceeded else { return nil }
        }
        guard let sinceRow, sinceRow <= newest else { return (newest, dispositions, true) }
        guard newest > sinceRow else { return (newest, dispositions, false) }
        var candidates = [
            "UPPER(COALESCE(severity, 'INFO')) NOT IN ('INFO', '')",
            "action = 'connector-hook'", "action LIKE 'dismiss%'",
        ]
        if columns.contains("bucket") {
            candidates.append("bucket IS NULL")
            candidates.append("bucket IN ('enforcement.action', 'network.egress', 'platform.health', 'diagnostic')")
        } else {
            candidates.append("1 = 1")
        }
        let hit = query("""
            SELECT 1 AS hit FROM audit_events
            WHERE rowid > ? AND rowid <= ? AND (\(candidates.joined(separator: " OR "))) LIMIT 1
            """, binds: [sinceRow, newest])
        guard lastQuerySucceeded else { return nil }
        return (newest, dispositions, !hit.isEmpty)
    }

    func egressEvents(limit: Int) -> [EgressEvent] {
        guard tableExists("network_egress_events") else { return [] }
        return query("SELECT * FROM network_egress_events ORDER BY timestamp DESC, rowid DESC LIMIT ?", binds: [limit]).map { r in
            let blocked = ((r["blocked"] as? Int) ?? 0) == 1
            return EgressEvent(
                id: (r["id"] as? String) ?? String(describing: r["id"] ?? UUID().uuidString),
                timestamp: DCDates.parse(r["timestamp"]) ?? Date(timeIntervalSince1970: 0),
                target: (r["hostname"] as? String) ?? (r["url"] as? String) ?? "",
                decision: blocked ? "blocked" : ((r["policy_outcome"] as? String) ?? "allowed"),
                reason: (r["details"] as? String) ?? (r["decision_code"] as? String) ?? "",
                looksLikeLLM: false,
                branch: (r["protocol"] as? String) ?? "",
                severity: Severity.parse(r["severity"] as? String)
            )
        }
    }

    struct ConnectorStats {
        var hookCalls = 0
        var blocks = 0
        var alerts = 0
        var lastActivity: Date?
    }

    /// Per-connector activity derived from recent audit events — the TUI's
    /// fallback for hook connectors, whose calls arrive out-of-band of the
    /// gateway's request counters. Connector attribution comes from the
    /// `connector=<name>` kv token in each event's details.
    func connectorStats(window: Int = 500, breakdownWindow: Int = 200) -> [String: ConnectorStats] {
        guard tableExists("audit_events") else { return [:] }
        let rows = query("""
            SELECT action, severity, timestamp, details FROM audit_events
            ORDER BY timestamp DESC, rowid DESC LIMIT ?
            """, binds: [window])
        var stats: [String: ConnectorStats] = [:]
        for r in rows {
            let details = (r["details"] as? String) ?? ""
            let name = ConnectorAttribution.fromDetails(details)
            guard !name.isEmpty else { continue }
            var s = stats[name] ?? ConnectorStats()
            if let ts = DCDates.parse(r["timestamp"]), ts > (s.lastActivity ?? .distantPast) {
                s.lastActivity = ts
            }
            stats[name] = s
        }
        for r in rows.suffix(max(breakdownWindow, 1)) {
            let details = (r["details"] as? String) ?? ""
            let name = ConnectorAttribution.fromDetails(details)
            guard !name.isEmpty, ((r["action"] as? String) ?? "") == "connector-hook" else { continue }
            var s = stats[name] ?? ConnectorStats()
            switch detailValue("action", in: details).lowercased() {
            case "allow":
                s.hookCalls += 1
            case "alert", "warn":
                s.hookCalls += 1
                s.alerts += 1
            case "block", "deny":
                s.hookCalls += 1
                s.blocks += 1
            default:
                break
            }
            stats[name] = s
        }
        return stats
    }

    private func detailValue(_ key: String, in details: String) -> String {
        let prefix = "\(key)="
        for token in details.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }) {
            guard token.hasPrefix(prefix) else { continue }
            return String(token.dropFirst(prefix.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
        }
        return ""
    }

    /// Newest block-class event timestamp — used for new-alert detection.
    func latestBlockTimestamp() -> Date? {
        guard tableExists("audit_events") else { return nil }
        let rows = query("""
            SELECT timestamp FROM audit_events
            WHERE action LIKE '%block%' OR action LIKE '%reject%'
            ORDER BY timestamp DESC, rowid DESC LIMIT 1
            """)
        return DCDates.parse(rows.first?["timestamp"])
    }
}
