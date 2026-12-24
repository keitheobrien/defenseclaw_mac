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

struct EmergencyStopCard: View {
    @Environment(AppState.self) private var appState
    @State private var status: EmergencyStopStatus?
    @State private var showingDetails = false
    @State private var refreshID = UUID()

    var body: some View {
        HStack(spacing: 10) {
            Label("Emergency Stop", systemImage: "stop.circle")
                .font(.headline)
            Text("Preview").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(status?.summary ?? "Status unavailable")
                .foregroundStyle(status?.invalid == true || status?.active == true ? Cisco.red : .secondary)
            Button(appState.installationMutationsAllowed ? "Manage…" : "Details…") {
                showingDetails = true
            }
        }
        .padding(12)
        .background(Cisco.surfacePanel, in: RoundedRectangle(cornerRadius: 10))
        .task(id: "\(appState.health.fetchedAt)/\(appState.gatewayReachable)/\(refreshID)") {
            let generation = appState.installationGeneration
            guard appState.gatewayReachable else {
                status = nil
                return
            }
            let current = try? await EmergencyStopStatus.decode(appState.gateway.emergencyStopData())
            guard !Task.isCancelled, generation == appState.installationGeneration else { return }
            status = current
        }
        .onReceive(NotificationCenter.default.publisher(for: .dcRefreshPanel)) { _ in refreshID = UUID() }
        .sheet(isPresented: $showingDetails) {
            EmergencyStopSheet(status: status) {
                status = nil
                refreshID = UUID()
            }
        }
    }
}

struct EmergencyStopSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let status: EmergencyStopStatus?
    let refresh: () -> Void
    @State private var request = EmergencyStopRequest()
    @State private var pending: Change?
    @State private var running = false
    @State private var resultText = ""

    private struct Change {
        let title: String
        let message: String
        let arguments: [String]
        let generation: Int
        let epoch: UInt64?
    }

    private var canChange: Bool {
        appState.installationMutationsAllowed && appState.availableRootCommands?.contains("emergency-stop") == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Emergency Stop", systemImage: "stop.circle").font(.title2.bold())
                Spacer()
                DocsHelpButton(DocsLinks.topic(.emergencyStop))
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let status {
                        current(status)
                    } else {
                        Label("Live status unavailable. Run emergency-stop status --verbose in the Command Palette to check the on-disk state.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Cisco.orange)
                    }
                    if canChange {
                        Divider()
                        controls
                    } else {
                        Label("Read only. An administrator manages stops and signed directives on this computer.", systemImage: "lock.shield")
                    }
                    if let status {
                        Divider()
                        settings(status)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(running)
            }
            if !resultText.isEmpty {
                Text(resultText).font(.callout).textSelection(.enabled).lineLimit(4)
            }
            HStack {
                Button("View Audit Events") {
                    dismiss()
                    appState.openAudit(preset: "emergency-stop")
                }
                Spacer()
                if running { ProgressView().controlSize(.small) }
                Button("Refresh") { refresh() }
            }.disabled(running)
        }
        .padding(20)
        .frame(width: 600, height: 580)
        .interactiveDismissDisabled(running)
        .alert(pending?.title ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { change in
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
            Button("Confirm", role: .destructive) { perform(change) }.disabled(!canChange)
        } message: { change in
            Text(change.message)
        }
    }

    @ViewBuilder
    private func current(_ status: EmergencyStopStatus) -> some View {
        Text(status.summary).font(.headline)
            .foregroundStyle(status.active || status.invalid ? Cisco.red : .primary)
        if status.invalid {
            Text("Hooks are blocking because the stop store or outage latch is invalid. Review the recovery instructions before using release --all --reset-store in the Command Palette.")
        } else if status.active {
            if (status.activeDirectives ?? []).isEmpty {
                Text("The gateway did not provide directive details. Check emergency-stop list in the Command Palette.")
            }
            ForEach(status.activeDirectives ?? [], id: \.directive.id) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(item.directive.mode.capitalized) · \(item.directive.scope.description)")
                        Text(item.directive.id).font(.caption.monospaced()).textSelection(.enabled)
                        if let expiry = item.expiresAtUnix, expiry > 0 {
                            Text("Expires \(Date(timeIntervalSince1970: Double(expiry)).formatted())").font(.caption)
                        } else {
                            Text("Until released").font(.caption)
                        }
                    }
                    Spacer()
                    if canChange {
                        Button("Release…") {
                            review("Release this stop?", "Release \(item.directive.id) for \(item.directive.scope.description)? Frozen processes may resume. Other stops remain in force.",
                                   EmergencyStopRequest.release(id: item.directive.id))
                        }
                    }
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New stop").font(.headline)
            Picker("Mode", selection: $request.mode) {
                ForEach(EmergencyStopMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue.capitalized).tag(mode)
                }
            }.pickerStyle(.segmented)
            Text(request.mode.impact).font(.callout).foregroundStyle(.secondary)
            HStack {
                Picker("Scope", selection: $request.connector) {
                    Text("All agents").tag("")
                    ForEach(appState.activeConnectorNames, id: \.self) { name in Text(name).tag(name) }
                }
                Picker("Expires", selection: $request.duration) {
                    ForEach(EmergencyStopRequest.durations, id: \.self) { duration in
                        Text(duration.isEmpty ? "Until released" : duration).tag(duration)
                    }
                }
            }
            if request.mode == .deny || request.mode == .halt {
                Toggle("Also stop running sandboxes", isOn: $request.stopSandboxes)
            }
            Text("Use the Command Palette for account scope, multiple connectors, release all or issuer recovery.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Review Emergency Stop…", role: .destructive) {
                review("Engage Emergency Stop?", request.review, request.arguments)
            }
            .disabled(status?.enabled == false || status?.invalid == true
                      || (!request.connector.isEmpty && !appState.activeConnectorNames.contains(request.connector)))
        }
    }

    @ViewBuilder
    private func settings(_ status: EmergencyStopStatus) -> some View {
        Text("Gateway settings").font(.headline)
        if let enabled = status.enabled {
            setting("Allow new stops", "enabled", enabled ? "true" : "false", enabled ? "false" : "true")
        }
        ForEach(["sandbox", "process"], id: \.self) { layer in
            if let value = status.layers?[layer] {
                setting("\(layer.capitalized) layer", "layers." + layer, value, value == "auto" ? "off" : "auto")
            }
        }
        if let signed = status.signedInbox {
            Text("Signed inbox · \(signed ? "Enabled" : "Off") · Managed standalone only")
        }
        Text("Kernel exec denial requires Linux. Host firewall control is unavailable in this release.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func setting(_ title: String, _ key: String, _ value: String, _ next: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value == "true" ? "On" : value == "false" ? "Off" : value.capitalized).foregroundStyle(.secondary)
            if canChange {
                Button(next == "true" ? "Enable…" : next == "false" ? "Disable…" : "Set to \(next)…") {
                    review("Change Emergency Stop policy?",
                           "Set \(title) to \(next) in this installation. Existing stops are released separately. Check the gateway settings after saving.",
                           ["config", "set", "emergency_stop.\(key)", next])
                }
            }
        }
    }

    private func review(_ title: String, _ message: String, _ arguments: [String]) {
        pending = Change(title: title, message: message, arguments: arguments,
                         generation: appState.installationGeneration, epoch: status?.epoch)
    }

    private func perform(_ change: Change) {
        guard !running else { return }
        running = true
        resultText = ""
        Task {
            defer { running = false }
            guard canChange, change.generation == appState.installationGeneration,
                  change.epoch == status?.epoch else {
                resultText = "The installation or stop state changed. Review again."
                return
            }
            let result = await appState.runCommand(
                title: "Emergency Stop · \(change.arguments[1])", arguments: change.arguments,
                mutation: true, category: "enforce", origin: "Overview", refreshOnSuccess: change.arguments.first == "config"
            )
            guard change.generation == appState.installationGeneration else { return }
            resultText = result.succeeded
                ? "Command completed. Check Activity for warnings and verify the refreshed status."
                : "Command failed. Check Activity and verify the current state before retrying."
            refresh()
        }
    }
}
