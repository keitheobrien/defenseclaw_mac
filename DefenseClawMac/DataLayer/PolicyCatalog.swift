// Copyright 2026 Cisco Systems, Inc. and its affiliates
// SPDX-License-Identifier: Apache-2.0

import Foundation

struct PolicyCatalogSnapshot: Decodable, Sendable {
    var scopes: [String]
    var views: [PolicyCatalogView]
    /// The panel header (policy_state.PoliciesPanelModel.header):
    /// "● default policy · default pack · 1 of 5 opt-in packs · 26 chains (4 can block)".
    var header: String?

    func view(_ id: String, scope: String) -> PolicyCatalogView? {
        views.first { $0.id == id && ($0.scope.isEmpty || $0.scope == scope) }
    }

    static func decode(_ output: String) throws -> Self {
        guard let line = output.split(separator: "\n").first(where: { $0.hasPrefix("DCPOLICY:") }),
              let data = String(line.dropFirst("DCPOLICY:".count)).data(using: .utf8) else {
            throw CatalogCLIError.invalidJSON("Policy catalog marker missing")
        }
        let snapshot = try JSONDecoder().decode(Self.self, from: data)
        guard Set(snapshot.views.map(\.id)) == Set(PolicyCatalogView.identifiers),
              snapshot.views.allSatisfy({ view in
                  view.rows.allSatisfy { $0.cells.count == view.columns.count }
              }) else {
            throw CatalogCLIError.invalidJSON("Incomplete policy catalog")
        }
        return snapshot
    }
}

struct PolicyCatalogView: Decodable, Sendable {
    static let identifiers = ["posture", "optin", "chains", "families", "policies", "packs", "sandbox_packs"]
    static let titles = ["Posture", "Opt-in packs", "Chains", "Rule families", "Policies", "Rule packs", "Sandbox packs"]
    var id: String
    var scope: String
    var title: String
    var columns: [String]
    var rows: [PolicyCatalogRow]
    var empty: String
    var error: String
    /// The view's status line for its scope
    /// (policy_state.PoliciesPanelModel.headline), e.g. "New sandboxes use
    /// the open pack (sandbox.pack); change it in Setup.".
    var headline: String?
}

struct PolicyCatalogRow: Decodable, Sendable, Identifiable {
    var id: String
    var cells: [String]
    var detail: String
    var actions: [PolicyCatalogAction]

    func matches(_ query: String) -> Bool {
        query.isEmpty || (cells.joined(separator: " ") + " " + detail).localizedCaseInsensitiveContains(query)
    }
}

struct PolicyCatalogAction: Decodable, Sendable, Identifiable {
    var title: String
    var group: String
    var arguments: [String]
    var consequence: String
    var weaker: Bool
    var mutation: Bool
    var validationArguments: [String]?
    /// The rule-pack picker's "Custom folder…" (screens/rule_pack_picker): a
    /// template whose `{folder}` argument the app fills in with the folder the
    /// user chooses. `weakerNames` are the preset names that would loosen the
    /// scope (policy_state.pack_weakens goes by the folder's name).
    var customFolder: Bool?
    var weakerNames: [String]?
    var id: String { arguments.joined(separator: "\u{1f}") }

    /// The concrete `guardrail use-pack <folder>` action for a chosen pack
    /// folder, validated before it runs like any other pack switch
    /// (policy_panel._rule_pack_flow). Nil unless this is the template and
    /// the folder is an absolute path.
    func resolvingCustomFolder(_ folder: String) -> PolicyCatalogAction? {
        guard customFolder == true, arguments.prefix(3) == ["guardrail", "use-pack", "{folder}"] else { return nil }
        let path = (folder as NSString).standardizingPath
        guard path.hasPrefix("/"), path != "/", !path.contains("\0"), !path.contains("\n") else { return nil }
        let name = (path as NSString).lastPathComponent
        var resolved = self
        resolved.title = title.replacingOccurrences(of: "{folder}", with: path)
        resolved.arguments = arguments.map { $0 == "{folder}" ? path : $0 }
        resolved.consequence = consequence
            .replacingOccurrences(of: "{folder}", with: path)
            .replacingOccurrences(of: "{name}", with: name)
        resolved.weaker = (weakerNames ?? []).contains(name)
        resolved.validationArguments = ["guardrail", "validate-pack", path, "--json"]
        resolved.customFolder = nil
        return resolved
    }

    /// The catalog can only propose the policy commands this UI advertises.
    /// Execution always goes through the selected CLI, never a returned binary.
    var allowed: Bool {
        guard arguments.count >= 3, !arguments.contains(where: { $0.contains("\0") }) else { return false }
        if arguments.prefix(2) == ["guardrail", "use-pack"] {
            guard let validationArguments, validationArguments.count == 4,
                  validationArguments.prefix(2) == ["guardrail", "validate-pack"],
                  validationArguments.last == "--json" else { return false }
        }
        if !mutation { return arguments.prefix(2) == ["guardrail", "validate-pack"] && arguments.last == "--json" }
        if arguments[0] == "guardrail" {
            return ["mode", "block-at", "alert-at", "hilt", "use-pack", "protection"].contains(arguments[1])
        }
        return arguments.prefix(2) == ["policy", "activate"]
            || arguments.prefix(3) == ["policy", "edit", "guardrail"]
    }
}

enum PolicyCatalog {
    /// `secretFlowJSON` is the gateway's GET /v1/guardrail/secret-flow body
    /// (policy_panel._load_secret_flow reads it for the Chains view);
    /// `secretFlowError` says why it could not be read. One of them should be
    /// set, so the summary never reports an unread gateway as "no hits".
    static func load(
        using cli: CLIRunner,
        secretFlowJSON: String? = nil,
        secretFlowError: String? = nil
    ) async throws -> PolicyCatalogSnapshot {
        guard let python = await cli.locateRuntimePython(),
              let script = Bundle.main.url(forResource: "policy_catalog_bridge", withExtension: "py") else {
            throw CatalogCLIError.commandFailed("The policy catalog needs a compatible DefenseClaw runtime and the app's policy reader. Refresh after updating the runtime.")
        }
        let packs = await cli.run(arguments: ["sandbox", "pack", "list", "-o", "json"], mutation: false)
        var payload: [String: String] = packs.succeeded
            ? ["sandbox_json": packs.output]
            : ["sandbox_error": "Sandbox pack catalog unavailable: " + packs.output]
        if let secretFlowJSON, !secretFlowJSON.isEmpty {
            payload["secret_flow_json"] = secretFlowJSON
        } else {
            payload["secret_flow_error"] = secretFlowError?.isEmpty == false ? secretFlowError : "gateway not reachable"
        }
        let input = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        let result = await cli.run(binary: python, arguments: [script.path], standardInput: input, mutation: false)
        guard result.succeeded else {
            throw CatalogCLIError.commandFailed("Policy catalog could not be read. " + result.output)
        }
        return try PolicyCatalogSnapshot.decode(result.output)
    }
}
