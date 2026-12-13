import Darwin
import Foundation
import SQLite3

enum ConfigStore {
    static let auditDBURL = URL(fileURLWithPath: "/dev/null")
}

@main
enum AlertQueueProjectionTests {
    static func main() async {
        await currentSchemaExcludesAcknowledgedAndNonFindingRows()
        await legacySchemaRemainsReadable()
        await reopensAfterSamePathReplacement()
        await dropsStaleHandleWhilePathIsMissing()
        await walDatabaseStaysReadableWhileTheGatewayIsStopped()
        print("AlertQueueProjectionTests passed")
    }

    /// The gateway's audit.db is WAL-mode and loses its -wal/-shm sidecars
    /// on a clean stop. macOS's libsqlite3 cannot read such a file through a
    /// plain read-only handle; the store reads it as it stands, and picks up
    /// what a writer that came and went (a CLI command) left behind.
    private static func walDatabaseStaysReadableWhileTheGatewayIsStopped() async {
        expect(!AuditStore.needsImmutableOpen(header: nil, walExists: false), "no header, no special open")
        var rollback = Data(count: 20); rollback[18] = 1; rollback[19] = 1
        var wal = Data(count: 20); wal[18] = 2; wal[19] = 2
        expect(!AuditStore.needsImmutableOpen(header: rollback, walExists: false), "a rollback-journal database opens normally")
        expect(AuditStore.needsImmutableOpen(header: wal, walExists: false), "WAL mode without a -wal file")
        expect(!AuditStore.needsImmutableOpen(header: wal, walExists: true), "a live -wal means a writer: open normally")
        expect(!AuditStore.needsImmutableOpen(header: Data(count: 10), walExists: false), "a short file")

        let url = temporaryDatabaseURL("wal-stopped")
        defer {
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        // The runtime's SQLite removes the sidecars when its last connection
        // closes. macOS's keeps a checkpointed -wal by default, so this test
        // checkpoints and removes them itself to stand in for a gateway stop.
        func stopWriter() {
            execute(url, "PRAGMA wal_checkpoint(TRUNCATE);")
            for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
        }
        execute(url, "PRAGMA journal_mode=WAL;")
        createSingleAlertDatabase(url, id: "first")
        stopWriter()
        expect(!FileManager.default.fileExists(atPath: url.path + "-wal"), "no sidecars, as after a gateway stop")

        let store = AuditStore(url: url)
        let first = await store.alertQueueEvents(limit: 500)
        expect(first.map(\.id) == ["first"], "a stopped gateway's WAL database is still read")
        expect(!FileManager.default.fileExists(atPath: url.path + "-wal") && !FileManager.default.fileExists(atPath: url.path + "-shm"),
               "reading creates no sidecars and never writes")

        // A CLI command writes an audit row and exits: no sidecars before or after.
        execute(url, "INSERT INTO audit_events (id, timestamp, action, target, actor, details, severity, run_id, structured_json, connector) VALUES ('second', '2026-07-22T12:10:00Z', 'scan-finding', '', '', '', 'HIGH', '', '', '');")
        stopWriter()
        // The size or the modification time moved; make sure of it on a coarse clock.
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        let second = await store.alertQueueEvents(limit: 500)
        expect(Set(second.map(\.id)) == ["first", "second"], "the same store sees rows written after it first read")
    }

    private static func currentSchemaExcludesAcknowledgedAndNonFindingRows() async {
        let url = temporaryDatabaseURL("current")
        defer { try? FileManager.default.removeItem(at: url) }
        execute(url, """
            CREATE TABLE audit_events (
                id TEXT, timestamp TEXT, action TEXT, target TEXT, actor TEXT,
                details TEXT, severity TEXT, run_id TEXT, structured_json TEXT,
                connector TEXT, bucket TEXT, event_name TEXT
            );
            CREATE TABLE alert_acknowledgement_projection (alert_id TEXT);
            INSERT INTO audit_events VALUES
                ('active', '2026-07-22T12:00:00Z', 'scan', '', '', '', 'HIGH', '', '', '', NULL, NULL),
                ('observed', '2026-07-22T12:01:00Z', 'scan', '', '', '', 'HIGH', '', '', '', 'security.finding', 'finding.observed'),
                ('acked', '2026-07-22T12:02:00Z', 'scan', '', '', '', 'HIGH', '', '', '', NULL, NULL),
                ('telemetry', '2026-07-22T12:03:00Z', 'scan', '', '', '', 'HIGH', '', '', '', 'telemetry', 'span.received'),
                ('warning', '2026-07-22T12:04:00Z', 'scan', '', '', '', 'WARNING', '', '', '', NULL, NULL),
                ('dismissed', '2026-07-22T12:05:00Z', 'dismiss-alert', '', '', '', 'HIGH', '', '', '', NULL, NULL);
            INSERT INTO alert_acknowledgement_projection VALUES ('acked');
            """)

        let rows = await AuditStore(url: url).alertQueueEvents(limit: 500)
        expect(Set(rows.map(\.id)) == ["active", "observed"], "v8 queue matches the canonical active projection")
    }

    private static func legacySchemaRemainsReadable() async {
        let url = temporaryDatabaseURL("legacy")
        defer { try? FileManager.default.removeItem(at: url) }
        execute(url, """
            CREATE TABLE audit_events (
                id TEXT, timestamp TEXT, action TEXT, target TEXT, actor TEXT,
                details TEXT, severity TEXT, run_id TEXT, structured_json TEXT,
                connector TEXT
            );
            INSERT INTO audit_events VALUES
                ('legacy', '2026-07-22T12:00:00Z', 'scan-finding', '', '', '', 'HIGH', '', '', '');
            """)

        let rows = await AuditStore(url: url).alertQueueEvents(limit: 500)
        expect(rows.map(\.id) == ["legacy"], "legacy queue remains available without v8 projection columns")
    }

    private static func reopensAfterSamePathReplacement() async {
        let url = temporaryDatabaseURL("replace-live")
        let replacement = temporaryDatabaseURL("replace-new")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: replacement)
        }
        createSingleAlertDatabase(url, id: "old")
        createSingleAlertDatabase(replacement, id: "new")

        let store = AuditStore(url: url)
        let originalRows = await store.alertQueueEvents()
        expect(originalRows.map(\.id) == ["old"], "fixture opens the original inode")
        expect(rename(replacement.path, url.path) == 0, "fixture atomically replaces audit.db")
        let replacementRows = await store.alertQueueEvents()
        expect(
            replacementRows.map(\.id) == ["new"],
            "the same AuditStore instance reopens a replaced database"
        )
    }

    private static func dropsStaleHandleWhilePathIsMissing() async {
        let url = temporaryDatabaseURL("missing")
        defer { try? FileManager.default.removeItem(at: url) }
        createSingleAlertDatabase(url, id: "before")

        let store = AuditStore(url: url)
        let beforeRows = await store.alertQueueEvents()
        expect(beforeRows.map(\.id) == ["before"], "fixture opens before removal")
        try? FileManager.default.removeItem(at: url)
        let missingRows = await store.alertQueueEvents()
        expect(missingRows.isEmpty, "a missing path cannot serve stale rows")

        createSingleAlertDatabase(url, id: "after")
        let afterRows = await store.alertQueueEvents()
        expect(
            afterRows.map(\.id) == ["after"],
            "the store reopens when audit.db returns"
        )
    }

    private static func createSingleAlertDatabase(_ url: URL, id: String) {
        execute(url, """
            CREATE TABLE audit_events (
                id TEXT, timestamp TEXT, action TEXT, target TEXT, actor TEXT,
                details TEXT, severity TEXT, run_id TEXT, structured_json TEXT,
                connector TEXT
            );
            INSERT INTO audit_events VALUES
                ('\(id)', '2026-07-22T12:00:00Z', 'scan', '', '', '', 'HIGH', '', '', '');
            """)
    }

    private static func temporaryDatabaseURL(_ suffix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DefenseClaw-alert-queue-\(suffix)-\(UUID().uuidString).db")
    }

    private static func execute(_ url: URL, _ sql: String) {
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            fatalError("could not create test database")
        }
        defer { sqlite3_close(database) }
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &error) == SQLITE_OK else {
            let detail = error.map { String(cString: $0) } ?? "unknown SQLite error"
            sqlite3_free(error)
            fatalError(detail)
        }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
