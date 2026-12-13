import Foundation

/// Release 1.0's canonical alert selection includes findings, non-allow
/// outcomes, health failures, and hook decisions, with agent attribution.
enum RuntimeV1Alerts {
    /// `alerts --json` keys carried as labelled facts, in the order the TUI's
    /// alert detail lists them (tui/panels/alerts.py::detail_pairs, then the
    /// agent facts of cmd_alerts.alert_agent_facts). The labels are the
    /// TUI's: other panels look facts up by "Decision" and "Sandbox".
    private static let factKeys: [(key: String, label: String)] = [
        ("rule", "Rule"), ("scanner", "Scanner"), ("decision", "Decision"), ("route", "Route"),
        ("location", "Location"), ("sandbox", "Sandbox"), ("path", "Path"), ("moved_to", "Moved To"),
        ("description", "Description"), ("next_step", "Next step"),
        ("user", "User"), ("agent_identity_id", "Agent"), ("agent_instance_id", "Instance"),
        ("session_id", "Session"),
    ]

    static func parse(_ output: String) -> [AuditEvent]? {
        guard let data = InventoryOutputParser.firstJSONArrayData(in: output),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              rows.count <= 500 else { return nil }
        var result: [AuditEvent] = []
        var seen = Set<String>()
        for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty, seen.insert(id).inserted,
                  let action = row["action"] as? String,
                  let timestamp = DCDates.parse(row["timestamp"]) else { return nil }
            func text(_ key: String) -> String { row[key] as? String ?? "" }
            var facts: [InventoryField] = []
            // alert_semantics.py::surface_label — a Claude Cowork call is a
            // Claude Code hook call on another surface.
            let surface = text("surface").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !surface.isEmpty {
                facts.append(InventoryField(label: "Surface", value: surfaceLabel(surface)))
            }
            for (key, label) in factKeys {
                guard let value = row[key], value is String || value is NSNumber else { continue }
                let rendered = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rendered.isEmpty { facts.append(InventoryField(label: label, value: rendered)) }
            }
            // cmd_alerts.alert_agent_facts: "0 (main agent)" / "N (sub-agent)".
            if let depth = (row["agent_depth"] as? NSNumber)?.intValue ?? Int(text("agent_depth")), depth >= 0 {
                facts.append(InventoryField(label: "Depth", value: depth > 0 ? "\(depth) (sub-agent)" : "0 (main agent)"))
            }
            // ERROR is actionable in the canonical queue; retain its label in
            // facts while mapping to the app's high-severity display bucket.
            let severity = text("severity").uppercased()
            let stored = text("target")
            let shown = coworkHookTarget(stored, surface: surface)
            result.append(AuditEvent(id: id, timestamp: timestamp, action: action,
                eventType: "runtime-alert", connector: text("connector"), target: shown,
                actor: text("actor"), details: text("details"), structuredJSON: "",
                severity: Severity.parseBucket(severity), runID: "",
                runtimeFacts: facts + [InventoryField(label: "Runtime severity", value: severity)],
                sessionID: text("session_id"),
                storedTarget: shown == stored ? "" : stored))
        }
        return result
    }

    /// alert_semantics.py::surface_label ("Cowork (Claude Code)").
    static func surfaceLabel(_ surface: String) -> String {
        surface == "cowork" ? "Cowork (Claude Code)" : surface
    }

    /// alert_semantics.py::cowork_hook_target — `claudecode:PreToolUse` reads
    /// `cowork:PreToolUse` for a Cowork call; any other surface keeps the
    /// target. `alerts --json` keeps the stored spelling and adds "surface".
    static func coworkHookTarget(_ target: String, surface: String) -> String {
        guard surface.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "cowork" else { return target }
        guard let colon = target.firstIndex(of: ":") else {
            return target.isEmpty ? "cowork" : "cowork \(target)"
        }
        let head = target[..<colon].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if head == "cowork" { return target }
        if head == "claudecode" { return "cowork:" + target[target.index(after: colon)...] }
        return "cowork \(target)"
    }
}
