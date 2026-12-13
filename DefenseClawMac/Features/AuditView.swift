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

// Audit panel (spec §9.9): the audit trail with the TUI's view chips
// (actionable / all / risk / blocks / scans / credentials), paging, detail
// inspector, JSON export. Rows and their detail read the record body the
// runtime keeps for native v8 events (tui/panels/audit.py).

import SwiftUI
import UniformTypeIdentifiers

/// One table row with the cells the TUI derives for it, computed once per
/// load rather than per cell draw.
private struct AuditRow: Identifiable {
    let event: AuditEvent
    let target: String
    let details: String
    let severity: Severity
    var id: String { event.id }

    init(_ event: AuditEvent) {
        let body = AuditPresentation.body(event)
        self.event = event
        target = AuditPresentation.rowTargetLabel(event, body: body)
        details = AuditPresentation.rowDetailsLabel(event, body: body)
        severity = AuditPresentation.displaySeverity(event)
    }
}

struct AuditView: View {
    @Environment(AppState.self) private var appState
    @SceneStorage("audit.columnCustomization") private var columnCustomization: TableColumnCustomization<AuditRow>
    @State private var rows: [AuditRow] = []
    @State private var preset: AuditPreset = .actionable
    @State private var search = ""
    @State private var selection = Set<String>()
    @State private var exporterPresented = false
    @State private var exportDocument: AuditExportDocument?
    @State private var correlationTarget = ""
    @State private var correlationRunID = ""
    @State private var relatedEvents: [AuditEvent] = []
    @State private var relatedFindings: [ScanFindingEvent] = []
    @State private var hydratedEvent: AuditEvent?
    @State private var loadTask: Task<Void, Never>?
    @State private var detailTask: Task<Void, Never>?
    @State private var loadGeneration = 0
    @State private var isLoading = false
    @State private var hasMore = true
    /// Rows the store returned so far (before the exact chip filter): where
    /// the next page starts.
    @State private var fetchedCount = 0
    /// Set when the audit database could not be read. The rows already
    /// loaded stay on screen: a locked store delays freshness, it does not
    /// mean there are no events.
    @State private var loadError: String?
    /// Routine rows the default view leaves out (nil while unknown).
    @State private var routineCount: Int?

    private static let pageSize = 200

    /// Loaded rows narrowed by the shared connector filter.
    private var visibleRows: [AuditRow] {
        rows.filter { row in
            guard appState.connectorFilterAllows(row.event.connector) else { return false }
            if !correlationTarget.isEmpty, correlationKey(row.event) != correlationTarget { return false }
            if !correlationRunID.isEmpty, row.event.runID != correlationRunID { return false }
            return true
        }
    }

    private var selectedEvent: AuditEvent? {
        visibleRows.first { selection.contains($0.id) }?.event
    }

    /// The selected row with its whole record, once loaded.
    private var inspectedEvent: AuditEvent? {
        guard let selected = selectedEvent else { return nil }
        if let hydratedEvent, hydratedEvent.id == selected.id { return hydratedEvent }
        return selected
    }

    /// tui/panels/audit.py::_event_target — what "same target" groups by:
    /// the row's own target, else the call its record names.
    private func correlationKey(_ event: AuditEvent) -> String {
        AuditPresentation.eventTarget(event, body: AuditPresentation.body(event))
    }

    var body: some View {
        @Bindable var state = appState
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    FilterChipRow("Audit View", options: AuditPreset.allCases.map { ($0.title, $0) }, selection: $preset)
                    Spacer()
                    Text("\(visibleRows.count) events loaded")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let hiddenLine {
                    // tui/panels/audit.py::toolbar_state: the default view
                    // hides routine events; say so, or a short table looks
                    // broken.
                    Text(hiddenLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if appState.activeConnectorNames.count > 1 {
                    ConnectorFilterChip(names: appState.activeConnectorNames, selection: $state.connectorFilter)
                }
                if !correlationTarget.isEmpty || !correlationRunID.isEmpty {
                    HStack(spacing: 8) {
                        Label(
                            !correlationTarget.isEmpty ? "Same target: \(correlationTarget)" : "Same run: \(correlationRunID)",
                            systemImage: "line.3.horizontal.decrease.circle.fill"
                        )
                        .font(.caption).foregroundStyle(Cisco.blue).lineLimit(1)
                        Button("Clear Correlation") {
                            correlationTarget = ""
                            correlationRunID = ""
                            selection = []
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(10)
            Divider()
            if let loadError {
                Label(loadError, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Cisco.orange).padding(8)
            }
            if visibleRows.isEmpty {
                DCEmptyState(
                    title: loadError == nil ? (isLoading ? "Loading audit events…" : "No audit events") : "Audit trail unavailable",
                    message: emptyMessage,
                    systemImage: loadError == nil ? "checklist" : "exclamationmark.triangle"
                )
                .frame(maxHeight: .infinity)
            } else {
                table
            }
        }
        .dcInspector(isPresented: Binding(
            get: { selectedEvent != nil },
            set: { if !$0 { selection = [] } }
        )) {
            VStack(spacing: 0) {
                if let event = inspectedEvent {
                    auditInspector(event)
                }
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search — or field:value, e.g. severity:high action:block target:skill")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    prepareExport()
                } label: {
                    Label("Export JSON", systemImage: "square.and.arrow.up")
                }
                .keyboardShortcut("e", modifiers: .command)
                .dcQuickHelp("Export audit events as JSON")
                Button {
                    load(reset: true)
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .dcQuickHelp("Refresh audit events")
            }
        }
        .task {
            if !applyPendingPanelRequest() {
                load(reset: true)
            }
        }
        .onChange(of: preset) { _, _ in load(reset: true) }
        .onChange(of: search) { _, _ in load(reset: true, debounce: true) }
        .onChange(of: appState.auditPresetRequest) { _, _ in
            _ = applyPendingPanelRequest()
        }
        .onChange(of: selection) { _, _ in loadSelectedDetails() }
        .onReceive(NotificationCenter.default.publisher(for: .dcRefreshPanel)) { _ in
            load(reset: true)
            loadSelectedDetails()
        }
        .onDisappear {
            loadTask?.cancel()
            detailTask?.cancel()
        }
        .fileExporter(
            isPresented: $exporterPresented,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "defenseclaw-audit-\(Int(Date().timeIntervalSince1970))"
        ) { _ in }
    }

    private var hiddenLine: String? {
        guard preset == .actionable, search.isEmpty, correlationTarget.isEmpty, correlationRunID.isEmpty else { return nil }
        if appState.connectorFilter.isEmpty, let routineCount {
            guard routineCount > 0 else { return nil }
            return "\(routineCount) routine event\(routineCount == 1 ? "" : "s") hidden (gateway starts, reloads, allowed calls) — choose All to show every event"
        }
        return "Routine events are hidden — choose All to show every event"
    }

    private var emptyMessage: String {
        let path = appState.installationContext.auditDBURL.path
        if loadError != nil {
            return "\(path) could not be read. It may be locked by the gateway or mid-migration; Refresh tries again."
        }
        if isLoading { return "A large audit database can take a moment to read." }
        if preset == .actionable, search.isEmpty, correlationTarget.isEmpty, correlationRunID.isEmpty {
            return "No high-severity or failed events. Routine events are hidden; choose All to show every event."
        }
        if !search.isEmpty || preset != .all || !correlationTarget.isEmpty || !correlationRunID.isEmpty {
            return "No events match the current view."
        }
        return "Nothing in \(path) yet. Events are recorded when you scan, block, allow, or configure DefenseClaw."
    }

    private var table: some View {
        // Same column behavior as Alerts: customizable from the header menu,
        // Details keeps a readable minimum, Connector and Run start hidden.
        Table(visibleRows, selection: $selection, columnCustomization: $columnCustomization) {
            TableColumn("Time") { row in
                Text(row.event.timestamp, format: .dateTime.month().day().hour().minute().second())
                    .font(.dcCell.monospacedDigit())
            }
            .width(150)
            .customizationID("time")
            .disabledCustomizationBehavior(.visibility)
            TableColumn("Severity") { row in SeverityBadge(severity: row.severity) }
                .width(86)
                .customizationID("severity")
            TableColumn("Type") { row in
                // Derived from the action, as the TUI's TYPE cell is.
                Text(row.event.eventType.isEmpty ? "—" : row.event.eventType).font(.dcCell).foregroundStyle(.secondary)
            }
            .width(78)
            .customizationID("type")
            TableColumn("Action") { row in Text(row.event.action).font(.dcCell).lineLimit(1) }
                .width(min: 90, ideal: 140, max: 240)
                .customizationID("action")
            TableColumn("Connector") { row in
                Text(row.event.connector.isEmpty ? "—" : row.event.connector)
                    .font(.dcCell).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(90)
            .customizationID("connector")
            .defaultVisibility(.hidden)
            TableColumn("Target") { row in Text(row.target).font(.dcCell).lineLimit(1) }
                .width(min: 70, ideal: 150, max: 320)
                .customizationID("target")
            TableColumn("Details") { row in
                Text(row.details).font(.dcCell).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 180, ideal: 360)
            .customizationID("details")
            TableColumn("Run") { row in
                Text(row.event.runID).font(.dcCellSecondary.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
            }
            .width(76)
            .customizationID("run")
            .defaultVisibility(.hidden)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let chosen = visibleRows.filter { ids.contains($0.id) }
            Button("Copy Details") {
                let texts = chosen.map {
                    "\($0.event.timestamp) \($0.event.action) \($0.target) [\($0.severity.rawValue)] \($0.details)"
                }
                copyToPasteboard(texts.joined(separator: "\n"))
            }
            Button("Copy Record Summary JSON") {
                copyToPasteboard(chosen.map(\.event.structuredJSON).joined(separator: "\n"))
            }
            Divider()
            Button("Show Same Target") {
                guard let row = chosen.first else { return }
                filterSameTarget(row.event)
            }
            .disabled(chosen.first.map { correlationKey($0.event).isEmpty } ?? true)
            Button("Show Same Run") {
                guard let row = chosen.first else { return }
                filterSameRun(row.event)
            }
            .disabled(!chosen.contains { !$0.event.runID.isEmpty })
        } primaryAction: { _ in }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Load older events") {
                    load(reset: false)
                }
                .controlSize(.small)
                .disabled(isLoading || !hasMore)
                if isLoading { ProgressView().controlSize(.small) }
                Spacer()
            }
            .padding(6)
            .background(.bar)
        }
    }

    private func auditInspector(_ event: AuditEvent) -> some View {
        let body = AuditPresentation.body(event)
        let detailRows = StructuredDetailParser.auditRows(event.details)
        let facts = AuditPresentation.factPairs(event, body: body, detailLabels: Set(detailRows.map(\.0)))
        let target = AuditPresentation.eventTarget(event, body: body)
        return VStack(alignment: .leading, spacing: 10) {
            DCInspectorHeader(event.action, onClose: { selection = [] }) {
                HStack(spacing: 6) {
                    SeverityBadge(severity: AuditPresentation.displaySeverity(event))
                    Text(event.eventType).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button {
                    filterSameTarget(event)
                } label: { Label("Same Target", systemImage: "scope") }
                .disabled(target.isEmpty)
                Button {
                    filterSameRun(event)
                } label: { Label("Same Run", systemImage: "point.3.connected.trianglepath.dotted") }
                .disabled(event.runID.isEmpty)
            }
            .controlSize(.small)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    KeyValueGrid(pairs: [
                        ("Time", event.timestamp.formatted(date: .abbreviated, time: .standard)),
                        ("Event ID", event.id),
                        ("Target", target),
                        ("Actor", event.actor),
                        ("Connector", event.connector),
                        ("Run ID", event.runID),
                        ("Trace ID", event.traceID),
                        ("Request ID", event.requestID),
                        ("Session ID", event.sessionID),
                    ].filter { !$0.1.isEmpty })

                    if !facts.isEmpty {
                        // What the record says happened: the decision, the
                        // rule, the mode, what an operator changed
                        // (tui/panels/audit.py::_STRUCTURED_FACTS).
                        Divider()
                        Text("Outcome").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        KeyValueGrid(pairs: facts)
                    }

                    if !detailRows.isEmpty {
                        Divider()
                        Text("Structured Details").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        KeyValueGrid(pairs: detailRows)
                    } else if !event.details.isEmpty {
                        Text(event.details).font(.caption).textSelection(.enabled)
                    }

                    if !relatedFindings.isEmpty {
                        Divider()
                        Text("Findings for This Target").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(relatedFindings.prefix(10)) { finding in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    SeverityBadge(severity: finding.severity)
                                    Text(finding.title).font(.caption.weight(.medium))
                                }
                                if !finding.location.isEmpty {
                                    Text(finding.location).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if !relatedEvents.isEmpty {
                        Divider()
                        Text("Related Events").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(relatedEvents.prefix(8)) { related in
                            HStack {
                                Text(related.timestamp, format: .dateTime.hour().minute().second())
                                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                Text(related.action).font(.caption).lineLimit(1)
                                Spacer()
                                SeverityBadge(severity: related.severity)
                            }
                        }
                    }

                    if !event.structuredJSON.isEmpty {
                        DisclosureGroup("Record JSON") {
                            Text(StructuredDetailParser.prettyJSON(DisplayRedaction.text(event.structuredJSON, limit: 262_144)))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            Spacer()
        }
        .padding(12)
    }

    private func filterSameTarget(_ event: AuditEvent) {
        let target = correlationKey(event)
        guard !target.isEmpty else { return }
        correlationTarget = target
        correlationRunID = ""
        selection = []
    }

    private func filterSameRun(_ event: AuditEvent) {
        guard !event.runID.isEmpty else { return }
        correlationRunID = event.runID
        correlationTarget = ""
        selection = []
    }

    private func loadSelectedDetails() {
        detailTask?.cancel()
        guard let event = selectedEvent else {
            relatedEvents = []
            relatedFindings = []
            hydratedEvent = nil
            return
        }
        if hydratedEvent?.id != event.id { hydratedEvent = nil }
        let selectedID = event.id
        detailTask = Task {
            let installationGeneration = appState.installationGeneration
            // The list row carries only the summary fields of its record;
            // the inspector reads the whole body (db.py::get_event).
            let full = await appState.audit.event(id: event.id)
            guard !Task.isCancelled,
                  installationGeneration == appState.installationGeneration else { return }
            let freshEvents = await appState.audit.relatedEvents(for: full ?? event, limit: 12)
            guard !Task.isCancelled,
                  installationGeneration == appState.installationGeneration else { return }
            let freshFindings = event.target.isEmpty ? [] : await appState.audit.scanFindings(
                runID: nil,
                target: event.target,
                limit: 10
            )
            guard !Task.isCancelled,
                  installationGeneration == appState.installationGeneration,
                  selectedEvent?.id == selectedID else { return }
            hydratedEvent = full
            relatedEvents = freshEvents
            relatedFindings = freshFindings
        }
    }

    private func load(reset: Bool, debounce: Bool = false) {
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        let requestedPreset = preset
        let requestedSearch = search
        let offset = reset ? 0 : fetchedCount
        let installationGeneration = appState.installationGeneration
        isLoading = true
        loadTask = Task {
            if debounce {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled,
                      installationGeneration == appState.installationGeneration else { return }
            }
            let page = await appState.audit.auditPage(
                preset: requestedPreset,
                search: requestedSearch,
                limit: Self.pageSize,
                offset: offset
            )
            guard !Task.isCancelled,
                  generation == loadGeneration,
                  installationGeneration == appState.installationGeneration else { return }
            guard page.available else {
                // Keep the rows already shown; the banner says they may be
                // behind (tui/panels/audit.py::refresh).
                loadError = "The audit database could not be read. Rows shown may be out of date."
                isLoading = false
                return
            }
            loadError = nil
            let fresh = page.events.map(AuditRow.init)
            if reset {
                rows = fresh
                fetchedCount = page.fetched
            } else {
                let existing = Set(rows.map(\.id))
                rows.append(contentsOf: fresh.filter { !existing.contains($0.id) })
                fetchedCount += page.fetched
            }
            hasMore = page.fetched == Self.pageSize
            isLoading = false
            if reset, requestedPreset == .actionable, requestedSearch.isEmpty {
                let count = await appState.audit.countRoutineEvents()
                guard !Task.isCancelled, generation == loadGeneration,
                      installationGeneration == appState.installationGeneration else { return }
                routineCount = count
            }
        }
    }

    private func prepareExport() {
        // Schema identical to the TUI's export (spec §9.9).
        let source = selection.isEmpty ? visibleRows : visibleRows.filter { selection.contains($0.id) }
        let payload: [[String: String]] = source.map { row in
            let e = row.event
            return [
                "id": e.id,
                "timestamp": DCDates.iso.string(from: e.timestamp),
                "action": e.action,
                "target": e.target,
                "actor": e.actor,
                "details": e.details,
                "severity": e.severity.rawValue,
                "run_id": e.runID,
            ]
        }
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            exportDocument = AuditExportDocument(data: data)
            exporterPresented = true
        }
    }

    @discardableResult
    private func applyPendingPanelRequest() -> Bool {
        guard let requested = appState.consumeAuditPresetRequest() else { return false }
        selection = []
        search = ""
        correlationTarget = ""
        correlationRunID = ""
        let wanted = AuditPreset.named(requested)
        if preset == wanted {
            load(reset: true)
        } else {
            preset = wanted
        }
        return true
    }
}

struct AuditExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
