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

// doctor_cache.json as runtime 1.0.x writes it (schema 2: run outcome and
// repair records) and as older runtimes did (schema 1), against the TUI's
// tui/app.py::_doctor_cache_from_payload and DoctorCache.outcome_state.

import Foundation

@main
enum DoctorCacheTests {
    static func main() {
        legacyCacheStillReads()
        schemaTwoCarriesOutcomeAndRepairs()
        outcomeIsFailClosed()
        stalenessCoversFutureCaptures()
        print("DoctorCacheTests passed")
    }

    private static let now = DCDates.parse("2026-12-12T21:00:00Z")!

    private static func parse(_ json: String) -> DoctorCache {
        let object = try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        return DoctorCache.parse(object)
    }

    private static func schemaTwo(outcome: String = "healthy", exitCode: Int = 0, failed: Int = 0, warned: Int = 0,
                                  checks: String = "[]", repairSummary: String? = nil, repairs: String = "[]",
                                  capturedAt: String = "2026-12-12T20:58:00Z") -> String {
        let summary = repairSummary
            ?? #"{"planned":0,"applied":0,"failed":0,"blocked":0,"manual":0,"noop":0,"declined":0,"requires_confirmation":0}"#
        return """
        {"schema_version":2,"run_id":"run","mode":"Check","passive":false,"outcome":"\(outcome)","exit_code":\(exitCode),
         "passed":40,"failed":\(failed),"warned":\(warned),"skipped":2,
         "summary":{"passed":40,"failed":\(failed),"warned":\(warned),"skipped":2},
         "checks":\(checks),"repair_summary":\(summary),"repairs":\(repairs),"captured_at":"\(capturedAt)"}
        """
    }

    private static func legacyCacheStillReads() {
        let cache = parse(#"""
        {"passed":47,"failed":0,"warned":2,"skipped":9,"captured_at":"2026-08-12T13:13:19Z",
         "checks":[{"status":"warn","label":"Connector OTLP: claudecode","detail":"not exporting"},
                   {"status":"fail","label":"credential OPENAI_API_KEY","detail":"missing"},
                   {"status":"pass","label":"Sidecar API","detail":""}]}
        """#)
        expect(cache.schemaVersion == 1 && cache.cacheValid && !cache.isEmpty, "a schema-1 cache is valid")
        expect(cache.passed == 47 && cache.warned == 2 && cache.skipped == 9 && cache.checks.count == 3, "counts and checks are read")
        expect(cache.missingRequiredCredentials == ["OPENAI_API_KEY"] && cache.topFailures(3).map(\.status) == ["fail", "warn"],
               "credential checks and the fail-then-warn order are unchanged")
        expect(cache.outcome.isEmpty && cache.repairSummaryParts.isEmpty, "schema 1 states no outcome and no repairs")
        expect(cache.outcomeState(now: now) == "failed", "a failed check fails the run")
        expect(parse(#"{"passed":3,"failed":0,"warned":0,"skipped":0,"captured_at":"2026-12-12T20:59:00Z","checks":[]}"#)
            .outcomeState(now: now) == "", "a clean schema-1 run has nothing to report")
        expect(DoctorCache().isEmpty && DoctorCache.parse([:]).cacheValid == false, "an empty object is not a valid cache")
    }

    private static func schemaTwoCarriesOutcomeAndRepairs() {
        let healthy = parse(schemaTwo())
        expect(healthy.schemaVersion == 2 && healthy.cacheValid && healthy.mode == "check" && healthy.outcome == "healthy",
               "schema 2 fields are read")
        expect(healthy.outcomeState(now: now) == "healthy" && healthy.passed == 40 && healthy.skipped == 2, "a healthy run")

        let repaired = parse(schemaTwo(
            outcome: "failed", exitCode: 1,
            repairSummary: #"{"planned":1,"applied":2,"failed":1,"blocked":0,"manual":0,"noop":1,"declined":0,"requires_confirmation":1}"#,
            repairs: #"[{"state":"applied"},{"state":"applied"},{"state":"Failed"},{"state":"blocked"},{"state":"noop"},{"state":"requires_confirmation"},{"state":"applicable"}]"#
        ))
        expect(repaired.repairCount("applied") == 2 && repaired.repairCount("failed") == 1 && repaired.repairCount("applicable") == 1,
               "repair counts come from the summary")
        expect(repaired.repairCount("blocked") == 1, "a repair record the summary missed still counts")
        expect(repaired.repairSummaryParts == ["2 applied", "1 failed", "1 blocked", "1 awaiting approval", "1 planned", "1 no-op"],
               "the Repairs line is in the TUI's order: \(repaired.repairSummaryParts)")
        expect(repaired.outcomeState(now: now) == "failed" && repaired.failed == 0,
               "a failed repair fails a run whose health checks all passed")
        expect(repaired.repairCount("unknown") == 0, "unknown states count nothing")
    }

    private static func outcomeIsFailClosed() {
        expect(parse(schemaTwo(outcome: "warning", warned: 0)).outcomeState(now: now) == "warning", "a stated warning")
        expect(parse(schemaTwo(outcome: "healthy", warned: 1,
                               checks: #"[{"status":"warn","label":"x","detail":""}]"#)).outcomeState(now: now) == "warning",
               "a warning check outranks a healthy outcome")
        expect(parse(schemaTwo(outcome: "healthy", exitCode: 1)).outcomeState(now: now) == "failed", "a non-zero exit code is a failure")
        expect(parse(schemaTwo(outcome: "")).outcomeState(now: now) == "warning", "schema 2 without an outcome is not a clean run")
        expect(parse(schemaTwo(outcome: "healthy", checks: #"[{"status":"mystery","label":"x","detail":""}]"#))
            .outcomeState(now: now) == "warning", "an unknown check status is not healthy")
        expect(parse(schemaTwo(repairs: #"[{"state":"teleported"}]"#)).outcomeState(now: now) == "warning",
               "an unknown repair state is not healthy")
        let future = parse(schemaTwo().replacingOccurrences(of: #""schema_version":2"#, with: #""schema_version":3"#))
        expect(!future.cacheValid && future.outcomeState(now: now) == "warning", "a newer schema never restores the green state")
        let truncated = parse(#"{"schema_version":2,"outcome":"healthy","exit_code":0,"passed":1,"captured_at":"2026-12-12T20:59:00Z","checks":[]}"#)
        expect(!truncated.cacheValid && truncated.outcomeState(now: now) == "warning", "a schema-2 cache without its summary is invalid")
        expect(parse(schemaTwo(repairSummary: #"{"planned":1,"applied":0,"failed":0,"blocked":0,"manual":0,"noop":0,"declined":0,"requires_confirmation":0}"#))
            .outcomeState(now: now) == "warning", "a planned repair needs attention")
    }

    private static func stalenessCoversFutureCaptures() {
        var cache = DoctorCache()
        expect(cache.isStale(now: now), "a cache never captured is stale")
        cache.capturedAt = now.addingTimeInterval(-60)
        expect(!cache.isStale(now: now), "a minute-old cache is fresh")
        cache.capturedAt = now.addingTimeInterval(-16 * 60)
        expect(cache.isStale(now: now), "older than fifteen minutes is stale")
        cache.capturedAt = now.addingTimeInterval(4 * 60)
        expect(!cache.isStale(now: now), "small clock skew is tolerated")
        cache.capturedAt = now.addingTimeInterval(6 * 60)
        expect(cache.isStale(now: now), "a capture more than five minutes in the future is stale")
        expect(parse(schemaTwo(capturedAt: "2026-12-12T21:30:00Z")).outcomeState(now: now) == "warning",
               "a future-dated run is not a healthy one")
    }

    private static func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        if !condition {
            fputs("FAIL: \(message())\n", stderr)
            exit(1)
        }
    }
}
