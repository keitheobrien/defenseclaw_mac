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


import SwiftUI

struct AIDefenseInspectionView: View {
    @Environment(AppState.self) private var appState
    @State private var enrollment = AIDefenseInspection.unknown

    private var inspection: AIDefenseInspection {
        if appState.secureClientInstallation { return enrollment }
        if case .managedReadOnly = appState.installationContext.accessMode { return .standalone }
        return .apiKey
    }

    var body: some View {
        AIDefenseStatusCard(inspection: inspection, health: appState.health, reachable: appState.gatewayReachable)
            .task(id: "\(appState.installationGeneration)/\(appState.secureClientInstallation)/\(appState.health.fetchedAt.timeIntervalSince1970)") {
                let context = appState.installationContext
                guard appState.secureClientInstallation, context.configURL.path == InstallationContext.managedConfigPath else {
                    enrollment = .unknown
                    return
                }
                let selected = await AIDefenseInspection.readEnrollment(
                    at: InstallationContext.managedRootPath + "/env_config.json"
                )
                guard !Task.isCancelled, appState.installationContext == context else { return }
                enrollment = selected
            }
    }
}

struct AIDefenseStatusCard: View {
    let inspection: AIDefenseInspection
    let health: HealthSnapshot
    let reachable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Cisco AI Defense · \(inspection.title)", systemImage: "shield.lefthalf.filled")
                .font(.headline)
            Text(inspection.explanation).foregroundStyle(.secondary)
            if inspection != .apiKey {
                if reachable {
                    let details = health.subsystem("guardrail")?.details ?? [:]
                    Text("Cloud inspection · \(inspection.health(details))")
                    ForEach(health.observabilityRows) { row in
                        if let title = AIDefenseInspection.traceLabel(row.name) {
                            Text("\(title) · \(row.state)")
                        }
                    }
                } else {
                    Text("Gateway offline · Inspection and trace delivery unknown").foregroundStyle(Cisco.orange)
                }
                if inspection != .standalone {
                    Text("Secure Client hooks fail open on inspection errors. A saved closed setting does not change this behavior.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 10))
    }
}
