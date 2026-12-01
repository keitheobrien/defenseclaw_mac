// Copyright 2026 Cisco Systems, Inc. and its affiliates
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Observations from the runtime, not management targets: discovery alone
/// does not establish authority to disable, quarantine or delete a skill.
struct DiscoveredSkillsView: View {
    let signals: [AISignal]
    let search: String
    let loaded: Bool
    @State private var selection: String?
    private var rows: [DiscoveredSkillRow] { DiscoveredSkillInventory.rows(from: signals) }
    private var filtered: [DiscoveredSkillRow] {
        search.isEmpty ? rows : rows.filter { $0.searchText.localizedCaseInsensitiveContains(search) }
    }
    private var selected: DiscoveredSkillRow? { filtered.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Discovered skill folders and plugin skills. Author, description and version are unverified manifest claims. Content hashes identify files; they do not certify safety.")
                .font(.caption).foregroundStyle(.secondary)
            if let note = DiscoveredSkillInventory.coverageNote(signals) {
                Label(note, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Cisco.orange)
            }
            if !loaded {
                Text("Skill inventory unavailable. Refresh AI Discovery to retry.").foregroundStyle(.secondary)
            } else if filtered.isEmpty {
                DCEmptyState(title: search.isEmpty ? "No discovered skills" : "No matching skills",
                    message: search.isEmpty
                        ? "The runtime returned no skill entries. Enable AI Discovery and scan to collect inventory. Rich metadata requires runtime 1.0.11 with skill content hashes enabled."
                        : "Clear or change your search.", systemImage: "sparkles")
            } else {
                Table(filtered, selection: $selection) {
                    TableColumn("Name") { row in Text(row.facts.name) }
                    TableColumn("Product", value: \.product)
                    TableColumn("Scope") { row in Text(row.facts.scope.isEmpty ? "Not reported" : row.facts.scope) }
                    TableColumn("Content") { row in Text(row.facts.contentStatus.isEmpty ? "Not reported" : row.facts.contentStatus) }
                    TableColumn("Version") { row in Text(row.facts.version) }
                    TableColumn("Plugin") { row in Text(row.facts.pluginID) }
                    TableColumn("Discovery state", value: \.state)
                }
                .frame(minHeight: 140)
                if let selected {
                    ScrollView {
                        KeyValueGrid(pairs: details(selected)).textSelection(.enabled)
                    }.frame(maxHeight: 250)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .onChange(of: signals) { _, _ in if selected == nil { selection = nil } }
    }

    private func details(_ row: DiscoveredSkillRow) -> [(String, String)] {
        let f = row.facts
        return [
            ("Skill", f.name), ("Product", row.product), ("Connector", row.connector),
            ("Sandbox", row.sandbox), ("Discovery state", row.state), ("Origin", f.origin),
            ("Scope", f.scope), ("Location", f.location),
            ("Content status", f.contentStatus.isEmpty ? "Not reported" : f.contentStatus),
            ("Content SHA-256", f.contentHash), ("Manifest SHA-256", f.manifestHash),
            ("Manifest bytes", f.manifestSize.map(String.init) ?? ""),
            ("Author (unverified)", f.author), ("Version (unverified)", f.version),
            ("Description (unverified)", f.description), ("Plugin", f.pluginID),
            ("Plugin version", f.pluginVersion), ("Plugin author (unverified)", f.pluginAuthor),
            ("Plugin enabled", f.pluginID.isEmpty ? "" : f.pluginEnabled.map { $0 ? "Yes" : "No" } ?? "Unknown"),
            ("Coverage", row.partial ? "Incomplete: \(row.coverageReason)" : "")
        ].filter { !$0.1.isEmpty }
    }
}
