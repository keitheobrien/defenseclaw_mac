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

import Darwin
import Foundation

@main
struct CatalogActionSafetyTests {
    static func main() async {
        CLIProcessGroupLauncher.execIfRequested()
        scanActionsRemainOneClickButAreMutations()
        bundledResourcesRemainInformational()
        informationalActionsRemainNonMutating()
        auditCorruptionClassifierIsExact()
        partialMCPDiscoveryKeepsDiagnosticsAndFailsClosed()
        pluginUnblockRunsUnblock()
        skillMenuFollowsInstallActionAndGlobalDecision()
        globalToolRulesStayUnscoped()
        mcpRowsReadSeverityAndNotLoaded()
        mcpSetBuildsTheFormCommand()
        catalogEmptyStatesNameTheCause()
        catalogDetailFollowsTheRuntimePane()
        await malformedAuditUsesPrivateReadOnlyCatalog()
        await genericFailuresDoNotUseIsolatedCatalog()
        await binaryOverrideDoesNotCrossCatalogLoad()
        await installationRebindInvalidatesCatalogLoad()
        print("CatalogActionSafetyTests passed")
    }

    private static func partialMCPDiscoveryKeepsDiagnosticsAndFailsClosed() {
        let json = #"[{"connector":"claudecode","mcp_servers":[]},{"connector":"codex","mcp_servers":[{"name":"fixture","connector":"codex"}]}]"#
        let diagnostic = "error: MCP discovery source is unreadable for connector='claudecode': /fixture/settings.json"
        for output in [json + "\n" + diagnostic, diagnostic + "\n" + json] {
            let result = CLIResult(exitCode: 1, output: output)
            let warning = CatalogCLI.partialMCPWarning(resource: "mcp", result: result)
            expect(warning?.contains(diagnostic) == true, "partial MCP result retains its real diagnostic")
            expect(warning?.contains("actions are disabled") == true, "partial results cannot appear fully actionable")
            expect(CatalogCLI.catalogFailureDetail(result) == diagnostic, "JSON does not hide stderr diagnostic")
            expect(CatalogCLI.partialMCPWarning(resource: "plugin", result: result) == nil, "partial contract is restricted to MCP discovery")
        }
        for result in [CLIResult(exitCode: 1, output: json),
                       CLIResult(exitCode: 1, output: json + "\npermission denied"),
                       CLIResult(exitCode: 2, output: json + "\n" + diagnostic),
                       CLIResult(exitCode: 1, output: json + "\n" + diagnostic, cancelled: true),
                       CLIResult(exitCode: 1, output: json + "\n" + diagnostic, outputTruncated: true),
                       CLIResult(exitCode: 1, output: "[{\"connector\":\"codex\"}]\n" + diagnostic)] {
            expect(CatalogCLI.partialMCPWarning(resource: "mcp", result: result) == nil, "unknown failures and incomplete output remain failures")
        }
    }

    /// catalog_state.plugin_action_intent: `u` runs `plugin unblock`, which
    /// clears enforcement without an allow entry (GAP-1530).
    private static func pluginUnblockRunsUnblock() {
        let plugin = PluginItem(name: "Example", version: "1", category: "command", enabled: false,
                                connector: "codex", commandID: "example", verdict: "blocked")
        guard let unblock = CatalogActions.plugins(plugin).first(where: { $0.verb == "unblock" }) else {
            fail("a blocked plugin offers Unblock")
        }
        let invocation = CatalogActions.invocation(unblock, plugin: plugin)
        expect(invocation.arguments == ["plugin", "unblock", "--connector", "codex", "--", "example"],
               "plugin Unblock runs plugin unblock, never allow: \(invocation.arguments)")
        expect(invocation.detail.hasPrefix("Unblock clears DefenseClaw's block, allow, quarantine and disable entries for Example"),
               "unblock names what it clears: \(invocation.detail)")
        expect(invocation.requiresConfirmation && invocation.changesState, "unblock stays a confirmed mutation")
        let open = PluginItem(name: "Example", version: "1", category: "command", enabled: true,
                              connector: "codex", commandID: "example")
        guard let block = CatalogActions.plugins(open).first(where: { $0.verb == "block" }) else {
            fail("an unblocked plugin offers Block")
        }
        expect(CatalogActions.invocation(block, plugin: open).detail.contains("keeps loading until you quarantine or disable it"),
               "block says an enabled copy keeps loading")
        expect(CatalogActions.invocation(block, plugin: plugin).detail.contains("is disabled, so it does not load"),
               "block says a disabled copy does not load")
        guard let allow = CatalogActions.plugins(open).first(where: { $0.verb == "allow" }) else {
            fail("an unblocked plugin offers Allow")
        }
        expect(CatalogActions.invocation(allow, plugin: open).arguments == ["plugin", "allow", "--connector", "codex", "--", "example"],
               "Allow still runs plugin allow")
    }

    /// catalog_state.skill_actions / skill_action_intent (GAP-1820, GAP-2367).
    private static func skillMenuFollowsInstallActionAndGlobalDecision() {
        let json = #"[{"connector":"codex","skills":[{"name":"watched","status":"disabled","eligible":false,"disabled":true,"actions":{"install":"block","runtime":"disable"},"global_decision":true,"scan":{"clean":false,"max_severity":"HIGH","total_findings":3,"target":"/x","severity_counts":{"high":2,"low":1,"info":0}}},{"name":"held","actions":{"file":"quarantine"}},{"name":"plain","status":"active","eligible":true}]}]"#
        guard let rows = try? CatalogCLI.catalogRows(fromOutput: json, collection: "skills") else {
            fail("skill list rows decode")
        }
        let skills = rows.map { CatalogCLI.skillItem(group: $0.0, row: $0.1) }
        expect(skills.count == 3 && skills[0].connector == "codex", "group connector tags each row")
        let watched = skills[0]
        expect(watched.status == "disabled" && watched.installAction == "block" && watched.globalDecision,
               "a watcher block keeps its install action and global flag: \(watched.status)")
        expect(watched.scan?.severityCounts == ["high": 2, "low": 1], "severity_counts keeps non-zero buckets: \(String(describing: watched.scan?.severityCounts))")
        expect(CatalogActions.skills(watched).map(\.verb) == ["scan", "info", "enable", "unblock", "allow"],
               "a watcher-blocked skill offers Unblock, not Block: \(CatalogActions.skills(watched).map(\.verb))")
        guard let unblock = CatalogActions.skills(watched).first(where: { $0.verb == "unblock" }) else {
            fail("unblock is offered")
        }
        let global = CatalogActions.invocation(unblock, skill: watched)
        expect(global.arguments == ["skill", "unblock", "--", "watched"],
               "an unscoped block is cleared by the bare unblock: \(global.arguments)")
        expect(global.title.hasSuffix("(every connector)"), "the title says it clears every connector")
        var scoped = watched
        scoped.globalDecision = false
        expect(CatalogActions.invocation(unblock, skill: scoped).arguments == ["skill", "unblock", "--connector", "codex", "--", "watched"],
               "a connector-scoped block keeps --connector")
        guard let enable = CatalogActions.skills(watched).first(where: { $0.verb == "enable" }) else { fail("enable is offered") }
        expect(CatalogActions.invocation(enable, skill: watched).arguments == ["skill", "enable", "--connector", "codex", "--", "watched"],
               "only Unblock drops the connector for a global decision")
        expect(skills[1].status == "quarantined" && CatalogActions.skills(skills[1]).map(\.verb) == ["info", "restore"],
               "a quarantined skill cannot be scanned until restored: \(CatalogActions.skills(skills[1]).map(\.verb))")
        expect(CatalogActions.skills(skills[2]).map(\.verb) == ["scan", "info", "block", "allow", "disable", "quarantine", "install"],
               "an active skill keeps the full menu")
        var blocked = skills[2]
        blocked.status = "blocked"
        blocked.installAction = "block"
        expect(CatalogActions.skills(blocked).map(\.verb) == ["scan", "info", "unblock", "allow"], "a blocked skill is unchanged")
    }

    /// cmd_tool._tool_rows_json repeats a global rule under every connector
    /// group; it is one unscoped rule (enforce/policy.unblock_tool_for_connector).
    private static func globalToolRulesStayUnscoped() {
        let json = #"[{"connector":"claudecode","tools":[{"name":"Bash","connector":"claudecode","scope":"global","status":"block","reason":"policy","updated_at":null},{"name":"Write","connector":"claudecode","scope":"connector","status":"allow","reason":"","updated_at":null}]},{"connector":"codex","tools":[{"name":"Bash","connector":"codex","scope":"global","status":"block","reason":"policy","updated_at":null}]},{"connector":null,"scope":"source","tools":[{"name":"filesystem/write_file","connector":null,"scope":"source","status":"block","reason":null,"updated_at":null}]}]"#
        guard let rows = try? CatalogCLI.catalogRows(fromOutput: json, collection: "tools") else {
            fail("tool list rows decode")
        }
        let tools = CatalogCLI.toolItems(rows)
        expect(tools.map(\.name) == ["Bash", "Write", "filesystem/write_file"], "a global rule is listed once: \(tools.map(\.name))")
        expect(tools[0].connector.isEmpty && tools[0].scope == "global" && tools[0].status == "blocked", "a global rule carries no connector")
        expect(tools[1].connector == "claudecode" && tools[1].scope == "connector", "a connector rule keeps its connector")
        expect(tools[2].connector.isEmpty && tools[2].summary.isEmpty, "a JSON null is empty, never \"<null>\": \(tools[2].connector)|\(tools[2].summary)")
        guard let unblock = CatalogActions.tools(tools[0]).first(where: { $0.verb == "unblock" }),
              let scopedUnblock = CatalogActions.tools(tools[1]).first(where: { $0.verb == "unblock" }) else {
            fail("tool rules offer Unblock")
        }
        expect(CatalogActions.invocation(unblock, tool: tools[0]).arguments == ["tool", "unblock", "--", "Bash"],
               "a global rule is cleared without --connector")
        expect(CatalogActions.invocation(scopedUnblock, tool: tools[1]).arguments == ["tool", "unblock", "--connector", "claudecode", "--", "Write"],
               "a connector rule is cleared at its connector")
        guard let block = CatalogActions.tools(tools[2]).first(where: { $0.verb == "unblock" }) else { fail("source rule offers Unblock") }
        expect(!CatalogActions.invocation(block, tool: tools[2]).arguments.contains("--connector"), "a source rule never sends a null connector")
    }

    /// cmd_mcp._mcp_list_json_items emits `severity`, `last_scan_error`,
    /// `not_loaded` and no `scan` object.
    private static func mcpRowsReadSeverityAndNotLoaded() {
        let json = #"[{"connector":"codex","mcp_servers":[{"name":"clean","transport":"stdio","command":"npx","severity":"CLEAN","verdict":"clean"},{"name":"risky","transport":"http","url":"https://example.test/mcp","severity":"HIGH","verdict":"warning"},{"name":"failed","transport":"stdio","command":"uvx","last_scan_error":"timeout","last_good_severity":"CLEAN","verdict":"scan failed"},{"name":"skipped","transport":"stdio","command":"node","not_loaded":"disabled in settings","not_loaded_repair":"enable it in ~/.codex/config.toml","verdict":"not loaded"},{"name":"new","transport":"stdio","command":"npx","verdict":"-"}]}]"#
        guard let rows = try? CatalogCLI.catalogRows(fromOutput: json, collection: "mcp_servers") else {
            fail("mcp list rows decode")
        }
        let mcps = rows.map { CatalogCLI.mcpItem(group: $0.0, row: $0.1) }
        expect(mcps[0].scan?.clean == true && mcps[0].scan?.summary == "Clean", "a CLEAN severity is a clean scan")
        expect(mcps[1].scan?.clean == false && mcps[1].scan?.summary == "HIGH", "a severity without a count reads as that severity: \(mcps[1].scan?.summary ?? "nil")")
        expect(mcps[2].scan == nil && mcps[2].lastScanError == "timeout" && mcps[2].lastGoodSeverity == "CLEAN",
               "a failed newest scan is not reported as the current severity")
        expect(mcps[3].status == "not loaded" && mcps[3].notLoaded == "enable it in ~/.codex/config.toml",
               "a skipped server reads not loaded with its repair step: \(mcps[3].status)")
        expect(mcps[4].scan == nil && mcps[4].status == "active", "an unscanned server stays unscanned")
        expect(mcps.allSatisfy { $0.connector == "codex" }, "group connector tags each MCP row")
    }

    /// screens/mcp_set_form.MCPSetFormValues.build_result.
    private static func mcpSetBuildsTheFormCommand() {
        func build(name: String = "deepwiki", command: String = "", arguments: String = "", url: String = "",
                   transport: String = "", env: String = "", skipScan: Bool = false, connector: String = "") -> Result<CatalogInvocation, MCPSetValidationError> {
            do {
                return .success(try CatalogActions.mcpSet(name: name, command: command, arguments: arguments, url: url,
                                                          transport: transport, env: env, skipScan: skipScan, connector: connector))
            } catch let error as MCPSetValidationError {
                return .failure(error)
            } catch {
                fail("unexpected error type")
            }
        }
        guard case .success(let remote) = build(url: " https://mcp.deepwiki.com/mcp ") else { fail("a URL-only server builds") }
        expect(remote.arguments == ["mcp", "set", "deepwiki", "--url", "https://mcp.deepwiki.com/mcp"],
               "a blank transport is left to the CLI (streamable HTTP is not forced to SSE): \(remote.arguments)")
        guard case .success(let local) = build(name: "ctx", command: "npx", arguments: #"["-y","@upstash/context7-mcp"]"#,
                                               transport: "stdio", env: "API_KEY=s3cret=x, REGION=eu ,", skipScan: true, connector: "codex") else {
            fail("a command server builds")
        }
        expect(local.arguments == ["mcp", "set", "ctx", "--command", "npx", "--args", #"["-y","@upstash/context7-mcp"]"#,
                                   "--transport", "stdio", "--skip-scan", "--connector", "codex"],
               "argv follows the form order: \(local.arguments)")
        expect(local.environment == ["API_KEY": "s3cret=x", "REGION": "eu"], "env pairs go to the process environment: \(local.environment)")
        expect(!local.arguments.joined(separator: " ").contains("s3cret") && !local.displayCommand.contains("s3cret"),
               "an env value never reaches argv or the review text")
        expect(local.displayCommand.contains("API_KEY=••••••") && local.displayCommand.contains("REGION=••••••")
                && local.displayCommand.contains("defenseclaw mcp set ctx"), "the review names masked variables: \(local.displayCommand)")
        expect(local.requiresConfirmation && local.changesState, "mcp set stays a confirmed mutation")
        for (result, message) in [
            (build(name: " ", url: "https://x"), "name is required"),
            (build(), "one of Command or URL is required"),
            (build(command: "npx", url: "https://x"), "provide exactly one of Command or URL, not both"),
            (build(command: "npx", env: "TOKEN"), "env \"TOKEN\" is not KEY=VAL"),
            (build(command: "npx", env: "=x"), "env \"=x\" is not KEY=VAL"),
            (build(name: "--url", command: "npx"), "name cannot start with -"),
        ] {
            guard case .failure(let error) = result else { fail("expected refusal: \(message)") }
            expect(error.message == message, "validation wording: \(error.message)")
        }
    }

    /// catalog_state empty_state / connector_filter_empty_state.
    private static func catalogEmptyStatesNameTheCause() {
        expect(CatalogEmptyState.message(noun: "skills", search: "zzz", connectorFilter: "codex", totalCount: 4, fallback: "none")
                == "No skills match the filter.", "a search miss says so")
        expect(CatalogEmptyState.message(noun: "plugins", search: "", connectorFilter: "codex", totalCount: 60, fallback: "none")
                == "No plugins for Codex; 60 in other connectors. Choose All connectors to see them.", "a connector filter miss names the hidden rows")
        expect(CatalogEmptyState.message(noun: "skills", search: "zzz", connectorFilter: "", totalCount: 0, fallback: "none") == "none",
               "an empty catalog keeps its own text")
    }

    /// catalog_state.catalog_detail_text and app._registry_attribution_from_config.
    private static func catalogDetailFollowsTheRuntimePane() {
        func value(_ rows: [(String, String)], _ label: String) -> String? { rows.first { $0.0 == label }?.1 }
        let scan = CatalogScanState(clean: false, maxSeverity: "high", totalFindings: 3, target: "/skills/x",
                                    severityCounts: ["high": 2, "low": 1, "critical": 0])
        expect(CatalogDetail.scanLine(scan) == "HIGH · 3 findings · high 2 low 1 · target=/skills/x", "scan line: \(CatalogDetail.scanLine(scan))")
        expect(CatalogDetail.scanLine(CatalogScanState(clean: true)) == "CLEAN", "a clean scan skips the count")
        expect(CatalogDetail.scanLine(CatalogScanState(clean: false, totalFindings: 1)) == "UNKNOWN · 1 finding", "an unnamed severity reads UNKNOWN")
        expect(CatalogDetail.decisions(install: "block", runtime: "", file: "quarantine") == "install=block  runtime=-  file=quarantine", "decisions line")
        expect(CatalogDetail.actionSummary(install: "block", runtime: "disable", file: "quarantine") == "blocked, quarantined, disabled"
                && CatalogDetail.actionSummary(install: "", runtime: "", file: "") == "-", "action summary")

        let skill = SkillItem(key: "codex/x", name: "x", version: "", source: "/skills/x", enabled: false, connector: "codex",
                              status: "disabled", verdict: "rejected", scan: scan, installAction: "block", runtimeAction: "disable")
        let skillRows = CatalogDetail.skill(skill, registrySource: "corp-skills")
        expect(value(skillRows, "Decisions") == "install=block  runtime=disable  file=-" && value(skillRows, "Actions") == "blocked, disabled", "skill decisions")
        expect(value(skillRows, "Registry") == "registry:corp-skills" && value(skillRows, "Verdict") == "rejected" && value(skillRows, "Source") == "/skills/x",
               "skill provenance and verdict")
        expect(value(CatalogDetail.skill(skill), "Registry") == nil, "an asset no registry promoted has no badge")

        let mcp = MCPItem(name: "ctx", transport: "stdio", endpoint: "npx", version: "", enabled: true, connector: "codex",
                          status: "not loaded", verdict: "not loaded", notLoaded: "enable it in config.toml", lastScanError: "timeout", lastGoodSeverity: "CLEAN")
        let mcpRows = CatalogDetail.mcp(mcp)
        expect(value(mcpRows, "Command") == "npx" && value(mcpRows, "URL") == nil && value(mcpRows, "Not loaded") == "enable it in config.toml",
               "MCP command and repair step")
        expect(value(mcpRows, "Scan") == nil && value(mcpRows, "Last scan error") == "timeout" && value(mcpRows, "Verdict") == nil,
               "an unscanned MCP shows its failed scan, and a verdict equal to the status is not repeated")
        var configured = mcp
        configured.status = "allowed"
        let unset = CatalogActions.mcps(configured).first { $0.verb == "unset" }
        expect(unset?.detail.contains("config.toml") == true, "Codex removal names the affected configuration")
        for connector in ["amp", "kiro", "zeptoclaw"] {
            configured.connector = connector
            expect(!CatalogActions.mcps(configured).contains { $0.verb == "unset" }
                   && value(CatalogDetail.mcp(configured), "Unset")?.contains("Read-only") == true,
                   "read-only MCP configuration has guidance instead of a removal command")
        }
        let remote = MCPItem(name: "wiki", transport: "http", endpoint: "https://mcp.example.test/mcp", version: "", enabled: true)
        expect(value(CatalogDetail.mcp(remote), "URL") == "https://mcp.example.test/mcp", "a URL server is labelled URL")

        let now = ISO8601DateFormatter().date(from: "2026-10-03T08:00:00Z")!
        expect(CatalogDetail.scannedLine("2026-10-02 16:53:10 UTC", now: now) == "2026-10-02 16:53Z (15 h ago)", "plugin scan age: \(CatalogDetail.scannedLine("2026-10-02 16:53:10 UTC", now: now))")
        expect(CatalogDetail.scannedLine("2026-10-03 07:40:00 UTC", now: now) == "2026-10-03 07:40Z (20 min ago)"
                && CatalogDetail.scannedLine("2026-09-28 08:00:00 UTC", now: now) == "2026-09-28 08:00Z (5 d ago)"
                && CatalogDetail.scannedLine("yesterday", now: now) == "yesterday", "scan age units and an unparsed time")
        var plugin = PluginItem(name: "Example", version: "2.1", category: "marketplace", enabled: true, connector: "codex",
                                commandID: "example", status: "loaded", verdict: "rejected",
                                scan: CatalogScanState(clean: false, maxSeverity: "HIGH", totalFindings: 2, scannedAt: "2026-10-02 16:53:10 UTC"))
        var pluginRows = CatalogDetail.plugin(plugin, now: now)
        expect(value(pluginRows, "Enabled") == "yes" && value(pluginRows, "Scan") == "HIGH · 2 findings", "plugin status and scan")
        expect(value(pluginRows, "Scanned") == "2026-10-02 16:53Z (15 h ago) · scan again to use this build", "an old scan offers a rescan")
        expect(value(pluginRows, "Verdict")?.hasPrefix("rejected: the policy refuses it at install") == true
                && value(pluginRows, "Findings") == "scan again to list them", "a rejected plugin says the copy still loads")
        plugin.scan?.scannedAt = "2026-10-03 07:40:00 UTC"
        plugin.status = "enabled"
        pluginRows = CatalogDetail.plugin(plugin, now: now)
        expect(value(pluginRows, "Enabled") == nil && value(pluginRows, "Scanned") == "2026-10-03 07:40Z (20 min ago)"
                && value(pluginRows, "Findings") == "listed in the scan output in Activity", "a recent scan points at its output")

        let tool = ToolItem(name: "Bash", summary: "policy", signature: "", state: .block, usageCount: 0, scope: "global")
        expect(value(CatalogDetail.tool(tool), "Scope") == "global" && value(CatalogDetail.tool(tool), "Reason") == "policy", "tool detail")
        var bare = tool
        bare.scope = ""
        expect(value(CatalogDetail.tool(bare), "Scope") == "(global)", "an unscoped rule reads (global)")

        let raw: YAMLNode = .mapping(["asset_policy": .mapping(["skill": .mapping(["registry": .sequence([
            .mapping(["name": .scalar("x"), "reason": .scalar("registry: corp-skills ")]),
            .mapping(["name": .scalar("manual"), "reason": .scalar("approved by ops")]),
            .mapping(["name": .scalar(""), "reason": .scalar("registry:corp")]),
            .mapping(["name": .scalar("empty"), "reason": .scalar("registry:")]),
        ])])])])
        expect(CatalogDetail.registryAttribution(raw: raw, kind: "skill") == ["x": "corp-skills"], "only registry-promoted rules are attributed")
        expect(CatalogDetail.registryAttribution(raw: raw, kind: "mcp").isEmpty, "a kind without registry rules has no attribution")
        expect(CatalogDetail.registryBadge("a-very-long-registry-source-id") == "registry:a-very-long-reg..." && CatalogDetail.registryBadge(" ") == "",
               "a long source id is cut in the badge")
    }

    private static func scanActionsRemainOneClickButAreMutations() {
        let skill = SkillItem(
            key: "codex/example",
            name: "example",
            version: "1",
            source: "/tmp/example",
            enabled: true,
            connector: "codex"
        )
        let mcp = MCPItem(
            name: "example",
            transport: "stdio",
            endpoint: "example",
            version: "1",
            enabled: true,
            connector: "codex"
        )
        let plugin = PluginItem(
            name: "example",
            version: "1",
            category: "command",
            enabled: true,
            connector: "codex",
            commandID: "example"
        )

        let checks: [(CatalogResourceAction, CatalogInvocation)] = [
            actionAndInvocation(CatalogActions.skills(skill), skill: skill),
            actionAndInvocation(CatalogActions.mcps(mcp), mcp: mcp),
            actionAndInvocation(CatalogActions.plugins(plugin), plugin: plugin),
        ]
        for (action, invocation) in checks {
            expect(action.readOnly, "scan remains a one-click action")
            expect(action.changesState, "scan explicitly changes installation state")
            expect(!invocation.requiresConfirmation, "scan does not gain an unrelated confirmation")
            expect(invocation.changesState, "scan invocation reaches the mutation gate")
        }
    }

    private static func informationalActionsRemainNonMutating() {
        let skill = SkillItem(
            key: "codex/example",
            name: "example",
            version: "1",
            source: "/tmp/example",
            enabled: true,
            connector: "codex"
        )
        guard let info = CatalogActions.skills(skill).first(where: { $0.verb == "info" }) else {
            fail("skill info action is missing")
        }
        let invocation = CatalogActions.invocation(info, skill: skill)
        expect(info.readOnly, "info remains one-click")
        expect(!info.changesState, "info remains non-mutating")
        expect(!invocation.changesState, "info invocation bypasses only the mutation gate")
    }

    private static func bundledResourcesRemainInformational() {
        let skill = SkillItem(
            key: "codex/openai", name: "openai", version: "1", source: "bundled",
            enabled: true, connector: "codex", bundled: true
        )
        let mcp = MCPItem(
            name: "openaiDeveloperDocs", transport: "http", endpoint: "https://developers.openai.com/mcp",
            version: "1", enabled: true, connector: "codex", bundled: true
        )
        for actions in [CatalogActions.skills(skill), CatalogActions.mcps(mcp)] {
            expect(actions.map(\.verb) == ["info"], "bundled resources expose info only")
            expect(actions[0].readOnly && !actions[0].changesState, "bundled info is non-mutating")
        }
    }

    private static func auditCorruptionClassifierIsExact() {
        expect(
            CLIRunner.isAuditStoreCorruption(
                "Failed to open audit store: database disk image is malformed\n"
            ),
            "the runtime's exact malformed-audit error enables degraded catalog mode"
        )
        expect(
            !CLIRunner.isAuditStoreCorruption("database disk image is malformed"),
            "an unattributed SQLite error cannot redirect catalog execution"
        )
        expect(
            !CLIRunner.isAuditStoreCorruption(
                "Failed to open audit store: database is locked"
            ),
            "busy and permission failures remain ordinary errors"
        )
        expect(
            !CLIRunner.isAuditStoreCorruption(
                "prefix Failed to open audit store: database disk image is malformed suffix"
            ),
            "the classifier requires a complete diagnostic line"
        )
    }

    private static func malformedAuditUsesPrivateReadOnlyCatalog() async {
        guard let fixture = try? CatalogFixture() else { fail("could not create catalog fixture") }
        defer { fixture.cleanup() }
        setenv("CATALOG_TEST_FAILURE", "corrupt", 1)
        defer { unsetenv("CATALOG_TEST_FAILURE") }
        let defaults = UserDefaults.standard
        let previousOverride = defaults.string(forKey: CLIRunner.pathOverrideKey)
        defaults.set(fixture.binaryURL.path, forKey: CLIRunner.pathOverrideKey)
        defer {
            if let previousOverride {
                defaults.set(previousOverride, forKey: CLIRunner.pathOverrideKey)
            } else {
                defaults.removeObject(forKey: CLIRunner.pathOverrideKey)
            }
        }

        let before = isolatedCatalogDirectories()
        do {
            let listing = try await CatalogCLI.plugins(using: CLIRunner(context: fixture.context))
            expect(listing.auditHistoryUnavailable, "fallback is labeled as audit-history unavailable")
            expect(listing.items.map(\.name) == ["example"], "fallback catalog JSON is parsed")
        } catch {
            fail("private read-only fallback failed: \(error)")
        }
        expect(
            isolatedCatalogDirectories() == before,
            "the private catalog workspace is removed after the command"
        )
    }

    private static func genericFailuresDoNotUseIsolatedCatalog() async {
        guard let fixture = try? CatalogFixture() else { fail("could not create catalog fixture") }
        defer { fixture.cleanup() }
        setenv("CATALOG_TEST_FAILURE", "generic", 1)
        defer { unsetenv("CATALOG_TEST_FAILURE") }
        let defaults = UserDefaults.standard
        let previousOverride = defaults.string(forKey: CLIRunner.pathOverrideKey)
        defaults.set(fixture.binaryURL.path, forKey: CLIRunner.pathOverrideKey)
        defer {
            if let previousOverride {
                defaults.set(previousOverride, forKey: CLIRunner.pathOverrideKey)
            } else {
                defaults.removeObject(forKey: CLIRunner.pathOverrideKey)
            }
        }

        let before = isolatedCatalogDirectories()
        do {
            _ = try await CatalogCLI.plugins(using: CLIRunner(context: fixture.context))
            fail("a generic catalog failure must be surfaced")
        } catch {
            expect(
                error.localizedDescription.contains("permission denied"),
                "the original generic failure is preserved"
            )
        }
        expect(
            isolatedCatalogDirectories() == before,
            "generic failures never create an isolated catalog workspace"
        )
    }

    private static func installationRebindInvalidatesCatalogLoad() async {
        guard let first = try? CatalogFixture(), let second = try? CatalogFixture() else {
            fail("could not create rebind fixtures")
        }
        defer {
            first.cleanup()
            second.cleanup()
        }
        setenv("CATALOG_TEST_FAILURE", "rebind", 1)
        defer { unsetenv("CATALOG_TEST_FAILURE") }
        let defaults = UserDefaults.standard
        let previousOverride = defaults.string(forKey: CLIRunner.pathOverrideKey)
        defaults.set(first.binaryURL.path, forKey: CLIRunner.pathOverrideKey)
        defer {
            if let previousOverride {
                defaults.set(previousOverride, forKey: CLIRunner.pathOverrideKey)
            } else {
                defaults.removeObject(forKey: CLIRunner.pathOverrideKey)
            }
        }
        let runner = CLIRunner(context: first.context)

        let load = Task { try await CatalogCLI.plugins(using: runner) }
        try? await Task.sleep(for: .milliseconds(100))
        await runner.rebind(to: second.context)
        do {
            _ = try await load.value
            fail("a catalog load cannot cross installations")
        } catch {
            expect(
                error.localizedDescription.contains("installation changed"),
                "rebind returns a retryable installation-change failure"
            )
        }
    }

    private static func binaryOverrideDoesNotCrossCatalogLoad() async {
        guard let first = try? CatalogFixture(), let second = try? CatalogFixture() else {
            fail("could not create binary override fixtures")
        }
        defer {
            first.cleanup()
            second.cleanup()
        }
        let defaults = UserDefaults.standard
        let previousOverride = defaults.string(forKey: CLIRunner.pathOverrideKey)
        defaults.set(first.binaryURL.path, forKey: CLIRunner.pathOverrideKey)
        defer {
            if let previousOverride {
                defaults.set(previousOverride, forKey: CLIRunner.pathOverrideKey)
            } else {
                defaults.removeObject(forKey: CLIRunner.pathOverrideKey)
            }
        }
        setenv("CATALOG_TEST_FAILURE", "rebind", 1)
        defer { unsetenv("CATALOG_TEST_FAILURE") }

        let load = Task {
            try await CatalogCLI.plugins(using: CLIRunner(context: first.context))
        }
        try? await Task.sleep(for: .milliseconds(100))
        defaults.set(second.binaryURL.path, forKey: CLIRunner.pathOverrideKey)
        do {
            let listing = try await load.value
            expect(listing.auditHistoryUnavailable, "the pinned binary completes degraded loading")
            expect(
                listing.selectedBinaryPath == first.binaryURL.path,
                "catalog loading pins the binary selected before its first await"
            )
        } catch {
            fail("binary override crossed an in-flight catalog load: \(error)")
        }
    }

    private static func isolatedCatalogDirectories() -> Set<String> {
        let prefix = "DefenseClaw-catalog-read-only-"
        let values = (try? FileManager.default.contentsOfDirectory(
            atPath: FileManager.default.temporaryDirectory.path
        )) ?? []
        return Set(values.filter { $0.hasPrefix(prefix) })
    }

    private static func actionAndInvocation(
        _ actions: [CatalogResourceAction],
        skill: SkillItem
    ) -> (CatalogResourceAction, CatalogInvocation) {
        guard let action = actions.first(where: { $0.verb == "scan" }) else {
            fail("skill scan action is missing")
        }
        return (action, CatalogActions.invocation(action, skill: skill))
    }

    private static func actionAndInvocation(
        _ actions: [CatalogResourceAction],
        mcp: MCPItem
    ) -> (CatalogResourceAction, CatalogInvocation) {
        guard let action = actions.first(where: { $0.verb == "scan" }) else {
            fail("MCP scan action is missing")
        }
        return (action, CatalogActions.invocation(action, mcp: mcp))
    }

    private static func actionAndInvocation(
        _ actions: [CatalogResourceAction],
        plugin: PluginItem
    ) -> (CatalogResourceAction, CatalogInvocation) {
        guard let action = actions.first(where: { $0.verb == "scan" }) else {
            fail("plugin scan action is missing")
        }
        return (action, CatalogActions.invocation(action, plugin: plugin))
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        Foundation.exit(1)
    }

    private final class CatalogFixture {
        let root: URL
        let context: InstallationContext
        let binaryURL: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "DefenseClaw-catalog-fixture-\(UUID().uuidString)",
                isDirectory: true
            )
            let home = root.appendingPathComponent("home", isDirectory: true)
            let venv = root.appendingPathComponent("venv", isDirectory: true)
            let bin = venv.appendingPathComponent("bin", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let config = home.appendingPathComponent("config.yaml", isDirectory: false)
            try Data("config_version: 8\n".utf8).write(to: config)

            let executable = bin.appendingPathComponent("defenseclaw", isDirectory: false)
            binaryURL = executable
            let script = """
            #!/bin/sh
            set -eu
            if [ "$*" = "config show --source --format json" ]; then
              printf '%s\\n' '{"config_version":8,"token":"SENTINEL_SECRET","gateway":{"token_env":"OPENCLAW_GATEWAY_TOKEN"}}'
              exit 0
            fi
            if [ "$*" != "plugin list --json" ]; then
              printf '%s\\n' 'unexpected command' >&2
              exit 64
            fi
            if [ "${CATALOG_TEST_FAILURE:-}" = "generic" ]; then
              printf '%s\\n' 'permission denied' >&2
              exit 1
            fi
            if [ "$DEFENSECLAW_HOME" = "\(home.path)" ]; then
              if [ "${CATALOG_TEST_FAILURE:-}" = "rebind" ]; then sleep 1; fi
              printf '%s\\n' 'Failed to open audit store: database disk image is malformed' >&2
              exit 1
            fi
            case "$DEFENSECLAW_CONFIG" in
              "$DEFENSECLAW_HOME"/*) ;;
              *) printf '%s\\n' 'config escaped isolated home' >&2; exit 65 ;;
            esac
            if [ "$DEFENSECLAW_VENV" != "\(venv.path)" ]; then
              printf '%s\\n' 'venv identity escaped isolated catalog' >&2
              exit 66
            fi
            if [ "$(stat -f '%Lp' "$DEFENSECLAW_HOME")" != "700" ]; then
              printf '%s\\n' 'isolated home permissions changed' >&2
              exit 67
            fi
            if [ "$(stat -f '%Lp' "$DEFENSECLAW_CONFIG")" != "600" ]; then
              printf '%s\\n' 'isolated config permissions changed' >&2
              exit 68
            fi
            if grep -q 'SENTINEL_SECRET' "$DEFENSECLAW_CONFIG"; then
              printf '%s\\n' 'inline secret crossed isolated catalog boundary' >&2
              exit 69
            fi
            if grep -q '"audit_db"' "$DEFENSECLAW_CONFIG"; then
              printf '%s\\n' 'audit database path crossed isolated catalog boundary' >&2
              exit 70
            fi
            printf '%s\\n' '[{"connector":"codex","plugins":[{"id":"example","name":"example","enabled":true}]}]'
            """
            try Data(script.utf8).write(to: executable)
            guard chmod(executable.path, 0o755) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }

            context = InstallationContext(
                source: .userDefault,
                accessMode: .unmanagedMutable,
                homeRoot: home,
                configURL: config,
                dataDirectory: home,
                auditDBURL: home.appendingPathComponent("audit.db"),
                environmentURL: home.appendingPathComponent(".env"),
                gatewayJSONLURL: home.appendingPathComponent("gateway.jsonl"),
                gatewayLogURL: home.appendingPathComponent("gateway.log"),
                gatewayErrorLogURL: nil,
                watchdogLogURL: home.appendingPathComponent("watchdog.log"),
                venvURL: venv
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
