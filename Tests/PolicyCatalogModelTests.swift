import Foundation

// The catalog reader's process boundary is stubbed; these tests exercise the
// production decoder and action gate without importing a runtime or executing it.
enum CatalogCLIError: Error { case invalidJSON(String), commandFailed(String) }
actor CLIRunner {
    struct Result { var succeeded: Bool; var output: String }
    func locateRuntimePython() -> URL? { nil }
    func run(binary: URL? = nil, arguments: [String], standardInput: String? = nil,
             mutation: Bool) -> Result { Result(succeeded: false, output: "unused") }
}

@main
struct PolicyCatalogModelTests {
    static func main() throws {
        let row: [String: Any] = ["id": "one", "cells": ["global"], "detail": "Effective posture", "actions": []]
        func payload(_ ids: [String], cells: [String]? = nil) throws -> String {
            var entry = row
            if let cells { entry["cells"] = cells }
            let views = ids.map { ["id": $0, "scope": "", "title": $0, "columns": ["Name"],
                                   "rows": [entry], "empty": "", "error": ""] as [String: Any] }
            let data = try JSONSerialization.data(withJSONObject: ["scopes": ["global"], "views": views])
            return "runtime diagnostic\nDCPOLICY:" + String(decoding: data, as: UTF8.self)
        }
        let snapshot = try PolicyCatalogSnapshot.decode(payload(PolicyCatalogView.identifiers))
        precondition(snapshot.view("posture", scope: "global")?.rows.first?.matches("POSTURE") == true)
        for invalid in ["{}", try payload(["posture"]), try payload(PolicyCatalogView.identifiers, cells: [])] {
            do { _ = try PolicyCatalogSnapshot.decode(invalid); fatalError("Malformed catalog accepted") }
            catch { }
        }
        var action = PolicyCatalogAction(title: "Switch pack", group: "Rule pack",
                                        arguments: ["guardrail", "use-pack", "strict"], consequence: "Changes protection",
                                        weaker: false, mutation: true)
        precondition(!action.allowed, "pack switches require validation")
        action.validationArguments = ["guardrail", "validate-pack", "/fixture/strict.yaml", "--json"]
        precondition(action.allowed)
        action.arguments = ["setup", "reset", "--yes"]
        precondition(!action.allowed, "catalog cannot introduce unrelated commands")
        action.arguments = ["guardrail", "mode", "action\0"]
        precondition(!action.allowed)
        action.arguments = ["guardrail", "validate-pack", "/fixture/strict.yaml", "--json"]
        action.mutation = false
        precondition(action.allowed)
        action.arguments = ["guardrail", "mode", "action"]
        precondition(!action.allowed, "mutations cannot masquerade as validation")
        // The bridge's optional header / headline decode, and are absent on
        // a payload without them.
        var withHeader = try JSONSerialization.jsonObject(with: Data(try payload(PolicyCatalogView.identifiers)
            .split(separator: "\n").last!.dropFirst("DCPOLICY:".count).utf8)) as! [String: Any]
        precondition(snapshot.header == nil && snapshot.view("posture", scope: "global")?.headline == nil)
        withHeader["header"] = "● default policy · default pack"
        var views = withHeader["views"] as! [[String: Any]]
        views[0]["headline"] = "New sandboxes use the open pack (sandbox.pack); change it in Setup."
        withHeader["views"] = views
        let described = try PolicyCatalogSnapshot.decode(
            "DCPOLICY:" + String(decoding: try JSONSerialization.data(withJSONObject: withHeader), as: UTF8.self))
        precondition(described.header == "● default policy · default pack")
        precondition(described.views.contains { $0.headline?.contains("(sandbox.pack)") == true })

        // screens/rule_pack_picker "Custom folder…": a template the app
        // resolves to a validated use-pack command.
        let template = PolicyCatalogAction(title: "guardrail use-pack {folder} for codex", group: "Rule pack",
                                           arguments: ["guardrail", "use-pack", "{folder}", "--connector", "codex"],
                                           consequence: "Use {name} ({folder}) for codex.", weaker: false, mutation: true,
                                           customFolder: true, weakerNames: ["permissive"])
        precondition(!template.allowed, "an unresolved template can never run")
        guard let custom = template.resolvingCustomFolder("/packs/team//rules/") else { fatalError("folder resolves") }
        precondition(custom.arguments == ["guardrail", "use-pack", "/packs/team/rules", "--connector", "codex"], "\(custom.arguments)")
        precondition(custom.validationArguments == ["guardrail", "validate-pack", "/packs/team/rules", "--json"])
        precondition(custom.allowed && !custom.weaker && custom.customFolder == nil)
        precondition(custom.consequence == "Use rules (/packs/team/rules) for codex." && custom.title == "guardrail use-pack /packs/team/rules for codex")
        precondition(template.resolvingCustomFolder("/packs/permissive")?.weaker == true, "a folder named like a looser preset is flagged")
        precondition(template.resolvingCustomFolder("relative/pack") == nil && template.resolvingCustomFolder("/") == nil
                     && template.resolvingCustomFolder("") == nil, "only an absolute folder is accepted")
        precondition(action.resolvingCustomFolder("/packs/x") == nil, "only the template resolves")
        print("Policy catalog model tests passed")
    }
}
