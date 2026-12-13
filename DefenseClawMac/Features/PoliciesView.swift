// Copyright 2026 Cisco Systems, Inc. and its affiliates
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

struct PoliciesView: View {
    @Environment(AppState.self) private var appState
    @State private var snapshot: PolicyCatalogSnapshot?
    @State private var viewID = "posture"
    @State private var scope = "global"
    @State private var selection: String?
    @State private var search = ""
    @State private var loading = false
    @State private var running = false
    @State private var error: String?
    @State private var output = ""
    @State private var pending: PolicyCatalogAction?
    @State private var acknowledgeWeaker = false
    @State private var loadedGeneration = -1
    @State private var loadedSignature = ""

    private var catalog: PolicyCatalogView? { snapshot?.view(viewID, scope: scope) }
    private var rows: [PolicyCatalogRow] { catalog?.rows.filter { $0.matches(search) } ?? [] }
    private var selected: PolicyCatalogRow? { rows.first { $0.id == selection } }
    private var current: Bool {
        loadedGeneration == appState.installationGeneration
            && loadedSignature == appState.installationContext.diskSignature && error == nil
            && catalog?.error.isEmpty == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // policy_state.PoliciesPanelModel.header: the active policy, the
            // global pack and how much of the catalog is in use.
            if let header = snapshot?.header, !header.isEmpty {
                Text(header).font(.callout.weight(.medium)).textSelection(.enabled)
            }
            HStack {
                Picker("View", selection: $viewID) {
                    ForEach(Array(zip(PolicyCatalogView.identifiers, PolicyCatalogView.titles)), id: \.0) { id, title in
                        Text(title).tag(id)
                    }
                }.frame(maxWidth: 300)
                if ["optin", "families"].contains(viewID) {
                    Picker("Scope", selection: $scope) {
                        ForEach(snapshot?.scopes ?? ["global"], id: \.self) { Text($0).tag($0) }
                    }.frame(maxWidth: 240)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button("Refresh") { Task { await load() } }.disabled(loading || running)
            }
            // The view's own status line (PoliciesPanelModel.headline), e.g.
            // which sandbox pack new sandboxes use; the fixed text is the
            // fallback while the catalog loads.
            HStack(alignment: .firstTextBaseline) {
                Text(catalog?.headline?.nonEmpty ?? (viewID == "policies"
                     ? "The active policy uses global guardrail levels; inactive policy changes take effect on activation."
                     : "Levels apply to tool calls, prompts, completions and LLM traffic, including inherited values."))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer(minLength: 8)
                if let link = DocsLinks.policyViews[viewID] {
                    DocsLearnMoreLink(link)
                        .font(.caption)
                }
            }
            if let message = error ?? catalog?.error, !message.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Cisco.orange).textSelection(.enabled)
            }
            if rows.isEmpty {
                DCEmptyState(title: loading ? "Loading policies" : (search.isEmpty ? "No rows" : "No matching rows"),
                             message: catalog?.empty ?? "The policy catalog has not been loaded. Refresh to retry.",
                             systemImage: "shield.lefthalf.filled")
            } else {
                // Use a native selectable table and keep all runtime columns in its
                // summary. The detail exposes untruncated values and consequences.
                Table(rows, selection: $selection) {
                    TableColumn("Name / scope") { row in
                        Text(row.cells.prefix(2).joined(separator: " ")).font(.callout.weight(.medium))
                    }.width(min: 160, ideal: 220)
                    TableColumn("Effective settings") { row in
                        Text(summary(row)).font(.dcCell).lineLimit(1)
                    }
                }
            }
            if !output.isEmpty {
                DisclosureGroup("Last command output (also in Activity)") {
                    ScrollView { Text(output).font(.caption.monospaced()).textSelection(.enabled) }
                        .frame(maxHeight: 150)
                }
            }
        }
        .padding(16)
        // Keep the controls at the top while the catalog loads.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Same right-hand detail pane as Alerts, Audit and Logs: labeled
        // settings, the row's actions, then the runtime's full explanation.
        .dcInspector(isPresented: Binding(
            get: { selected != nil },
            set: { if !$0 { selection = nil } }
        )) {
            if let row = selected { policyInspector(row) }
        }
        .searchable(text: $search, prompt: "Search policy settings and details")
        .task(id: appState.installationGeneration) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .dcRefreshPanel)) { _ in Task { await load() } }
        .onChange(of: viewID) { _, _ in selection = nil }
        .onChange(of: scope) { _, _ in selection = nil }
        .sheet(item: $pending) { action in
            VStack(alignment: .leading, spacing: 16) {
                Text(action.title).font(.headline)
                ScrollView { Text(action.consequence).textSelection(.enabled) }.frame(maxHeight: 240)
                Text((["defenseclaw"] + action.arguments).map(ShellQuoting.quote).joined(separator: " "))
                    .font(.caption.monospaced()).textSelection(.enabled)
                if action.weaker {
                    Label("This reduces protection", systemImage: "exclamationmark.shield")
                        .foregroundStyle(Cisco.red)
                    Toggle("I understand and want to reduce protection", isOn: $acknowledgeWeaker)
                }
                HStack {
                    Button("Cancel") { pending = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(action.mutation ? "Apply change" : "Validate") { execute(action) }
                        .disabled(!current || !action.allowed || running
                                  || (action.weaker && !acknowledgeWeaker)
                                  || (action.mutation && !appState.installationMutationsAllowed))
                }
            }.padding(20).frame(width: 560)
        }
    }

    private func policyInspector(_ row: PolicyCatalogRow) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                DCInspectorHeader(row.cells.prefix(2).joined(separator: " "), onClose: { selection = nil })
                KeyValueGrid(pairs: zip(catalog?.columns ?? [], row.cells).map { ($0, $1) }.filter { !$0.1.isEmpty })
                let groups = actionGroups(row)
                if !groups.isEmpty {
                    Divider()
                    DCInspectorSectionTitle("Actions")
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(groups, id: \.self) { group in
                            Menu(group) {
                                ForEach(row.actions.filter { $0.group == group && $0.allowed }) { action in
                                    Button(action.title) {
                                        acknowledgeWeaker = false
                                        pending = action
                                    }
                                    .disabled(action.mutation && !appState.installationMutationsAllowed)
                                }
                            }
                            .fixedSize()
                        }
                        // The rule-pack picker's "Custom folder…": a pack
                        // outside the discovered list, validated like the rest.
                        if let template = row.actions.first(where: { $0.customFolder == true }) {
                            HStack {
                                Button("Custom Rule Pack Folder…") { chooseCustomFolder(template) }
                                    .disabled(!appState.installationMutationsAllowed)
                                DocsLearnMoreLink(.customRulePack)
                                    .font(.caption)
                            }
                        }
                    }
                    .disabled(running || loading || !current)
                }
                if !row.detail.isEmpty {
                    Divider()
                    DCInspectorSectionTitle("Details")
                    Text(row.detail)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
        }
    }

    private func summary(_ row: PolicyCatalogRow) -> String {
        zip(catalog?.columns ?? [], row.cells).map { "\($0): \($1)" }.joined(separator: " · ")
    }

    private func actionGroups(_ row: PolicyCatalogRow) -> [String] {
        var seen = Set<String>()
        // A group is listed for the actions that can run; the custom-folder
        // template has its own button.
        return row.actions.filter(\.allowed).map(\.group).filter { seen.insert($0).inserted }
    }

    /// Pick the folder that holds a rule pack, then review the same
    /// `guardrail use-pack` command the listed packs use. Nothing runs until
    /// the review sheet is confirmed, and the folder is validated first.
    private func chooseCustomFolder(_ template: PolicyCatalogAction) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder that holds the rule pack's rules."
        guard panel.runModal() == .OK, let folder = panel.url?.path,
              let action = template.resolvingCustomFolder(folder) else { return }
        acknowledgeWeaker = false
        pending = action
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let generation = appState.installationGeneration
        let signature = appState.installationContext.diskSignature
        if loadedGeneration != generation {
            snapshot = nil
            selection = nil
            pending = nil
        }
        // The Chains view's Secret flow summary needs the gateway's live
        // view (policy_panel._load_secret_flow); a gateway that cannot be
        // read is reported as such, with the configured settings still shown.
        var secretFlowJSON: String?
        var secretFlowError: String?
        do {
            secretFlowJSON = try await appState.gateway.secretFlowJSON()
        } catch {
            secretFlowError = appState.gatewayReachable ? "the gateway did not answer the secret-flow view" : "gateway not reachable"
        }
        do {
            let fresh = try await PolicyCatalog.load(
                using: appState.cli, secretFlowJSON: secretFlowJSON, secretFlowError: secretFlowError)
            guard generation == appState.installationGeneration,
                  signature == appState.installationContext.diskSignature else { return }
            snapshot = fresh
            if !fresh.scopes.contains(scope) { scope = fresh.scopes.first ?? "global" }
            loadedGeneration = generation
            loadedSignature = signature
            error = nil
        } catch {
            guard generation == appState.installationGeneration else { return }
            self.error = error.localizedDescription
        }
    }

    private func execute(_ action: PolicyCatalogAction) {
        guard current, action.allowed, !running,
              !action.weaker || acknowledgeWeaker,
              !action.mutation || appState.installationMutationsAllowed else { return }
        pending = nil
        running = true
        Task {
            defer { running = false }
            if let validation = action.validationArguments {
                let checked = await appState.runCommand(title: "Validate selected rule pack", arguments: validation,
                                                        mutation: false, category: "policy", origin: "Policies")
                let payload = checked.output.data(using: .utf8).flatMap {
                    (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
                }
                guard checked.succeeded, payload?["valid"] as? Bool == true else {
                    output = "Rule pack was not changed because validation did not pass.\n" + checked.output
                    return
                }
            }
            guard current else {
                output = "The installation or policy changed during validation. Refresh and review the action again."
                return
            }
            let result = await appState.runCommand(title: action.title, arguments: action.arguments,
                                                  mutation: action.mutation, category: "policy", origin: "Policies",
                                                  refreshOnSuccess: action.mutation)
            output = result.output.isEmpty ? "Exit \(result.exitCode)" : result.output
            await load()
        }
    }
}
