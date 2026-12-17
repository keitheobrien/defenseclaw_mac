import Foundation

@main
struct ConnectorInventoryCompatibilityTests {
    static func main() {
        runtimeV1Inventory()
        skillDirectoriesMatchCurrentConnectors()
        mcpSourcesMatchCurrentConnectors()
        retiredConnectorsHaveNoInventorySources()
        print("ConnectorInventoryCompatibilityTests passed")
    }

    private static func runtimeV1Inventory() {
        let alerts = RuntimeV1Alerts.parse(#"[{"id":"compat","timestamp":"2026-10-12T12:00:00Z","action":"tool-result-pii-alert","severity":"ERROR","target":"tool","agent_identity_id":"agent-1","decision":"result withheld","secret":"never project"}]"#)
        expect(alerts?.first?.severity == .high && alerts?.first?.target == "tool", "canonical compatibility alerts retain actionable severity and target")
        expect(alerts?.first?.runtimeFacts.contains { $0.value == "agent-1" } == true, "canonical alert agent attribution is retained")
        expect(alerts?.first?.runtimeFacts.contains { $0.value == "never project" } == false, "alert projection omits unlisted metadata")
        let blocked = RuntimeV1Alerts.parse(#"[{"id":"finding","timestamp":"2026-10-12T12:00:00Z","action":"scan-finding","severity":"HIGH","decision":"blocked (action mode)"}]"#)!.first!
        expect(blocked.isBlockClass && AlertRow.audit(blocked).kind == "scan", "canonical findings retain scan and block filters")
        expect(RuntimeV1Alerts.parse("[]")?.isEmpty == true, "valid empty alert queue")
        // The keys `defenseclaw alerts --json` prints at 1.0.13, with the
        // TUI's fact labels (tui/panels/alerts.py::detail_pairs).
        let cowork = RuntimeV1Alerts.parse(#"[{"id":"f1","timestamp":"2026-12-12T21:25:34.829355+00:00","action":"scan-finding","severity":"HIGH","target":"claudecode:PreToolUse","connector":"claudecode","surface":"cowork","details":"scanner=hook-rules","rule":"SEC-AWS-KEY: AWS access key","scanner":"hook-rules","decision":"would block (observe mode)","location":"skill/run.sh:3","user":"alex","agent_identity_id":"agt-1","agent_instance_id":"ais-1","session_id":"sess-1","agent_depth":0,"description":"What it means","next_step":"What to do"}]"#)!.first!
        func fact(_ label: String) -> String { cowork.fact(label) }
        expect(fact("Surface") == "Cowork (Claude Code)" && cowork.target == "cowork:PreToolUse" && cowork.storedTarget == "claudecode:PreToolUse",
               "a Cowork alert names its surface and keeps the stored target for history: \(cowork.target)")
        expect(fact("Rule") == "SEC-AWS-KEY: AWS access key" && fact("Scanner") == "hook-rules" && fact("Decision") == "would block (observe mode)"
               && fact("Location") == "skill/run.sh:3", "finding facts keep the runtime's values")
        expect(fact("User") == "alex" && fact("Agent") == "agt-1" && fact("Instance") == "ais-1" && fact("Session") == "sess-1"
               && fact("Depth") == "0 (main agent)", "agent facts use the TUI's labels: \(cowork.runtimeFacts.map(\.label))")
        expect(fact("Description") == "What it means" && fact("Next step") == "What to do" && cowork.sessionID == "sess-1",
               "sandbox finding guidance and the session id are carried")
        expect(AlertRow.audit(cowork).displayDetails == "SEC-AWS-KEY: AWS access key · would block (observe mode)",
               "the Details cell shows rule and decision")
        let subAgent = RuntimeV1Alerts.parse(#"[{"id":"f2","timestamp":"2026-12-12T21:25:34Z","action":"scan-finding","severity":"LOW","target":"codex:PreToolUse","surface":"","agent_depth":2}]"#)!.first!
        expect(subAgent.fact("Depth") == "2 (sub-agent)" && subAgent.fact("Surface").isEmpty && subAgent.storedTarget.isEmpty
               && subAgent.target == "codex:PreToolUse", "other surfaces keep their target; depth names a sub-agent")
        expect(RuntimeV1Alerts.coworkHookTarget("PreToolUse", surface: "cowork") == "cowork PreToolUse"
               && RuntimeV1Alerts.coworkHookTarget("cowork:Stop", surface: "Cowork") == "cowork:Stop"
               && RuntimeV1Alerts.coworkHookTarget("", surface: "cowork") == "cowork", "cowork target spellings")
        expect(RuntimeV1Alerts.parse(#"[{"id":"broken"}]"#) == nil, "malformed alerts are not clean success")
        let rows = RuntimeV1Inventory.ideRows(["ide_plugins": [["plugin_id": "fixture.ai", "ide_product": "Code", "user_name": "fixture", "enabled": "disabled", "is_ai": true, "version": "2.0", "secret": "never project"]]])
        expect(rows.count == 1 && rows[0].category == .idePlugins, "IDE-only scan is represented")
        // Enablement reads as `defenseclaw agent ide-plugins` words it (yes / no / client side / unknown).
        expect(rows[0].status == "no" && rows[0].detail.contains("AI extension"), "IDE filter fields retain enablement and AI classification: \(rows[0].status)")
        let remote = RuntimeV1Inventory.ideRows(["ide_plugins": [["plugin_id": "x", "ide_product": "PyCharm", "ide_version": "2026.2", "remote_kind": "jetbrains_remote_dev", "enabled": "client_side_unknown", "user": "a"],
                                                                 ["plugin_id": "y", "ide_product": "Code", "scope": "remote", "user": "b"]],
                                                 "summary": ["ide_plugins": ["partial": true]]])
        expect(remote[0].status == "client side" && remote[0].detail.hasPrefix("PyCharm 2026.2 (remote dev)"), "a remote-dev plugin names its IDE, version and location: \(remote[0].detail)")
        expect(remote[1].status == "unknown" && remote[1].detail.hasPrefix("Code (remote)"), "a remote scope without a kind reads remote: \(remote[1].detail)")
        expect(RuntimeV1Inventory.idePluginsPartial(["summary": ["ide_plugins": ["partial": true]]]) && !RuntimeV1Inventory.idePluginsPartial([:]), "a bounded scan is partial")
        expect(RuntimeV1Inventory.ideCountSummary(rows + remote) == "3 (1 AI, 1 disabled, 3 users)", "IDE count summary: \(RuntimeV1Inventory.ideCountSummary(rows + remote))")
        expect(rows[0].fields.contains { $0.value == "fixture" }, "IDE user identity is retained")
        expect(!rows[0].fields.contains { $0.value == "never project" }, "only allowlisted IDE fields are displayed")
        let result = RuntimeV1Inventory.agentRows(#"{"identities":[{"agent_id":"agent-1","connector":"codex","user_id":"fixture","sessions_seen":3}],"total":20,"next_cursor":"next"}"#)
        expect(result?.items.first?.name == "agent-1" && result?.items.first?.connector == "codex", "stable agent ids retain connector scope")
        expect(result?.note.contains("1 of 20") == true, "bounded identity lists disclose omitted rows")
        expect(result?.partial == true, "truncated identities mark Agents and the total as partial")
        let cursor = RuntimeV1Inventory.agentRows(#"{"identities":[{"agent_id":"a"}],"next_cursor":"more"}"#)
        expect(cursor?.partial == true && cursor?.note.contains("+") == true, "a cursor without a total means more rows")
        let duplicate = RuntimeV1Inventory.agentRows(#"{"identities":[{"agent_id":"a"},{"agent_id":"a"}],"total":2}"#)
        expect(duplicate?.partial == false, "normalizing duplicate roots does not imply a truncated page")
        expect(RuntimeV1Inventory.agentRows("not JSON") == nil, "malformed identities are not empty success")
        expect(RuntimeV1Inventory.agentRows(#"{"identities":[]}"#)?.items.isEmpty == true, "empty valid identity inventory is accepted")
        // Runtime 1.0.13: one row per agent and claimed config root
        // (inventory_state.InventoryAgent.from_identity, _row_key).
        let roots = RuntimeV1Inventory.agentRows(#"{"identities":[{"agent_id":"agent-1","connector":"claudecode","user_name":"fixture","install_fp":"/Users/fixture/.claude","first_seen":"2026-10-01T00:00:00Z","last_seen":"2026-10-02T00:00:00Z","sessions_seen":4,"subagents_seen":2},{"agent_id":"agent-1","connector":"claudecode","user_name":"fixture","install_fp":"/Users/fixture/.claude","install_hint":"/work/a","sessions_seen":1,"dropped_roots":3},{"agent_id":"agent-1","connector":"claudecode","user_name":"fixture","install_hint":"/work/b/"},{"agent_id":"agent-1","connector":"claudecode","user_name":"fixture","install_hint":"/work//b"}],"total":4}"#)!.items
        expect(roots.count == 3 && Set(roots.map(\.id)).count == 3, "claimed roots of one agent are distinct rows; a respelled hint is the same row: \(roots.map(\.id))")
        expect(roots[0].path == "/Users/fixture/.claude" && roots[1].path == "(agent claims /work/a)" && roots[2].path == "(agent claims /work/b/)",
               "the workspace cell leads with a claimed root: \(roots.map(\.path))")
        func field(_ item: InventoryItem, _ label: String) -> String? { item.fields.first { $0.label == label }?.value }
        expect(field(roots[0], "Config root") == "/Users/fixture/.claude" && field(roots[0], "Claimed root") == nil, "config root is shown; an absent claimed root is not")
        expect(field(roots[0], "Sub-agents") == "2" && field(roots[0], "Dropped roots") == nil, "sub-agents are counted; dropped roots appear only when above zero")
        expect(field(roots[1], "Claimed root") == "/work/a" && field(roots[1], "Dropped roots") == "3" && field(roots[1], "Sub-agents") == "0",
               "a claimed-root row shows both roots and its dropped count")
        expect(roots[0].fields.map(\.label) == ["Agent Id", "Connector", "User Name", "Config root", "First Seen", "Last Seen", "Sessions Seen", "Sub-agents"],
               "identity detail keeps the runtime's order: \(roots[0].fields.map(\.label))")
        // inventory_state.filtered_skills / filtered_plugins: exact state, not a substring.
        let warned = InventoryItem(category: .skills, name: "s", version: "", path: "", detail: "not ready · would be blocked if eligible", verdict: "warning")
        expect(RuntimeV1Inventory.statusFilterMatches(warned, filter: "warning") && !RuntimeV1Inventory.statusFilterMatches(warned, filter: "blocked")
                && !RuntimeV1Inventory.statusFilterMatches(warned, filter: "eligible"), "a word in the detail does not match a status chip")
        let ready = InventoryItem(category: .skills, name: "s", version: "", path: "", detail: "eligible · bundled", verdict: "blocked")
        expect(RuntimeV1Inventory.statusFilterMatches(ready, filter: "eligible") && RuntimeV1Inventory.statusFilterMatches(ready, filter: "blocked"), "skill chips read eligibility and verdict")
        let loaded = InventoryItem(category: .plugins, name: "p", version: "", path: "", detail: "loaded", verdict: "", status: "loaded")
        expect(RuntimeV1Inventory.statusFilterMatches(loaded, filter: "loaded") && !RuntimeV1Inventory.statusFilterMatches(loaded, filter: "disabled")
                && !RuntimeV1Inventory.statusFilterMatches(loaded, filter: "blocked"), "plugin chips read status and verdict")
        // inventory_state.load_args / FAST_SCAN_CATEGORIES.
        expect(RuntimeV1Inventory.scanArguments(hasActiveConnector: true, fast: false) == ["aibom", "scan", "--json"], "a full scan names no scope")
        expect(RuntimeV1Inventory.scanArguments(hasActiveConnector: true, fast: true) == ["aibom", "scan", "--json", "--only", "skills,plugins,mcp"],
               "a fast scan covers skills, plugins and MCP servers")
        expect(RuntimeV1Inventory.scanArguments(hasActiveConnector: false, fast: true) == ["aibom", "scan", "--json", "--only", "ide_plugins"],
               "without a connector only IDE plugins are scanned")
        // inventory_state.summary_table_rows.
        let summary = RuntimeV1Inventory.summaryRows([
            "connector": "claudecode", "version": "1.0.13", "generated_at": "2026-12-12T10:00:00Z",
            "connector_home": "/Users/fixture/.claude", "connector_config_files": ["/Users/fixture/.claude/settings.json"],
            "summary": [
                "total_items": 21, "skills": ["count": 12, "eligible": 9], "plugins": ["count": 4, "loaded": 3, "disabled": 1],
                "mcp": ["count": 2], "rules": ["count": 1], "tools": ["count": 0], "model_providers": ["count": 1], "memory": ["count": 0],
                "errors": 0, "limitations": 2,
                "policy_skills": ["clean": 8, "warning": 1, "blocked": 0, "unscanned": 3],
                "scan_skills": ["scanned": 9, "unscanned": 3, "total_findings": 4], "scan_plugins": ["scanned": 0, "unscanned": 0, "total_findings": 0],
            ],
        ])
        func row(_ label: String) -> String? { summary.first { $0.label == label }?.value }
        expect(row("AIBOM version") == "1.0.13" && row("Generated") == "2026-12-12T10:00:00Z" && row("Config") == "/Users/fixture/.claude/settings.json",
               "the snapshot's version, time and config are listed")
        expect(row("Source") == "Claude Code (claudecode)" && row("Home") == "/Users/fixture/.claude", "source names the connector")
        expect(row("Skills") == "12 (9 eligible)" && row("Plugins") == "4 (3 loaded, 1 disabled)", "counts carry their roll-ups: \(row("Skills") ?? "")")
        expect(row("Rules") == "1 (list them with: defenseclaw aibom scan)" && row("Total items") == "21", "rules are counted")
        expect(row("Errors") == nil && row("Unsupported capabilities") == "2 (informational)", "zero errors are omitted; limitations are informational")
        expect(row("Skill policy verdicts") == "1 warning  8 clean  3 unscanned" && row("Plugin policy verdicts") == nil, "verdict roll-up: \(row("Skill policy verdicts") ?? "")")
        expect(row("Skill scan coverage") == "9 scanned  3 unscanned  4 findings" && row("Plugin scan coverage") == nil, "scan coverage roll-up")
        // gateway.claimed_root_key.
        for (hint, key) in [("", ""), ("  /work/a/  ", "/work/a"), ("/work//a/./b/..", "/work/a"), ("C:\\Users\\Fixture\\", "c:/users/fixture"),
                            ("\\\\Server\\Share\\x", "//server/share/x"), ("/Work/A", "/Work/A"), ("c:", "c:"), ("///x", "//x"), ("C:/İ", "c:/i")] {
            expect(RuntimeV1Inventory.claimedRootKey(hint) == key, "claimed root key of \(hint): \(RuntimeV1Inventory.claimedRootKey(hint)) != \(key)")
        }
    }

    private static func skillDirectoriesMatchCurrentConnectors() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        expect(
            SkillScanner.skillDirs(connector: "devin")
                == ["\(home)/.config/devin/skills", "\(home)/.agents/skills"],
            "Devin skill directories match the current runtime contract"
        )
        expect(
            SkillScanner.skillDirs(connector: "antigravity")
                == ["\(home)/.gemini/config/skills", "\(home)/.gemini/antigravity-cli/skills"],
            "Antigravity skill directories match the current runtime contract"
        )
        expect(
            SkillScanner.skillDirs(connector: "amp")
                == [
                    "\(home)/.config/agents/skills",
                    "\(home)/.agents/skills",
                    "\(home)/.config/amp/skills",
                    "\(home)/.claude/skills",
                ],
            "Amp skill directories match the current runtime contract"
        )
        let codex = SkillScanner.skillDirs(connector: "codex")
        expect(codex.first == "\(home)/.agents/skills", "Codex shared skill directory is retained")
        expect(codex.count == 2 && codex.last?.hasSuffix("/skills") == true, "Codex home skill directory is retained")
    }

    private static func mcpSourcesMatchCurrentConnectors() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        expect(
            MCPScanner.sources(connector: "devin").map(\.path)
                == [
                    "\(home)/.config/devin/mcp_config.json",
                    "\(home)/.config/devin/config.json",
                ],
            "Devin MCP sources match the current runtime contract"
        )
        expect(
            MCPScanner.sources(connector: "antigravity").map(\.path)
                == ["\(home)/.gemini/config/mcp_config.json"],
            "Antigravity MCP source matches the current runtime contract"
        )
        expect(
            MCPScanner.sources(connector: "amp").map(\.path)
                == [
                    "\(home)/.config/amp/settings.json",
                    "\(home)/.config/amp/settings.jsonc",
                ],
            "Amp MCP sources match the current runtime contract"
        )
        expect(MCPScanner.sources(connector: "kiro").map(\.path) == ["\(home)/.kiro/settings/mcp.json"],
               "Kiro MCP discovery uses its user registration")
        expect(SkillScanner.skillDirs(connector: "kiro").isEmpty, "Kiro steering documents are not fabricated skills")
        let opencode = MCPScanner.sources(connector: "opencode").map(\.path)
        expect(
            opencode == [
                "\(home)/.config/opencode/config.json",
                "\(home)/.config/opencode/opencode.json",
                "\(home)/.config/opencode/opencode.jsonc",
                "\(home)/.opencode/opencode.json",
                "\(home)/.opencode/opencode.jsonc",
            ],
            "OpenCode MCP sources match the current runtime contract"
        )
        expect(
            MCPScanner.sources(connector: "codex").first?.path.hasSuffix("/.codex/config.toml") == true,
            "Codex MCP source uses config.toml"
        )
    }

    private static func retiredConnectorsHaveNoInventorySources() {
        expect(SkillScanner.skillDirs(connector: "windsurf").isEmpty, "Windsurf skills are retired")
        expect(SkillScanner.skillDirs(connector: "geminicli").isEmpty, "Gemini CLI skills are retired")
        expect(MCPScanner.sources(connector: "windsurf").isEmpty, "Windsurf MCP sources are retired")
        expect(MCPScanner.sources(connector: "geminicli").isEmpty, "Gemini CLI MCP sources are retired")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("FAILED: \(message)\n", stderr)
            exit(1)
        }
    }
}
