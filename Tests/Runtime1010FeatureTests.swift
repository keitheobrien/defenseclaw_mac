import Foundation

@main enum Runtime1010FeatureTests {
    static func main() throws {
        let routing = Runtime1010Features.routing
        let model = routing.first { $0.id == "model-add" }!
        let values = ["name": "alias with spaces", "provider": "openai", "model": "model; $(literal)", "api": "chat\nresponses"]
        precondition(model.validation(values) == nil)
        let args = model.command(values)
        precondition(args == ["routing", "models", "add", "--provider=openai", "--model=model; $(literal)", "--api=chat", "--api=responses", "--", "alias with spaces"])
        precondition(model.validation(values.merging(["api-key-env": "not a variable"]) { _, b in b }) != nil)
        let price = Runtime1010Features.pricing.first { $0.id == "pricing-set" }!
        for bad in ["nan", "inf", "-1", "abc"] {
            precondition(price.validation(["target": "openai/model", "input": bad, "output": "1"]) != nil)
        }
        let explain = Runtime1010Features.guardrail[0]
        precondition(explain.validation(["input": "/private/tmp/decision.json"]) == nil)
        let config = Runtime1010Features.configuration
        let scope = ["setting": "guardrail.cascade.lanes.alignment", "profile": "engineering", "connector": "codex", "value": "\"alert\""]
        precondition(config.configKey(scope) == "guardrail.profiles.engineering.connectors.codex.cascade.lanes.alignment")
        precondition(config.validation(scope) == nil)
        precondition(config.validation(scope.merging(["profile": "a.b"]) { _, b in b }) != nil)
        precondition(config.validation(scope.merging(["value": "{bad}"]) { _, b in b }) != nil)
        let context = Runtime1010Features.context
        let contextValues = ["recent_user_turns": "2", "include_first_user_turn": "true", "include_tool_names": "false", "max_bytes": "8192", "per_turn_bytes": "2048"]
        precondition(context.validation(contextValues) == nil)
        precondition(context.configKey(contextValues) == "routing.context")
        precondition(RuntimeFeatureJSON.object(context.configurationValue(contextValues))?["recent_user_turns"] as? Int == 2)
        precondition(context.validation(contextValues.merging(["recent_user_turns": "9"]) { _, new in new }) != nil)
        precondition(Runtime1010Features.supported("1.0.10"))
        precondition(Runtime1010Features.supported("1.0.11"))
        precondition(!Runtime1010Features.supported("1.0.9"))
        precondition(!Runtime1010Features.supported(nil))
        for invalid in ["1.0.10.extra", "1..10", "1.0.-1"] {
            precondition(!Runtime1010Features.supported(invalid))
        }
        let available = CommandRegistry.paletteCommands(supportedSetupCommands: ["cowork"], runtimeVersion: "1.0.10")
        precondition(available.contains { $0.title == "routing status" })
        precondition(!CommandRegistry.paletteCommands(supportedSetupCommands: [], runtimeVersion: "1.0.9").contains { $0.arguments.first == "routing" })
        for verb in ["login", "run", "connect", "pull"] {
            precondition(CommandRegistry.all.filter { $0.arguments.starts(with: ["substrate", verb]) }.allSatisfy(\.requiresTerminal))
        }
        // The TUI's d on an Agent Substrate row: `substrate delete NAME --yes`
        // (sandbox_panel._substrate_delete). The form's argv ends the options
        // before the name, and only a name the launcher's list prints
        // (substrate_state._NAME, or atespace/name) reaches it.
        let substrate = Runtime1010Features.substrate
        let delete = substrate.first { $0.id == "substrate-delete" }!
        precondition(delete.mutation && !delete.terminal, "delete runs recorded, after review")
        precondition(delete.command(["name": "docs-agent"]) == ["substrate", "delete", "--yes", "--", "docs-agent"])
        precondition(delete.validation(["name": "docs-agent"]) == nil)
        precondition(delete.validation(["name": "team-a/docs-agent"]) == nil, "atespace/name disambiguates a shared name")
        precondition(delete.validation(["name": ""]) != nil, "a name is required")
        for unsafe in ["--all", "-y", "a b", "a/b/c", "docs;rm", "../x", "name\n--batch=1"] {
            precondition(delete.validation(["name": unsafe]) != nil, "refused agent name: \(unsafe)")
        }
        for id in ["substrate-connect", "substrate-pull"] {
            let action = substrate.first { $0.id == id }!
            precondition(action.terminal && action.validation(["name": "--help"]) != nil, "\(id) refuses a flag as a name")
            precondition(action.validation(["name": "docs-agent"]) == nil)
        }
        // The same check does not touch the routing forms' free-text names.
        precondition(model.validation(values) == nil)
        precondition(RuntimeFeatureJSON.object("not JSON") == nil)
        precondition(RuntimeFeatureJSON.records([NSNull(), ["name": "valid"]]).count == 1)
        let status = RuntimeFeatureJSON.object("{\"models\":[{\"alias\":\"fast\",\"provider\":\"openai\",\"model\":\"fixture\",\"locked\":true}],\"effective\":{\"budgets\":[{\"id\":\"daily\",\"limit_usd\":20,\"exceeded\":true}]}}")!
        let rows = RuntimeFeatureJSON.routingRows(status)
        precondition(rows.count == 2 && rows[0].detail.contains("locked") && rows[1].detail.contains("exceeded"))
        // routing_state._rule_text / _budget_text.
        let listed = RuntimeFeatureJSON.object(#"{"models":[],"rule_list":[{"id":"eng","match":{"groups":["eng","ops"],"connectors":["codex"]},"allow":["fast","smart"],"default":"fast"},{"id":"only-default","match":{"severity_at_least":"HIGH"},"default":"smart"},{"id":"no","match":{"users":["mallory"]},"action":"deny","message":"no"}],"effective":{"budgets":[{"id":"own","scope":"user","subject":"*","period":"month","limit_usd":20,"percent_used":42.4,"on_exceed":"warn"},{"id":"spent","scope":"user","subject":"*","period":"day","limit_usd":5,"spent_usd":1.5,"on_exceed":"deny"}]}}"#)!
        let listedRows = RuntimeFeatureJSON.routingRows(listed)
        precondition(listedRows.map(\.detail) == [
            "connectors=codex groups=eng,ops → allow fast,smart default fast",
            "severity_at_least=HIGH → default smart",
            "users=mallory → deny",
            "user: * · 42% used / $20.0000 per month · warn",
            "user: * · $1.5000 used / $5.0000 per day · deny",
        ], "\(listedRows.map(\.detail))")
        // routing_state._delete_action: the row's own Remove command.
        let removals = listedRows.compactMap { RuntimeFeatureJSON.removal(for: $0) }.map { $0.action.command($0.values) }
        precondition(removals == [["routing", "rules", "remove", "--", "eng"], ["routing", "rules", "remove", "--", "only-default"],
                                  ["routing", "rules", "remove", "--", "no"], ["routing", "budgets", "remove", "--", "own"],
                                  ["routing", "budgets", "remove", "--", "spent"]], "\(removals)")
        precondition(RuntimeFeatureJSON.removal(for: rows[0]).map { $0.action.command($0.values) } == ["routing", "models", "remove", "--", "fast"])
        // Runtime 1.0.13 long-context price tier (cmd_routing.routing_pricing_show).
        let priced = RuntimeFeatureJSON.object(#"{"version":"2026-12-01.1","models":[{"provider":"anthropic","model":"sonnet","input_per_mtok":3,"output_per_mtok":15,"long_context":{"above_input_tokens":200000,"input_per_mtok":6,"output_per_mtok":22.5,"cache_read_per_mtok":0.6}},{"provider":"openai","model":"fixture","input_per_mtok":1,"output_per_mtok":2}]}"#)!
        let prices = RuntimeFeatureJSON.records(priced["models"])
        let tier = RuntimeFeatureJSON.longContextTier(prices[0])
        precondition(tier?.title == "Long context (> 200,000 input tokens)", tier?.title ?? "nil")
        precondition(tier?.rows.map(\.label) == ["Input", "Output", "Cache read"] && tier?.rows.map(\.value) == ["$6.0000", "$22.5000", "$0.6000"],
                     "only the tier's own optional prices are listed")
        precondition(RuntimeFeatureJSON.longContextTier(prices[1]) == nil, "a row without a tier shows none")
        // cmd_routing rules add: severities are LOW..CRITICAL; --deny is a switch.
        let rule = routing.first { $0.id == "rule-add" }!
        precondition(rule.fields.first { $0.key == "severity-at-least" }?.choices == ["", "LOW", "MEDIUM", "HIGH", "CRITICAL"])
        precondition(rule.command(["id": "r", "users": "mallory", "deny": "true", "message": "not allowed"])
                     == ["routing", "rules", "add", "--users=mallory", "--deny", "--message=not allowed", "--", "r"])
        precondition(rule.command(["id": "r", "connectors": "codex", "allow": "fast"]) == ["routing", "rules", "add", "--connectors=codex", "--allow=fast", "--", "r"],
                     "an allow rule never sends --deny")
        precondition(rule.validation(["id": "r", "users": "mallory", "deny": "true", "allow": "fast"]) != nil)
        precondition(rule.validation(["id": "r", "users": "mallory", "message": "no"]) != nil)
        precondition(rule.validation(["id": "r", "users": "mallory", "deny": "true", "message": "no"]) == nil)
        precondition(RuntimeFeatureJSON.cost(nil) == "unknown")
        precondition(RuntimeFeatureJSON.cost(NSNull()) == "unknown")
        precondition(RuntimeFeatureJSON.cost(true) == "unknown")
        precondition(RuntimeFeatureJSON.cost(0) == "$0.0000")
        precondition(RuntimeFeatureJSON.cost(Double.nan) == "unknown")
        if CommandLine.arguments.count > 1 {
            let cases: [(String, [String: String])] = [
                ("model-add", ["name": "fixture", "provider": "openai", "model": "fixture-model"]),
                ("model-default", ["name": "fixture"]),
                ("rule-add", ["id": "fixture-rule", "connectors": "codex", "allow": "fixture", "default": "fixture"]),
                ("rule-move", ["id": "fixture-rule", "to": "1"]),
                ("budget-add", ["id": "fixture-budget", "scope": "user", "subject": "*", "period": "month", "limit-usd": "20", "on-exceed": "warn"]),
                ("pricing-set", ["target": "openai/fixture-model", "input": "1", "output": "2"]),
                ("budget-remove", ["id": "fixture-budget"]),
                ("rule-remove", ["id": "fixture-rule"])
            ]
            let actions = routing + Runtime1010Features.pricing
            let commands = cases.map { id, values in actions.first { $0.id == id }!.command(values) }
            let payload: [String: Any] = ["commands": commands, "configScript": Runtime1010Features.configScript, "contextValue": context.configurationValue(contextValues)]
            try JSONSerialization.data(withJSONObject: payload).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        }
        print("Runtime1010FeatureTests passed")
    }
}
