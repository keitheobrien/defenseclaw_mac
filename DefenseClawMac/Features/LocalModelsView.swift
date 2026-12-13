// Copyright 2026 Cisco Systems, Inc. and its affiliates
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

struct LocalModelsView: View {
    let models: [AIModelDiscoveryRow]
    let search: String
    @State private var filter = AIModelDiscoveryFilter()
    @State private var selection: AIModelDiscoveryRowID?

    private var rows: [AIModelDiscoveryRow] {
        let effective = filter.preservingLegacySnapshot(models)
        return models.filter { effective.includes($0) && $0.matches(search) }
    }
    private var selected: AIModelDiscoveryRow? { rows.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle("Show all models", isOn: $filter.showAllModels)
                Picker("Modality", selection: $filter.modality) {
                    ForEach(AIModelModalityFilter.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Relevance", selection: $filter.relevance) {
                    ForEach(AIModelRelevanceFilter.allCases) { Text($0.displayName).tag($0) }
                }
                Text("\(rows.count) of \(models.count)").font(.caption.monospacedDigit())
            }.padding(.horizontal, 12)
            if rows.isEmpty {
                DCEmptyState(title: models.isEmpty ? "No local models" : "No matching models",
                             message: models.isEmpty ? "No identified local models were reported by the gateway." : "Adjust the filters or Show all models to include lower-confidence and embedded artifacts.",
                             systemImage: "cpu")
            } else {
                Table(rows, selection: $selection) {
                    TableColumn("Model") { Text($0.modelID).font(.callout.weight(.medium)) }.width(min: 150, ideal: 220)
                    TableColumn("State") { StatePill(raw: $0.state) }.width(80)
                    TableColumn("Owner") { Text($0.ownerApplications.joined(separator: ", ")) }
                    TableColumn("Modality") { Text($0.effectiveModality.displayName) }
                    TableColumn("Relevance") { Text($0.effectiveRelevance.displayName) }
                    TableColumn("Confidence") { row in
                        Text(row.confidenceDisplayLabel).accessibilityLabel(row.confidenceAccessibilityLabel)
                    }
                    TableColumn("Status / format") { Text(($0.statuses + $0.formats).joined(separator: ", ")) }
                    TableColumn("Sources") { Text($0.detectors.joined(separator: ", ")) }
                }
            }
        }
        .dcInspector(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selection = nil } })) {
            if let row = selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        DCInspectorHeader(row.modelID, onClose: { selection = nil })
                        Text("\(row.count) observations · \(row.confidenceAccessibilityLabel)")
                        if let lineage = row.provenance {
                            Text("Publisher: \(lineage.publisher)\nCountry: \(lineage.countryDisplay)\nRoot model: \(lineage.rootModel)\nBase models: \(lineage.baseModels.joined(separator: ", "))\nSource: \(lineage.source)")
                            // The rest of the TUI's provenance line
                            // (ai_discovery_state detail): shown when reported.
                            let lineageExtras = [
                                ("Derivation", lineage.derivation), ("Quantization", lineage.quantization),
                                ("Confidence", lineage.confidence),
                                ("Quantized", lineage.quantized.map { $0 ? "true" : "false" } ?? ""),
                                ("Distilled", lineage.distilled.map { $0 ? "true" : "false" } ?? ""),
                            ].filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1)" }
                            if !lineageExtras.isEmpty { Text(lineageExtras.joined(separator: "\n")) }
                        }
                        ForEach(Array(row.signals.enumerated()), id: \.offset) { _, signal in
                            Divider()
                            Text("\(signal.product) · \(signal.detector)")
                            if let model = signal.model { Text(AIDiscoveryGrouping.modelDetail(model)) }
                            if let runtime = signal.runtime { Text(AIDiscoveryGrouping.runtimeDetail(runtime, sandboxName: signal.sandboxName)) }
                        }
                    }.font(.caption).textSelection(.enabled).padding(16)
                }
            }
        }
    }
}
