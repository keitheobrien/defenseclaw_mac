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

// Reader for <data_dir>/doctor_cache.json — the cache `defenseclaw doctor`
// rewrites atomically at the end of every run. The TUI (and this app) never
// runs doctor automatically; the cache is the at-launch source for the DOCTOR
// box, the keys row, and the doctor-derived attention notices.

import Foundation

struct DoctorCache: Sendable, Equatable {
    struct Check: Sendable, Equatable, Identifiable {
        var status: String   // pass | fail | warn | skip
        var label: String
        var detail: String
        var id: String { "\(status)-\(label)" }
    }

    static let stalenessWindow: TimeInterval = 15 * 60
    /// overview_state.py DOCTOR_CLOCK_SKEW_TOLERANCE: a capture this far in
    /// the future is not a fresh run.
    static let clockSkewTolerance: TimeInterval = 5 * 60

    /// Schema-2 repair counts, kept apart from the health-check counts
    /// (overview_state.py::DoctorRepairSummary).
    struct RepairSummary: Sendable, Equatable {
        var planned = 0
        var applied = 0
        var failed = 0
        var blocked = 0
        var manual = 0
        var noop = 0
        var declined = 0
        var requiresConfirmation = 0
    }

    var capturedAt: Date?
    var passed = 0
    var failed = 0
    var warned = 0
    var skipped = 0
    var checks: [Check] = []
    /// 1 for the cache older runtimes wrote; 2 adds the run outcome and the
    /// repair records.
    var schemaVersion = 1
    var mode = ""
    /// "healthy" | "warning" | "failed" as the run stated it ("" on schema 1).
    var outcome = ""
    var exitCode = 0
    var repairSummary = RepairSummary()
    /// The `state` of each repair record, lowercased.
    var repairStates: [String] = []
    /// False when a field the schema requires is missing or malformed; the
    /// cache is then never read as a clean run.
    var cacheValid = true

    var isEmpty: Bool {
        capturedAt == nil && passed == 0 && failed == 0 && warned == 0
            && skipped == 0 && checks.isEmpty && outcome.isEmpty && exitCode == 0
            && repairSummaryParts.isEmpty && cacheValid
    }

    /// overview_state.py::DoctorCache.repair_count — the larger of the
    /// summary count and the matching repair records, so a truncated summary
    /// cannot hide a failed repair.
    func repairCount(_ state: String) -> Int {
        let summary: Int
        switch state {
        case "applicable": summary = repairSummary.planned
        case "applied": summary = repairSummary.applied
        case "failed": summary = repairSummary.failed
        case "blocked": summary = repairSummary.blocked
        case "manual": summary = repairSummary.manual
        case "noop": summary = repairSummary.noop
        case "declined": summary = repairSummary.declined
        case "requires_confirmation": summary = repairSummary.requiresConfirmation
        default: return 0
        }
        return max(summary, repairStates.filter { $0 == state }.count)
    }

    /// overview_state.py::DoctorCache.repair_summary_parts — "2 applied",
    /// "1 failed", … for the Doctor box's Repairs line.
    var repairSummaryParts: [String] {
        [("applied", "applied"), ("failed", "failed"), ("blocked", "blocked"), ("manual", "manual"),
         ("requires_confirmation", "awaiting approval"), ("declined", "declined"),
         ("applicable", "planned"), ("noop", "no-op")]
            .compactMap { state, label in
                let count = repairCount(state)
                return count > 0 ? "\(count) \(label)" : nil
            }
    }

    private static let knownRepairStates: Set<String> = [
        "applicable", "applied", "failed", "blocked", "manual", "noop", "declined", "requires_confirmation",
    ]

    /// overview_state.py::DoctorCache.outcome_state — the fail-closed overall
    /// state of the last run: "failed", "warning", "healthy", or "" for a
    /// schema-1 cache with nothing to report. A failed or blocked repair is a
    /// failed run even when every health check passed, and a schema the app
    /// does not know never restores the green state.
    func outcomeState(now: Date = Date()) -> String {
        let checkStates = Set(checks.map { $0.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        if exitCode != 0 || failed > 0 || checkStates.contains("fail")
            || repairCount("failed") > 0 || repairCount("blocked") > 0 {
            return "failed"
        }
        let stated = outcome.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if stated == "failed" { return "failed" }
        if !cacheValid || age(now: now) < -Self.clockSkewTolerance
            || repairStates.contains(where: { !Self.knownRepairStates.contains($0) })
            || checkStates.contains(where: { !["pass", "fail", "warn", "skip"].contains($0) }) {
            return "warning"
        }
        if stated == "warning" || warned > 0 || checkStates.contains("warn")
            || ["applicable", "manual", "requires_confirmation", "declined"].contains(where: { repairCount($0) > 0 }) {
            return "warning"
        }
        if stated == "healthy" { return [1, 2].contains(schemaVersion) ? "healthy" : "warning" }
        // Schema 2 requires an explicit outcome; a missing one is not proof
        // that the run succeeded.
        return schemaVersion >= 2 ? "warning" : ""
    }

    /// Negative when never captured (TUI age() returns -1s).
    func age(now: Date = Date()) -> TimeInterval {
        guard let capturedAt else { return -1 }
        return now.timeIntervalSince(capturedAt)
    }

    /// overview_state.py::DoctorCache.is_stale: older than 15 minutes, or
    /// captured more than 5 minutes in the future (a wrong clock, or a file
    /// copied from another machine).
    func isStale(now: Date = Date()) -> Bool {
        guard capturedAt != nil else { return true }
        let age = age(now: now)
        return age < -Self.clockSkewTolerance || age > Self.stalenessWindow
    }

    /// All fail checks (file order), then all warn checks, truncated.
    func topFailures(_ limit: Int) -> [Check] {
        let fails = checks.filter { $0.status == "fail" }
        let warns = checks.filter { $0.status == "warn" }
        return Array((fails + warns).prefix(limit))
    }

    /// Env-var names from failing "credential <NAME>" checks, in file order.
    var missingRequiredCredentials: [String] {
        checks.compactMap { check in
            guard check.status == "fail", check.label.hasPrefix("credential ") else { return nil }
            let name = String(check.label.dropFirst("credential ".count))
                .trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
    }

    /// TUI format_age: never / just now / Ns ago / Nm ago / Nh ago / Nd ago.
    func ageLabel(now: Date = Date()) -> String {
        guard capturedAt != nil else { return "never" }
        // Truncate before comparing (TUI int()) so sub-second clock skew
        // after a fresh run reads "just now", not "never".
        guard let seconds = DCSafeNumbers.intTruncating(age(now: now)) else { return "never" }
        if seconds < 0 { return "never" }
        if seconds < 30 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86_400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86_400)d ago"
    }

    /// Load <data_dir>/doctor_cache.json; nil when missing/unparseable
    /// (callers keep their previous value — TUI keeps last-good on error).
    static func load(dataDirectory: URL) -> DoctorCache? {
        let url = dataDirectory.appendingPathComponent("doctor_cache.json")
        guard let data = try? Data(contentsOf: url),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return parse(dict)
    }

    /// A non-negative JSON integer (a boolean is not a count).
    private static func count(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, !(value is String),
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue), number.intValue >= 0 else { return nil }
        return number.intValue
    }

    /// tui/app.py::_doctor_cache_from_payload — legacy and schema-2 cache
    /// payloads, without conflating repairs with health checks.
    static func parse(_ dict: [String: Any]) -> DoctorCache {
        var cache = DoctorCache()
        let rawSchema = dict["schema_version"]
        let schema = count(rawSchema).flatMap { $0 > 0 ? $0 : nil } ?? 1
        cache.schemaVersion = schema
        cache.capturedAt = DCDates.parse(dict["captured_at"])
        let summary = schema >= 2 ? (dict["summary"] as? [String: Any]) : nil
        func health(_ name: String) -> Int {
            count(summary?[name]) ?? count(dict[name]) ?? 0
        }
        cache.passed = health("passed")
        cache.failed = health("failed")
        cache.warned = health("warned")
        cache.skipped = health("skipped")
        let rawChecks = dict["checks"] as? [Any]
        cache.checks = (rawChecks ?? []).compactMap { item in
            guard let row = item as? [String: Any] else { return nil }
            return Check(
                status: (row["status"] as? String) ?? "",
                label: (row["label"] as? String) ?? "",
                detail: (row["detail"] as? String) ?? ""
            )
        }
        let repairSummary = dict["repair_summary"] as? [String: Any]
        func repair(_ name: String) -> Int { count(repairSummary?[name]) ?? 0 }
        cache.repairSummary = RepairSummary(
            planned: repair("planned"), applied: repair("applied"), failed: repair("failed"),
            blocked: repair("blocked"), manual: repair("manual"), noop: repair("noop"),
            declined: repair("declined"), requiresConfirmation: repair("requires_confirmation")
        )
        let rawRepairs = dict["repairs"] as? [Any]
        cache.repairStates = (rawRepairs ?? []).compactMap { item in
            (item as? [String: Any]).map {
                (($0["state"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
        }
        cache.mode = ((dict["mode"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        cache.outcome = ((dict["outcome"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawExit = dict["exit_code"]
        cache.exitCode = count(rawExit) ?? ((rawExit as? NSNumber).flatMap { $0 is Bool ? nil : $0.intValue } ?? 0)

        let healthFields = ["passed", "failed", "warned", "skipped"]
        let checksAreObjects = rawChecks != nil && rawChecks!.allSatisfy { $0 is [String: Any] }
        if schema >= 2 {
            let repairFields = ["planned", "applied", "failed", "blocked", "manual", "noop", "declined", "requires_confirmation"]
            cache.cacheValid = schema == 2
                && cache.capturedAt != nil
                && summary != nil && healthFields.allSatisfy { count(summary?[$0]) != nil }
                && repairSummary != nil && repairFields.allSatisfy { count(repairSummary?[$0]) != nil }
                && checksAreObjects
                && rawRepairs != nil && rawRepairs!.allSatisfy { ($0 as? [String: Any]) != nil }
                && cache.repairStates.count == rawRepairs!.count && !cache.repairStates.contains("")
                && ["healthy", "warning", "failed"].contains(cache.outcome)
                && [0, 1].contains(count(rawExit) ?? -1)
        } else {
            cache.cacheValid = rawSchema == nil
                && cache.capturedAt != nil
                && healthFields.allSatisfy { count(dict[$0]) != nil }
                && checksAreObjects
        }
        return cache
    }
}
