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

// Retained LLM-judge history — a port of the runtime's
// cli/defenseclaw/tui/services/judge_history.py and
// tui/screens/judge_history.py (the TUI's `J` key on Logs → Verdicts).
//
// The gateway writes judge bodies to `observability.local.judge_bodies_path`
// (default <data_dir>/judge_bodies.db), while an install upgraded across the
// v8 forensic-store cutover can still hold older rows in the audit database.
// The app is a read-only consumer of both: authoritative rows win by stable
// id, legacy-only rows stay visible, and the result is ordered as the Go
// cutover reader orders it. The rows are read by AuditStore
// (judgeResponseRecords) through its read-only open path; this file is the
// pure half: path resolution, ordering, merging and the detail rows.

import Foundation

struct JudgeResponse: Identifiable, Sendable, Equatable {
    var stableID: String
    var timestamp: String
    var kind: String
    var direction: String
    var action: String
    var severity: String
    var latencyMs: String
    var inspectedModel: String
    var model: String
    var requestID: String
    var traceID: String
    var runID: String
    var inputHash: String
    /// "" when the row has no confidence; a 0.0 verdict is a real signal.
    var confidence: String
    var failClosedApplied: Bool
    var promptTemplateID: String
    var parseError: String
    var raw: String
    /// Position in the merged result; rows of an older store may have no id.
    var index: Int = 0

    var id: String { stableID.isEmpty ? "row-\(index)" : stableID }

    init(record: [String: String]) {
        func text(_ key: String) -> String { record[key] ?? "" }
        stableID = text("id").trimmingCharacters(in: .whitespacesAndNewlines)
        timestamp = text("timestamp")
        kind = text("kind")
        direction = text("direction")
        action = text("action")
        severity = text("severity")
        latencyMs = text("latency_ms")
        inspectedModel = text("inspected_model")
        model = text("model")
        requestID = text("request_id")
        traceID = text("trace_id")
        runID = text("run_id")
        inputHash = text("input_hash")
        confidence = text("confidence")
        let failClosed = text("fail_closed_applied").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        failClosedApplied = !["", "0", "false"].contains(failClosed)
        promptTemplateID = text("prompt_template_id")
        parseError = text("parse_error")
        raw = text("raw")
    }
}

struct JudgeHistoryResult: Sendable, Equatable {
    var rows: [JudgeResponse] = []
    /// A user-facing reason the history is empty or unreadable, else "".
    var error = ""
}

enum JudgeHistory {
    static let defaultLimit = 20
    static let unavailableMessage =
        "Judge history is unavailable; configure observability.local.judge_bodies_path or audit_db."
    static let uninitializedMessage = "judge_responses table is not initialized yet."
    /// tui/screens/judge_history.py::JudgeHistoryScreen._body.
    static let emptyMessage =
        "No judge responses persisted yet.\nEnsure guardrail.retain_judge_bodies is on and traffic has been inspected."

    /// judge_history.py::resolve_judge_history_paths — the judge-bodies store
    /// (`observability.local.judge_bodies_path`, else <data_dir>/judge_bodies.db)
    /// and the legacy audit database (`observability.local.path`, else the
    /// installation's audit database). The caller passes the two configured
    /// values, or nil for both when the config's sandbox block has the wrong
    /// shape for its config_version: the runtime refuses such a file, so no
    /// reader uses a value from it (judge_history.py::_config_mapping).
    static func resolvePaths(
        judgeBodiesPath: String?, localPath: String?, dataDirectory: URL, auditDBURL: URL
    ) -> (authoritative: URL, legacy: URL) {
        func configured(_ value: String?) -> URL? {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            let expanded = NSString(string: text).expandingTildeInPath
            let url = expanded.hasPrefix("/")
                ? URL(fileURLWithPath: expanded, isDirectory: false)
                : dataDirectory.appendingPathComponent(expanded, isDirectory: false)
            return url.standardizedFileURL
        }
        return (
            configured(judgeBodiesPath) ?? dataDirectory.appendingPathComponent("judge_bodies.db", isDirectory: false),
            configured(localPath) ?? auditDBURL
        )
    }

    /// judge_history.py::_timestamp_unix_nano — nanoseconds since the epoch
    /// for an RFC 3339 timestamp or Go's default time text
    /// ("2006-01-02 15:04:05.999999999 -0700 MST"); Int64.min when neither.
    static func unixNano(_ value: String) -> Int64 {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let characters = Array(text.utf8)
        func digits(_ start: Int, _ count: Int) -> Int? {
            guard start >= 0, start + count <= characters.count else { return nil }
            var out = 0
            for index in start..<(start + count) {
                let byte = characters[index]
                guard byte >= 48, byte <= 57 else { return nil }
                out = out * 10 + Int(byte - 48)
            }
            return out
        }
        // yyyy-mm-dd, then "T" or a space, then hh:mm:ss.
        guard characters.count >= 19,
              let year = digits(0, 4), characters[4] == 45, let month = digits(5, 2), characters[7] == 45,
              let day = digits(8, 2), characters[10] == 84 || characters[10] == 116 || characters[10] == 32,
              let hour = digits(11, 2), characters[13] == 58, let minute = digits(14, 2), characters[16] == 58,
              let second = digits(17, 2),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61
        else { return Int64.min }
        var index = 19
        var nanos = 0
        if index < characters.count, characters[index] == 46 || characters[index] == 44 {
            index += 1
            var count = 0
            while index < characters.count, characters[index] >= 48, characters[index] <= 57 {
                if count < 9 {
                    nanos = nanos * 10 + Int(characters[index] - 48)
                    count += 1
                }
                index += 1
            }
            guard count > 0 else { return Int64.min }
            for _ in count..<9 { nanos *= 10 }
        }
        if index < characters.count, characters[index] == 32 { index += 1 } // Go: " -0700 MST"
        var offsetSeconds = 0
        if index < characters.count {
            let sign = characters[index]
            if sign == 90 || sign == 122 { // Z
                index += 1
            } else if sign == 43 || sign == 45 {
                guard let hours = digits(index + 1, 2) else { return Int64.min }
                var minutesStart = index + 3
                if minutesStart < characters.count, characters[minutesStart] == 58 { minutesStart += 1 }
                guard let minutes = digits(minutesStart, 2), hours < 24, minutes < 60 else { return Int64.min }
                offsetSeconds = (hours * 3600 + minutes * 60) * (sign == 45 ? -1 : 1)
                index = minutesStart + 2
            } else {
                return Int64.min
            }
            // Only Go's zone abbreviation may follow.
            if index < characters.count {
                guard characters[index] == 32,
                      characters[(index + 1)...].allSatisfy({ ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) }),
                      index + 1 < characters.count
                else { return Int64.min }
            }
        }
        // Days from the civil date (proleptic Gregorian), no calendar object.
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        let seconds = Int64(days) * 86_400 + Int64(hour * 3600 + minute * 60 + second) - Int64(offsetSeconds)
        let (scaled, overflow) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        return overflow ? Int64.min : scaled &+ Int64(nanos)
    }

    /// judge_history.py::read_judge_response_history, the merge half. Each
    /// source is the rows one store returned; `authoritative` marks the
    /// judge-bodies store. A row whose id an earlier source already gave is
    /// dropped (sources arrive authoritative first), then the newest `limit`
    /// rows are kept, ordered by instant, id, source and position
    /// (judge_history.py::_history_sort_key).
    static func merge(sources: [(authoritative: Bool, rows: [[String: String]])], limit: Int = defaultLimit) -> [JudgeResponse] {
        struct Entry {
            var response: JudgeResponse
            var nanos: Int64
            var priority: Int
            var sequence: Int
        }
        var seen = Set<String>()
        var entries: [Entry] = []
        var sequence = 0
        for source in sources {
            for record in source.rows {
                let response = JudgeResponse(record: record)
                if !response.stableID.isEmpty, !seen.insert(response.stableID).inserted { continue }
                // The stores keep an integer instant beside the text; it is
                // exact where the text is not.
                let stored = record["timestamp_unix_nano"].flatMap { Int64($0) }
                entries.append(Entry(
                    response: response, nanos: stored ?? unixNano(response.timestamp),
                    priority: source.authoritative ? 1 : 0, sequence: sequence
                ))
                sequence += 1
            }
        }
        entries.sort { left, right in
            if left.nanos != right.nanos { return left.nanos > right.nanos }
            if left.response.stableID != right.response.stableID { return left.response.stableID > right.response.stableID }
            if left.priority != right.priority { return left.priority > right.priority }
            return left.sequence < right.sequence
        }
        let bounded = limit > 0 ? limit : defaultLimit
        return entries.prefix(bounded).enumerated().map { index, entry in
            var response = entry.response
            response.index = index
            return response
        }
    }

    /// tui/screens/judge_history.py::judge_response_detail_pairs — the
    /// labelled rows of one retained judge response.
    static func detailPairs(_ response: JudgeResponse) -> [(String, String)] {
        var pairs: [(String, String)] = [
            ("Timestamp", response.timestamp), ("Kind", response.kind), ("Direction", response.direction),
            ("Action", response.action), ("Severity", response.severity), ("Latency (ms)", response.latencyMs),
        ]
        func optional(_ label: String, _ value: String) {
            if !value.isEmpty { pairs.append((label, value)) }
        }
        optional("Inspected model", response.inspectedModel)
        optional("Judge model", response.model)
        optional("Request ID", response.requestID)
        optional("Trace ID", response.traceID)
        optional("Run ID", response.runID)
        optional("Input hash", response.inputHash)
        if !response.confidence.isEmpty {
            pairs.append(("Confidence", Double(response.confidence).map { String(format: "%.3f", $0) } ?? response.confidence))
        }
        if response.failClosedApplied { pairs.append(("Fail-closed", "yes")) }
        optional("Prompt template", response.promptTemplateID)
        optional("Parse error", response.parseError)
        return pairs
    }

    /// The outcome of reading every existing source, as the TUI reports it:
    /// no source at all is "unavailable"; a present store that cannot be
    /// read is an error, never an empty history; a store without the table
    /// yet is "not initialized".
    static func result(
        sources: [(authoritative: Bool, records: (rows: [[String: String]], hasTable: Bool)?, name: String)],
        limit: Int = defaultLimit
    ) -> JudgeHistoryResult {
        guard !sources.isEmpty else { return JudgeHistoryResult(error: unavailableMessage) }
        var readable: [(authoritative: Bool, rows: [[String: String]])] = []
        var initialized = false
        for source in sources {
            guard let records = source.records else {
                return JudgeHistoryResult(error: "Judge history could not be read from \(source.name).")
            }
            initialized = initialized || records.hasTable
            readable.append((source.authoritative, records.rows))
        }
        let rows = merge(sources: readable, limit: limit)
        if !rows.isEmpty || initialized { return JudgeHistoryResult(rows: rows) }
        return JudgeHistoryResult(error: uninitializedMessage)
    }
}
