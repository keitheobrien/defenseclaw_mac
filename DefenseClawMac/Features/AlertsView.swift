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

// Alerts panel (spec §9.2): unified findings with scope chips, multi-select,
// and the runtime's dispositions — acknowledge or dismiss exactly the chosen
// alerts (`defenseclaw alerts acknowledge|dismiss --id …`), each behind a
// confirmation that names them (tui/panels/alerts.py).

import SwiftUI
import Charts

/// The scope chips of the TUI's Alerts panel (tui/panels/alerts.py::
/// step_severity_scope): the default queue of actionable alerts, every
/// severity, or one severity.
enum AlertScope: String, CaseIterable, Identifiable {
    case actionable, all, critical, high, medium, low

    var id: String { rawValue }

    var title: String {
        switch self {
        case .actionable: "Actionable"
        case .all: "All"
        case .critical: "Critical"
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        }
    }

    var severity: Severity? {
        switch self {
        case .actionable, .all: nil
        case .critical: .critical
        case .high: .high
        case .medium: .medium
        case .low: .low
        }
    }
}

struct AlertsView: View {
    private static let alertSeverities: [Severity] = [.critical, .high, .medium, .low]

    /// A disposition waiting for its confirmation, with the rows it was
    /// offered for (the list may refresh while the dialog is open).
    private struct PendingDisposition: Identifiable {
        enum Kind { case acknowledge, dismissSelected, dismissFiltered, dismissAll }
        let id = UUID()
        var kind: Kind
        var rows: [AlertRow]
    }

    @Environment(AppState.self) private var appState
    @State private var search = ""
    @State private var scope: AlertScope = .actionable
    @State private var kindFilter: String = "all"
    @State private var selection = Set<String>()
    @State private var pending: PendingDisposition?
    @SceneStorage("alerts.columnCustomization") private var columnCustomization: TableColumnCustomization<AlertRow>
    @State private var findingDetails: [ScanFindingEvent] = []
    @State private var findingHistory: [AuditEvent] = []
    @State private var hydratedAuditEvent: AuditEvent?

    /// tui/panels/alerts.py::_store_alert_reader: the default view and the
    /// Critical / High chips read the newest actionable alerts on their own
    /// (they can all be older than the newest 500 of every severity); a
    /// search and the All, Medium and Low chips read the newest of every
    /// severity.
    private var readsActionableList: Bool {
        search.isEmpty && (scope == .actionable || scope == .critical || scope == .high)
    }

    private var connectorScopedAlerts: [AlertRow] {
        let loaded = readsActionableList
            ? appState.unackedAlerts + appState.actionableLaneAlerts
            : appState.unackedAlerts
        return loaded.filter { appState.connectorFilterAllows($0.connectorName) }
    }

    /// Rows in the connector and search context, before the scope chip — the
    /// basis of the summary counts (tui/panels/alerts.py::_scope_metrics).
    private var contextRows: [AlertRow] {
        connectorScopedAlerts.filter { row in
            if kindFilter == "blocks" {
                guard isBlock(row) else { return false }
            } else if kindFilter != "all", row.kind != kindFilter {
                return false
            }
            return search.isEmpty || row.matchesSearch(search)
        }
    }

    private var rows: [AlertRow] {
        contextRows.filter { row in
            if let severity = scope.severity { return row.severity == severity }
            // A search looks through every severity, as typing `/` does in
            // the TUI (set_filter turns show_all_severities on).
            if scope == .actionable, search.isEmpty { return row.isActionable }
            return true
        }
    }

    private var selectedRows: [AlertRow] {
        rows.filter { selection.contains($0.id) }
    }

    private var selectedRow: AlertRow? {
        rows.first { selection.contains($0.id) }
    }

    private var selectedInspectorRow: AlertRow? {
        guard let row = selectedRow,
              case .audit(let summary) = row,
              let hydratedAuditEvent,
              hydratedAuditEvent.id == summary.id
        else { return selectedRow }
        return .audit(hydratedAuditEvent)
    }

    /// True when a disposition of these rows reaches the runtime (they carry
    /// an alert ID) and therefore needs a writable installation.
    private func touchesRuntime(_ rows: [AlertRow]) -> Bool {
        rows.contains { $0.alertID != nil }
    }

    private func dispositionBlocked(_ rows: [AlertRow]) -> Bool {
        rows.isEmpty || appState.ackInProgress
            || (touchesRuntime(rows) && !appState.installationMutationsAllowed)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let error = appState.alertLoadError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Cisco.orange).padding(8)
            }
            if let error = appState.ackError {
                // A failed acknowledge or dismiss is shown where it was asked
                // for; the full output is in Activity.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(error, systemImage: "xmark.octagon")
                        .font(.caption)
                        .foregroundStyle(Cisco.red)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Show in Activity") { appState.selectedPanel = .activity }
                        .controlSize(.small)
                    Button("Dismiss") { appState.ackError = nil }
                        .controlSize(.small)
                }
                .padding(8)
            }
            if rows.isEmpty {
                DCEmptyState(
                    title: appState.alertLoadError == nil ? "No alerts" : "Alerts unavailable",
                    message: emptyMessage,
                    systemImage: "checkmark.shield"
                )
                .frame(maxHeight: .infinity)
            } else {
                // Columns can be shown, hidden and reordered from the header's
                // context menu. Details keeps a real minimum so it stays
                // readable beside the detail pane; Connector and Run start
                // hidden because the pane and Copy carry them.
                Table(rows, selection: $selection, columnCustomization: $columnCustomization) {
                    TableColumn("Time") { row in
                        // Month and day too: the queue spans days.
                        Text(row.timestamp, format: .dateTime.month(.abbreviated).day().hour().minute().second())
                            .font(.dcCell.monospacedDigit())
                    }
                    .width(128)
                    .customizationID("time")
                    .disabledCustomizationBehavior(.visibility)
                    TableColumn("Severity") { row in SeverityBadge(severity: row.severity) }
                        .width(86)
                        .customizationID("severity")
                        .disabledCustomizationBehavior(.visibility)
                    TableColumn("Kind") { row in
                        Text(row.kind).font(.dcCell).foregroundStyle(.secondary)
                    }
                    .width(64)
                    .customizationID("kind")
                    TableColumn("Action") { row in Text(row.action).font(.dcCell).lineLimit(1) }
                        .width(min: 90, ideal: 150, max: 260)
                        .customizationID("action")
                    TableColumn("Connector") { row in
                        Text(row.connectorName.isEmpty ? "—" : row.connectorName)
                            .font(.dcCell).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .width(90)
                    .customizationID("connector")
                    .defaultVisibility(.hidden)
                    TableColumn("Target") { row in
                        Text(row.target).font(.dcCell).lineLimit(1)
                    }
                    .width(min: 70, ideal: 150, max: 320)
                    .customizationID("target")
                    TableColumn("Details") { row in
                        // The rule and decision of a finding, not its raw
                        // "scanner=…" record (_alert_details_label).
                        Text(row.displayDetails).font(.dcCell).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .width(min: 180, ideal: 360)
                    .customizationID("details")
                    TableColumn("Run") { row in
                        Text(row.runID).font(.dcCellSecondary.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    .width(80)
                    .customizationID("run")
                    .defaultVisibility(.hidden)
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    let chosen = rows.filter { ids.contains($0.id) }
                    Button("Copy Details") {
                        copyToPasteboard(chosen.map(summaryLine).joined(separator: "\n"))
                    }
                    Divider()
                    Button("Acknowledge Selection…") {
                        selection = ids
                        pending = .init(kind: .acknowledge, rows: chosen)
                    }
                    .disabled(dispositionBlocked(chosen))
                    Button("Dismiss Selection…") {
                        selection = ids
                        pending = .init(kind: .dismissSelected, rows: chosen)
                    }
                    .disabled(dispositionBlocked(chosen) || !touchesRuntime(chosen))
                    Button("Hide Until Relaunch") {
                        appState.dismiss(chosen)
                    }
                }
            }
        }
        .dcInspector(isPresented: Binding(
            get: { selectedRow != nil },
            set: { if !$0 { selection = [] } }
        )) {
            VStack(spacing: 0) {
                if let row = selectedInspectorRow {
                    alertInspector(row)
                }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search action, target, rule, details — or connector:name")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    pending = .init(kind: .acknowledge, rows: selectedRows)
                } label: {
                    Label("Acknowledge Selection", systemImage: "checkmark.circle")
                }
                .disabled(dispositionBlocked(selectedRows))
                .dcQuickHelp("Acknowledge selected alerts")
                Menu {
                    Button("Dismiss Selected…") {
                        pending = .init(kind: .dismissSelected, rows: selectedRows)
                    }
                    .disabled(dispositionBlocked(selectedRows) || !touchesRuntime(selectedRows))
                    Button("Dismiss Filtered (\(rows.count))…") {
                        pending = .init(kind: .dismissFiltered, rows: rows)
                    }
                    .disabled(dispositionBlocked(rows) || !touchesRuntime(rows))
                    Button("Dismiss All Loaded (\(appState.unackedAlerts.count))…") {
                        pending = .init(kind: .dismissAll, rows: appState.unackedAlerts)
                    }
                    .disabled(dispositionBlocked(appState.unackedAlerts) || !touchesRuntime(appState.unackedAlerts))
                } label: {
                    Label("Dismiss", systemImage: "xmark.bin")
                }
                .dcQuickHelp("Dismiss alerts from the active list")
                Button {
                    Task { await appState.refreshAlerts(force: true) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .dcQuickHelp("Refresh alerts")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dcRefreshPanel)) { _ in
            Task {
                await appState.refreshAlerts(force: true)
                loadSelectedDetail()
            }
        }
        .task { applyPendingPanelRequest() }
        .onChange(of: appState.alertPanelRequest) { _, _ in applyPendingPanelRequest() }
        .onChange(of: selection) { _, _ in loadSelectedDetail() }
        // Each disposition is confirmed with what it does and which alerts it
        // touches (tui/panels/alerts.py::_marked_consequence); the command
        // then runs through Activity with its exact argv.
        .confirmationDialog(
            pending.map(confirmationTitle) ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { request in
            Button(confirmationButtonTitle(request), role: confirmationIsDestructive(request) ? .destructive : nil) {
                let target = request
                pending = nil
                Task {
                    switch target.kind {
                    case .acknowledge: await appState.acknowledge(target.rows)
                    case .dismissSelected, .dismissFiltered, .dismissAll: await appState.dismissViaRuntime(target.rows)
                    }
                    selection = []
                }
            }
            .disabled(dispositionBlocked(request.rows))
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { request in
            Text(confirmationMessage(request))
        }
    }

    private var emptyMessage: String {
        if appState.alertLoadError != nil { return "The runtime could not provide a current alert snapshot." }
        if appState.unackedAlerts.isEmpty {
            return "No unacknowledged security findings. New blocks, scan findings, and egress bypasses appear here live."
                + (detectionOnlyLine.isEmpty ? "" : " \(detectionOnlyLine).")
        }
        // tui/panels/alerts.py::empty_state.
        if scope == .actionable, search.isEmpty, kindFilter == "all", !contextRows.isEmpty {
            return "No actionable alerts. Choose All to show every severity."
        }
        return "No alerts match the current filters."
    }

    private func alertInspector(_ row: AlertRow) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                DCInspectorHeader(row.action, onClose: { selection = [] }) {
                    HStack(spacing: 6) {
                        SeverityBadge(severity: row.severity)
                        Text(row.kind.capitalized).font(.caption).foregroundStyle(.secondary)
                    }
                }
                // Actions live with the details, as in Audit.
                HStack {
                    Button {
                        pending = .init(kind: .acknowledge, rows: [row])
                    } label: { Label("Acknowledge…", systemImage: "checkmark.circle") }
                    .disabled(dispositionBlocked([row]))
                    if row.alertID != nil {
                        Button {
                            pending = .init(kind: .dismissSelected, rows: [row])
                        } label: { Label("Dismiss…", systemImage: "xmark.bin") }
                        .disabled(dispositionBlocked([row]))
                    }
                    Button {
                        copyToPasteboard(copyDetailText(row))
                    } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
                .controlSize(.small)
                KeyValueGrid(pairs: identityPairs(row))
                // guardrail/why-blocked: from the alert to the rule that
                // decided, and how to narrow a false block.
                HStack(spacing: 14) {
                    DocsLearnMoreLink(.alertRule, title: "Why Was This Flagged?")
                    DocsLearnMoreLink(.alertFalseBlock, title: "Fix a False Block")
                }
                .font(.caption)

                if case .audit(let event) = row, !event.runtimeFacts.isEmpty {
                    KeyValueGrid(pairs: event.runtimeFacts.map { ($0.label, $0.value) })
                }
                let structured = StructuredDetailParser.pairs(row.details)
                let safeMetadata = structured.isEmpty
                    ? StructuredDetailParser.safeMetadataPairs(row.details)
                    : []
                if !safeMetadata.isEmpty {
                    Divider()
                    DCInspectorSectionTitle("Security Metadata")
                    KeyValueGrid(pairs: safeMetadata)
                }
                if !structured.isEmpty {
                    Divider()
                    DCInspectorSectionTitle("Event Details")
                    KeyValueGrid(pairs: structured)
                }
                if !row.details.isEmpty {
                    Divider()
                    DCInspectorSectionTitle("Raw Details")
                    DocsLinkedText(row.details)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                }

                if !findingDetails.isEmpty {
                    Divider()
                    DCInspectorSectionTitle("Findings")
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(findingDetails) { finding in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    SeverityBadge(severity: finding.severity)
                                    Text(finding.title).font(.callout.weight(.medium))
                                }
                                if !finding.detail.isEmpty { Text(finding.detail).font(.caption) }
                                if !finding.location.isEmpty {
                                    Label(finding.location, systemImage: "mappin.and.ellipse")
                                        .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                                if !finding.remediation.isEmpty {
                                    Label(finding.remediation, systemImage: "wrench.and.screwdriver")
                                        .font(.caption).foregroundStyle(Cisco.blue)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                } else if case .scan(let scan) = row, !scan.findingTitles.isEmpty {
                    Divider()
                    DCInspectorSectionTitle("Findings")
                    ForEach(scan.findingTitles, id: \.self) { Text($0).font(.caption) }
                }

                if !findingHistory.isEmpty {
                    Divider()
                    Text("History for This Target").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(findingHistory.prefix(5)) { event in
                        HStack {
                            Text(event.timestamp, format: .dateTime.month().day().hour().minute())
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            Text(event.action).font(.caption).lineLimit(1)
                            Spacer()
                            SeverityBadge(severity: event.severity)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Target, time, connector and the ids that correlate the alert with
    /// Audit and Logs (tui/panels/alerts.py::detail_pairs).
    private func identityPairs(_ row: AlertRow) -> [(String, String)] {
        var pairs: [(String, String)] = [
            ("Target", row.target),
            ("Time", row.timestamp.formatted(date: .abbreviated, time: .standard)),
            ("Connector", row.connectorName),
            ("Run ID", row.runID),
        ]
        if case .audit(let event) = row {
            pairs.append(("Trace ID", event.traceID))
            pairs.append(("Request ID", event.requestID))
            // The Session fact already names it for a runtime alert.
            if event.fact("Session").isEmpty { pairs.append(("Session ID", event.sessionID)) }
            pairs.append(("Alert ID", event.id))
        }
        return pairs.filter { !$0.1.isEmpty }
    }

    /// tui/panels/alerts.py::_alert_summary_line — one line that identifies
    /// an alert in a confirmation or on the clipboard: time, severity,
    /// connector, target, and what it found.
    private func summaryLine(_ row: AlertRow) -> String {
        var parts = [
            row.timestamp.formatted(.dateTime.month(.abbreviated).day().hour().minute()),
            row.severity.rawValue,
        ]
        if !row.connectorName.isEmpty, !row.target.lowercased().hasPrefix(row.connectorName.lowercased()) {
            parts.append(row.connectorName)
        }
        if !row.target.isEmpty { parts.append(row.target) }
        let details = row.displayDetails
        if !details.isEmpty { parts.append(String(details.prefix(120))) }
        return parts.joined(separator: " · ")
    }

    /// tui/panels/alerts.py::copy_detail_text — the selected alert as
    /// labelled lines.
    private func copyDetailText(_ row: AlertRow) -> String {
        var lines = [
            "Severity: \(row.severity.rawValue)",
            "Action: \(row.action)",
            "Target: \(row.target)",
            "Timestamp: \(DCDates.iso.string(from: row.timestamp))",
        ]
        if case .audit(let event) = row {
            lines.append(contentsOf: event.runtimeFacts.map { "\($0.label): \($0.value)" })
        }
        let summary = row.displayDetails
        if !summary.isEmpty, summary != row.details { lines.append("Summary: \(summary)") }
        if !row.details.isEmpty { lines.append("Details: \(row.details)") }
        for (label, value) in identityPairs(row) where ["Connector", "Run ID", "Trace ID", "Request ID", "Session ID", "Alert ID"].contains(label) {
            lines.append("\(label): \(value)")
        }
        return lines.joined(separator: "\n")
    }

    private func loadSelectedDetail() {
        guard let row = selectedRow else {
            hydratedAuditEvent = nil
            findingDetails = []
            findingHistory = []
            return
        }
        hydratedAuditEvent = nil
        let rowID = row.id
        Task {
            let installationGeneration = appState.installationGeneration
            var detailRow = row
            var selectedAuditID: String?
            if case .audit(let event) = row {
                selectedAuditID = event.id
                if let stored = await appState.audit.event(id: event.id) {
                    if event.eventType == "runtime-alert" {
                        // The runtime's projection names the rule, decision
                        // and agent; the audit row adds the ids that tie the
                        // alert to its run, trace and request.
                        var merged = event
                        merged.runID = stored.runID
                        merged.traceID = stored.traceID
                        merged.requestID = stored.requestID
                        if merged.sessionID.isEmpty { merged.sessionID = stored.sessionID }
                        detailRow = .audit(merged)
                    } else {
                        detailRow = .audit(stored)
                    }
                }
                guard installationGeneration == appState.installationGeneration else { return }
            }
            // A 1.x run id is the whole gateway session, so findings are
            // looked up by the alert's target there; an older runtime's run
            // id names one scan.
            var findingsRunID: String?
            if case .audit(let event) = detailRow, event.eventType != "runtime-alert" {
                findingsRunID = event.runID.nonEmpty
            }
            let details = await appState.audit.scanFindings(
                runID: findingsRunID,
                target: historyTarget(detailRow).nonEmpty,
                limit: 20
            )
            guard installationGeneration == appState.installationGeneration else { return }
            let history = await appState.audit.relatedEvents(target: historyTarget(detailRow), limit: 10)
                .filter { $0.id != selectedAuditID }
            guard installationGeneration == appState.installationGeneration,
                  selectedRow?.id == rowID else { return }
            if case .audit(let fullEvent) = detailRow {
                hydratedAuditEvent = fullEvent
            }
            findingDetails = details
            findingHistory = history
        }
    }

    /// The target as the audit trail stores it: a Cowork alert shows
    /// `cowork:PreToolUse` while its rows are filed under claudecode.
    private func historyTarget(_ row: AlertRow) -> String {
        if case .audit(let event) = row, !event.storedTarget.isEmpty { return event.storedTarget }
        return row.target
    }

    @ViewBuilder
    private var header: some View {
        @Bindable var state = appState
        let context = contextRows
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ForEach(Self.alertSeverities, id: \.self) { sev in
                    let count = context.filter { $0.severity == sev }.count
                    StatCard(title: sev.rawValue, value: "\(count)", tint: Cisco.severityTextColor(sev))
                }
            }
            // tui/panels/alerts.py::summary_text: the counts for the scope.
            Text(summaryLine(context: context))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if !detectionOnlyLine.isEmpty {
                // tui/panels/alerts.py: rules that matched calls which then
                // ran are not alerts, and the panel says there were some.
                Text(detectionOnlyLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ConnectorFilterChip(names: appState.activeConnectorNames, selection: $state.connectorFilter)
            HStack {
                FilterChipRow(
                    "Scope",
                    options: AlertScope.allCases.map { ($0.title, $0) },
                    selection: $scope
                )
                Spacer()
                Picker("Kind", selection: $kindFilter) {
                    Text("All kinds").tag("all")
                    Text("Blocks").tag("blocks")
                    Text("Audit").tag("audit")
                    Text("Scans").tag("scan")
                    Text("Egress").tag("egress")
                }
                .pickerStyle(.menu)
                .frame(width: 150)
            }
        }
        .padding(12)
    }

    private func summaryLine(context: [AlertRow]) -> String {
        var parts = [
            "Actionable \(context.filter(\.isActionable).count)",
            "In scope \(context.count)",
            "Shown \(rows.count)",
        ]
        if !selection.isEmpty { parts.append("\(selectedRows.count) selected") }
        return parts.joined(separator: " · ")
    }

    /// "N detection-only findings (24 h) not listed: …", or "".
    private var detectionOnlyLine: String {
        Self.detectionOnlyLine(appState.detectionOnlyFindings24h)
    }

    static func detectionOnlyLine(_ count: Int) -> String {
        guard count > 0 else { return "" }
        let what = count == 1 ? "1 detection-only finding" : "\(count) detection-only findings"
        return "\(what) (24 h) not listed: a rule matched but could not decide the call; "
            + "defenseclaw audit export --since 24h lists them"
    }

    private func isBlock(_ row: AlertRow) -> Bool {
        let hay = "\(row.action) \(row.details)".lowercased()
        return hay.contains("block") || hay.contains("reject")
            || hay.contains("deny") || hay.contains("quarantine")
    }

    // MARK: Confirmation copy

    private func runtimeRows(_ rows: [AlertRow]) -> [AlertRow] { rows.filter { $0.alertID != nil } }
    private func localRows(_ rows: [AlertRow]) -> [AlertRow] { rows.filter { $0.alertID == nil } }

    private func severityNames(_ rows: [AlertRow]) -> String {
        Array(Set(runtimeRows(rows).map(\.severity))).sorted(by: >).map(\.rawValue).joined(separator: ", ")
    }

    private func confirmationTitle(_ request: PendingDisposition) -> String {
        let runtime = runtimeRows(request.rows).count
        guard runtime > 0 else { return "Hide \(request.rows.count) finding(s) until relaunch?" }
        let noun = runtime == 1 ? "alert" : "alerts"
        guard appState.alertDispositionsAreExact else {
            let verb = request.kind == .acknowledge ? "Acknowledge" : "Dismiss"
            return "\(verb) all \(severityNames(request.rows)) audit findings?"
        }
        switch request.kind {
        case .acknowledge: return "Acknowledge \(runtime) \(noun)?"
        case .dismissSelected: return "Dismiss \(runtime) \(noun)?"
        case .dismissFiltered: return "Dismiss the \(runtime) filtered \(noun)?"
        case .dismissAll: return "Dismiss all \(runtime) loaded \(noun)?"
        }
    }

    private func confirmationButtonTitle(_ request: PendingDisposition) -> String {
        let runtime = runtimeRows(request.rows).count
        guard runtime > 0 else { return "Hide Until Relaunch" }
        guard appState.alertDispositionsAreExact else {
            return "\(request.kind == .acknowledge ? "Acknowledge" : "Dismiss") \(severityNames(request.rows))"
        }
        return request.kind == .acknowledge ? "Acknowledge \(runtime)" : "Dismiss \(runtime)"
    }

    /// A stray click must not empty the alert list: the bulk dismissals and
    /// a class-wide disposition on an older runtime are marked destructive.
    private func confirmationIsDestructive(_ request: PendingDisposition) -> Bool {
        guard !runtimeRows(request.rows).isEmpty else { return false }
        if !appState.alertDispositionsAreExact { return true }
        return request.kind == .dismissFiltered || request.kind == .dismissAll
    }

    private func confirmationMessage(_ request: PendingDisposition) -> String {
        let runtime = runtimeRows(request.rows)
        let local = localRows(request.rows).count
        var parts: [String] = []
        if !runtime.isEmpty {
            if appState.alertDispositionsAreExact {
                let count = runtime.count
                switch request.kind {
                case .acknowledge:
                    parts.append("Marks \(count) alert\(count == 1 ? "" : "s") as handled and removes \(count == 1 ? "it" : "them") from the active list. The audit trail keeps the events.")
                case .dismissSelected:
                    parts.append("Removes \(count) alert\(count == 1 ? "" : "s") from the active list. The audit trail keeps the events.")
                case .dismissFiltered, .dismissAll:
                    parts.append("Removes \(count) alert\(count == 1 ? "" : "s") from the active list. There is no undo for this; the audit trail keeps the events.")
                }
                // Name the alerts, so the operator sees they are the ones
                // just reviewed (five lines, then a count).
                let shown = runtime.prefix(5).map { "• " + summaryLine($0) }
                parts.append(shown.joined(separator: "\n"))
                if count > shown.count { parts.append("… and \(count - shown.count) more") }
                let command = request.kind == .acknowledge ? "acknowledge" : "dismiss"
                parts.append("Runs: defenseclaw alerts \(command) --id … (\(count) ID\(count == 1 ? "" : "s")); the exact command is recorded in Activity.")
            } else {
                parts.append("This runtime selects alerts by severity, so the whole \(severityNames(request.rows)) class in the audit database is addressed, not only the selected rows.")
            }
        }
        if local > 0 {
            parts.append("\(local) scan or egress finding(s) will be hidden locally and can reappear after the app relaunches.")
        }
        return parts.joined(separator: "\n\n")
    }

    private func applyPendingPanelRequest() {
        guard let request = appState.consumeAlertPanelRequest() else { return }
        selection = []
        search = ""
        // A deep link from Overview counts every severity, so it lands on
        // every severity.
        scope = .all
        switch request {
        case .all:
            kindFilter = "all"
        case .blocks:
            kindFilter = "blocks"
        }
    }
}
