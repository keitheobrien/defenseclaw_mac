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

// Judge Responses — the TUI's `J` on Logs → Verdicts
// (tui/screens/judge_history.py::JudgeHistoryScreen): the most recent
// retained LLM-judge rows with their verdict, model, correlation ids and the
// redacted raw response. Read-only; the stores are opened read-only by
// AppState.judgeResponseHistory.

import SwiftUI

struct JudgeHistorySheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var result = JudgeHistoryResult()
    @State private var loaded = false

    private var title: String {
        if !result.rows.isEmpty { return "Judge Responses — last \(result.rows.count)" }
        return result.error.isEmpty ? "Judge Responses" : "Judge Responses — unavailable"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button {
                    Task { await load() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(!loaded)
            }
            Divider()
            if !loaded {
                ProgressView("Reading retained judge responses…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !result.error.isEmpty {
                DCEmptyState(title: "Judge history unavailable", message: result.error, systemImage: "exclamationmark.triangle")
                    .frame(maxHeight: .infinity)
            } else if result.rows.isEmpty {
                DCEmptyState(title: "No judge responses", message: JudgeHistory.emptyMessage, systemImage: "text.bubble")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(result.rows) { response in
                            responseCard(response)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 720, height: 560)
        .task { await load() }
    }

    private func responseCard(_ response: JudgeResponse) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("\(response.index + 1)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                SeverityBadge(severity: Severity.parseBucket(response.severity))
                Text(response.action.isEmpty ? "—" : response.action).font(.callout.weight(.medium))
                Text(response.kind).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    copyToPasteboard(copyText(response))
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .help("Copy this judge response")
                .accessibilityLabel("Copy judge response \(response.index + 1)")
            }
            KeyValueGrid(pairs: JudgeHistory.detailPairs(response).filter { !$0.1.isEmpty })
            Text("Raw (redacted)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(response.raw.isEmpty ? "—" : response.raw)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 6))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Cisco.surfacePanel.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func copyText(_ response: JudgeResponse) -> String {
        (JudgeHistory.detailPairs(response) + [("Raw (redacted)", response.raw)])
            .map { "\($0.0): \($0.1)" }
            .joined(separator: "\n")
    }

    private func load() async {
        let generation = appState.installationGeneration
        let fresh = await appState.judgeResponseHistory()
        guard generation == appState.installationGeneration else { return }
        // The stores keep judge bodies as the gateway redacted them; mask
        // credential shapes again before display, as every other inspector
        // does.
        var safe = fresh
        safe.rows = fresh.rows.map { response in
            var copy = response
            copy.raw = DisplayRedaction.text(response.raw, limit: 65_536)
            copy.parseError = DisplayRedaction.text(response.parseError, limit: 4_096)
            return copy
        }
        result = safe
        loaded = true
    }
}
