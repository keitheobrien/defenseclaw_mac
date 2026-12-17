// Copyright 2026 Cisco Systems, Inc. and its affiliates
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One detection plane's state, as reported on every poll cycle.
///
/// Emitted whether the plane is up or down. If health were reported only while
/// a plane worked, a subscription that died would leave no trace, and absence
/// is the hardest thing to alert on.
struct AIRuntimePlane: Identifiable, Sendable, Hashable {
    var plane: String = ""
    var name: String = ""
    var available: Bool = false
    var running: Bool = false
    var mechanism: String = ""
    var reason: String = ""

    var id: String { plane }

    /// Short state word for a status chip.
    var badge: String {
        if running { return reason.isEmpty ? "up" : "partial" }
        if !isSelected { return "off" }
        return available ? "idle" : "blind"
    }

    var isSelected: Bool {
        let text = reason.lowercased()
        return !text.contains("not selected") && !text.contains("enable_host_plane")
    }

    /// runtime_state.plane_fix, with a fallback for a CLI without Permissions.
    var guidance: String {
        if running && reason.isEmpty { return "" }
        if plane == "c" && !running {
            return "Agent actions is optional. It needs an elevated gateway and macOS Endpoint Security access."
        }
        if !isSelected { return "Enable inference and egress to monitor this activity." }
        let sockets = ["lsof", "connection table"].contains { reason.localizedCaseInsensitiveContains($0) }
        if sockets { return "Review socket access, then poll again." }
        if !available || running || ["eslogger", "full disk", "privilege", "permission", "tcc"].contains(where: { reason.localizedCaseInsensitiveContains($0) }) {
            return "Review host permissions for this monitor."
        }
        return "This monitor is idle. Check the next poll."
    }

    /// One line an operator can act on. A blind or idle plane always states
    /// why, because a plane rendering as silence is indistinguishable from a
    /// clean host.
    var summary: String {
        if running {
            let via = mechanism.isEmpty ? "unknown mechanism" : mechanism
            return reason.isEmpty ? "\(name): up via \(via)" : "\(name): partial via \(via) — \(reason)"
        }
        let detail = reason.isEmpty ? "no reason reported" : reason
        if !isSelected { return "\(name): off — \(detail)" }
        return available
            ? "\(name): available but not running — \(detail)"
            : "\(name): unavailable — \(detail)"
    }
}

/// What the discovery inventory had to say about one runtime finding.
struct AIRuntimeCorrelation: Sendable, Hashable {
    var verdict: String = ""
    var reason: String = ""
    var matchedSignalIDs: [String] = []
    var categories: [String] = []

    /// A complete scan that explains none of this. The more interesting
    /// reading, not the neutral one.
    var isUnaccounted: Bool { verdict.caseInsensitiveCompare("unaccounted") == .orderedSame }
    /// There was no usable inventory. Never spent as evidence or exoneration.
    var isUnobserved: Bool { verdict.caseInsensitiveCompare("unobserved") == .orderedSame }
}

/// One weighted signal contributing to a finding.
struct AIRuntimeSignal: Identifiable, Sendable, Hashable {
    var signalID: String = ""
    var title: String = ""
    var detail: String = ""
    var weight: Int = 0

    var id: String { signalID + "|" + detail }
}

/// One attributed egress peer.
struct AIRuntimeProvider: Identifiable, Sendable, Hashable {
    var hostname: String = ""
    var address: String = ""
    var port: Int = 0
    var category: String = ""
    var confidence: Double = 0
    var attributionSource: String = ""

    /// The port is part of the identity, not decoration.
    ///
    /// `AIRuntimeView` renders providers with an identity-based `ForEach`, so
    /// two peers that share a hostname and address but differ in port would
    /// collide and render as one -- which is exactly the shape a local model
    /// server on two ports, or one host reached over both 443 and a proxy
    /// port, produces.
    var id: String { "\(hostname)|\(address)|\(port)" }
}

/// One scored runtime finding.
struct AIRuntimeFinding: Identifiable, Sendable, Hashable {
    var findingID: String = ""
    var pid: Int = 0
    var process: String = ""
    var cmdline: String = ""
    var user: String = ""
    var agentName: String = ""
    var score: Int = 0
    var severity: String = "info"
    var signals: [AIRuntimeSignal] = []
    var providers: [AIRuntimeProvider] = []
    var correlation = AIRuntimeCorrelation()
    var firstSeen: Date?
    var lastSeen: Date?

    var id: String { findingID.isEmpty ? "\(pid)-\(process)" : findingID }

    /// Worst first.
    var severityRank: Int {
        switch severity.lowercased() {
        case "critical": return 0
        case "high": return 1
        case "medium": return 2
        case "low": return 3
        default: return 4
        }
    }

    /// The observed sequence, when this finding is a chain.
    ///
    /// Rendered as a sequence rather than a set because the order is the
    /// finding: reading a credential is a lead, and reading a credential then
    /// minting an identity then uploading is an incident.
    var chain: String {
        signals.first { $0.signalID == "agent_kill_chain" }?.detail ?? ""
    }

    var providerSummary: String {
        providers.isEmpty ? "—" : providers.map(\.hostname).joined(separator: ", ")
    }
}

/// Agent runtime visibility (Plane D, runtime 1.0.13): which agent runtimes
/// the last poll observed (`runtime_visibility` of GET /api/v1/ai-usage/runtime,
/// sensor.RuntimeVisibility). Only the counts are kept.
struct AIRuntimeVisibility: Sendable, Hashable {
    var observed: Int = 0
    var entered: Int = 0
    var left: Int = 0
    var partial: Bool = false

    /// The CLI's coverage line (cmd_agent._render_coverage).
    var summary: String {
        "runtime visibility: \(observed) observed, \(entered) newly observed, \(left) left"
            + (partial ? " (partial coverage)" : "")
    }
}

/// The Runtime panel's CLI commands (runtime_state.RuntimePanelModel.command_for).
enum AIRuntimeCommands {
    /// Enable the user-level inference and egress planes. The host plane
    /// (Endpoint Security) stays an explicit opt-in: without
    /// `--no-enable-host-plane` the CLI keeps an earlier host-plane choice
    /// (cmd_agent._runtime_host_plane_requested), so one click here could
    /// turn the privileged plane back on.
    static let enable = ["agent", "discovery", "runtime", "enable", "--yes", "--no-enable-host-plane"]
}

/// The runtime-plane snapshot.
///
/// Coverage travels with the findings rather than in a separate call, because
/// a reader who sees only the finding count cannot tell a quiet host from a
/// blind sensor.
struct AIRuntimeSnapshot: Sendable {
    var enabled: Bool = false
    var scannedAt: Date?
    var findings: [AIRuntimeFinding] = []
    var planes: [AIRuntimePlane] = []
    var processesObserved: Int = 0
    var processesSkipped: Int = 0
    var connectionsObserved: Int = 0
    var connectionsUnattributed: Int = 0
    var degraded: Bool = false
    var degradedReasons: [String] = []
    /// Present only when the gateway reports Plane D (runtime 1.0.13+).
    var runtimeVisibility: AIRuntimeVisibility?
    /// Host-plane kernel events attributed to AI agents, and those of other
    /// processes the sensor ignored (`host_plane_observations` / `_gated`).
    var hostPlaneObservations: Int = 0
    var hostPlaneGated: Int = 0

    /// True when the one-click Enable Runtime action would change config
    /// (runtime_state.RuntimePanelModel.needs_enable): the runtime is off, or
    /// a plane other than the host plane is not running because it is not
    /// selected.
    var needsEnable: Bool {
        if !enabled { return true }
        return planes.contains { $0.plane != "c" && !$0.running && !$0.isSelected }
    }

    /// Share of observed connections with no attributable owner. On an
    /// unprivileged POSIX host this is how much of the machine's egress cannot
    /// be named.
    var unattributedShare: Double {
        guard connectionsObserved > 0 else { return 0 }
        return min(1, max(0, Double(connectionsUnattributed) / Double(connectionsObserved)))
    }

    /// The one-line coverage statement shown beside the finding count.
    var coverageSummary: String {
        var parts = ["\(processesObserved) processes"]
        if processesSkipped > 0 { parts.append("\(processesSkipped) partial") }
        parts.append("\(connectionsObserved) connections")
        if connectionsUnattributed > 0 { parts.append("\(connectionsUnattributed) unattributed") }
        // The TUI's Runtime body (app._runtime_body_text): what the host plane saw.
        if hostPlaneObservations > 0 || hostPlaneGated > 0 {
            parts.append("\(hostPlaneObservations) kernel events from AI agents (\(hostPlaneGated) from other processes ignored)")
        }
        return parts.joined(separator: ", ")
    }

    /// Mirrors the selected runtime's RuntimePanelModel health states.
    var healthState: String {
        if !enabled { return "off" }
        if scannedAt == nil { return "waiting" }
        if degraded {
            if !degradedReasons.isEmpty && degradedReasons.allSatisfy({ $0.contains(" partially covered:") }) {
                return "partial"
            }
            return "degraded"
        }
        return "healthy"
    }

    var healthLabel: String {
        switch healthState {
        case "off": return "OFF"
        case "waiting": return "STARTING"
        case "partial": return "WATCHING"
        case "degraded": return "DEGRADED"
        default: return "HEALTHY"
        }
    }

    /// A successful HTTP response alone is not evidence of coverage.
    var fullCoverage: Bool {
        let selected = planes.filter(\.isSelected)
        return healthState == "healthy" && !selected.isEmpty && selected.allSatisfy { $0.badge == "up" }
    }

    var coverageExplanation: String {
        if !enabled { return "Runtime monitoring is off." }
        if scannedAt == nil { return "Waiting for the first poll. Refresh reads stored results. Poll now starts a new check." }
        if fullCoverage { return "All selected monitors are running." }
        if !planes.contains(where: { $0.running }) { return "No monitor reported running. This poll cannot rule out activity." }
        return "Coverage is limited. Activity outside the monitored scope may be missing."
    }

    var needsInventoryScan: Bool {
        enabled && scannedAt != nil && findings.contains { $0.correlation.isUnobserved }
    }

    var planesNotRunning: [AIRuntimePlane] { planes.filter { !$0.running } }
}

/// Decoding helpers.
///
/// Deliberately tolerant: an older gateway that omits a field yields the zero
/// value rather than an error, because an app that fails to render on version
/// skew is worse than one that renders less.
enum AIRuntimeDecoding {
    private static func unique<T: Identifiable>(_ rows: [T]) -> [T] {
        var seen = Set<T.ID>()
        return rows.prefix(1000).filter { seen.insert($0.id).inserted }
    }

    private static func displayText(_ value: String) -> String {
        DisplayRedaction.text(value)
    }

    static func snapshot(from json: Any?) -> AIRuntimeSnapshot {
        guard let dict = json as? [String: Any] else { return AIRuntimeSnapshot() }
        var snapshot = AIRuntimeSnapshot()
        snapshot.enabled = (dict["enabled"] as? Bool) ?? false
        snapshot.scannedAt = DCDates.parse(dict["scanned_at"])
        snapshot.processesObserved = (dict["processes_observed"] as? Int) ?? 0
        snapshot.processesSkipped = (dict["processes_skipped"] as? Int) ?? 0
        snapshot.connectionsObserved = (dict["connections_observed"] as? Int) ?? 0
        snapshot.connectionsUnattributed = (dict["connections_unattributed"] as? Int) ?? 0
        snapshot.hostPlaneObservations = max(0, (dict["host_plane_observations"] as? Int) ?? 0)
        snapshot.hostPlaneGated = max(0, (dict["host_plane_gated"] as? Int) ?? 0)
        snapshot.degraded = (dict["degraded"] as? Bool) ?? false
        snapshot.degradedReasons = (dict["degraded_reasons"] as? [Any])?
            .compactMap { $0 as? String } ?? []
        snapshot.planes = unique(((dict["planes"] as? [Any]) ?? []).compactMap(plane))
        if let visibility = dict["runtime_visibility"] as? [String: Any] {
            snapshot.runtimeVisibility = AIRuntimeVisibility(
                observed: (visibility["observed"] as? [Any])?.count ?? 0,
                entered: (visibility["entered"] as? [Any])?.count ?? 0,
                left: (visibility["left"] as? [Any])?.count ?? 0,
                partial: (visibility["partial"] as? Bool) ?? false
            )
        }
        snapshot.findings = unique(((dict["findings"] as? [Any]) ?? [])
            .compactMap(finding)
            .sorted { lhs, rhs in
                if lhs.severityRank != rhs.severityRank { return lhs.severityRank < rhs.severityRank }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.process < rhs.process
            })
        return snapshot
    }

    static func plane(_ raw: Any) -> AIRuntimePlane? {
        guard let dict = raw as? [String: Any] else { return nil }
        var plane = AIRuntimePlane()
        plane.plane = (dict["plane"] as? String) ?? ""
        plane.name = (dict["name"] as? String) ?? plane.plane
        plane.available = (dict["available"] as? Bool) ?? false
        plane.running = (dict["running"] as? Bool) ?? false
        plane.mechanism = (dict["mechanism"] as? String) ?? ""
        plane.reason = displayText((dict["reason"] as? String) ?? "")
        return plane
    }

    static func finding(_ raw: Any) -> AIRuntimeFinding? {
        guard let dict = raw as? [String: Any] else { return nil }
        var finding = AIRuntimeFinding()
        finding.findingID = (dict["finding_id"] as? String) ?? ""
        finding.pid = (dict["pid"] as? Int) ?? 0
        finding.process = (dict["process"] as? String) ?? ""
        finding.cmdline = displayText((dict["cmdline"] as? String) ?? "")
        finding.user = (dict["user"] as? String) ?? ""
        finding.agentName = (dict["agent_name"] as? String) ?? ""
        finding.score = (dict["score"] as? Int) ?? 0
        finding.severity = (dict["severity"] as? String) ?? "info"
        finding.firstSeen = DCDates.parse(dict["first_seen"])
        finding.lastSeen = DCDates.parse(dict["last_seen"])
        finding.signals = unique(((dict["signals"] as? [Any]) ?? []).compactMap { entry in
            guard let signal = entry as? [String: Any] else { return nil }
            return AIRuntimeSignal(
                signalID: (signal["id"] as? String) ?? "",
                title: (signal["title"] as? String) ?? "",
                detail: displayText((signal["detail"] as? String) ?? ""),
                weight: (signal["weight"] as? Int) ?? 0
            )
        })
        finding.providers = unique(((dict["providers"] as? [Any]) ?? []).compactMap { entry in
            guard let provider = entry as? [String: Any] else { return nil }
            return AIRuntimeProvider(
                hostname: (provider["hostname"] as? String) ?? "",
                address: (provider["address"] as? String) ?? "",
                port: (provider["port"] as? Int) ?? 0,
                category: (provider["category"] as? String) ?? "",
                confidence: (provider["confidence"] as? Double) ?? 0,
                attributionSource: (provider["attribution_source"] as? String) ?? ""
            )
        })
        if let correlation = dict["correlation"] as? [String: Any] {
            finding.correlation = AIRuntimeCorrelation(
                verdict: (correlation["verdict"] as? String) ?? "",
                reason: displayText((correlation["reason"] as? String) ?? ""),
                matchedSignalIDs: (correlation["matched_signal_ids"] as? [Any])?
                    .compactMap { $0 as? String } ?? [],
                categories: (correlation["categories"] as? [Any])?
                    .compactMap { $0 as? String } ?? []
            )
        }
        return finding
    }
}
