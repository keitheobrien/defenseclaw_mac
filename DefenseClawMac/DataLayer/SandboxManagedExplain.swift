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

// The caller's own sandbox policy on a managed computer, as the daemon
// explains it: the `managed` object of GET /api/v1/sandbox/policy/explain
// (sandboxapi.ManagedExplain). A port of the managed-computer half of
// cli/defenseclaw/tui/services/sandbox_state.py: managed_policy_pairs (the
// rows `defenseclaw sandbox policy explain` prints), admin_policy_from_explain
// and the staleness and retry rules of SandboxesPanelModel.
//
// The policy names only the caller's own profile and match. Nothing here is
// read from config.yaml, which a user on a managed computer may not be able
// to read, and every text the organization wrote goes through
// SandboxText.safe before it is shown.

import CoreFoundation
import Foundation

struct SandboxManagedExplain: Sendable, Hashable {
    /// How long the app waits before asking again after the daemon did not
    /// give it the policy (MANAGED_EXPLAIN_RETRY_SECONDS).
    static let retrySeconds: TimeInterval = 30

    /// The match kinds of a managed explain, in the user's words (_MATCH_TEXT).
    static let matchText: [String: String] = [
        "agent": "your agent is assigned to it",
        "user": "you are assigned to it",
        "connector": "this agent is assigned to it",
        "default": "the default for everyone",
        "default_unverified": "the default (your identity could not be verified)",
        "default_lookup_failed": "the default (your directory couldn't be reached; no assignment needs the missing facts)",
        "none": "no profile applies; your organization's floor does",
    ]

    var profile = ""
    var description = ""
    var match = ""
    var matchedGroup = ""
    var provisional = false
    /// nil when the daemon did not say; false only when it refuses sandboxes
    /// for the caller.
    var allowed: Bool?
    var requiredFor: [String] = []
    var hostRunGate = ""
    var runtimes: [String] = []
    var whenUnavailable = ""
    var allowedHarnesses: [String] = []
    var allowedCredentials: [String] = []
    var egressAllowOnly: [String] = []
    var egressBlock: [String] = []
    var userApprovals = ""
    var allowUnblock: Bool?
    var mcpIncluded = 0
    /// The reason of each MCP server left out ("asset_policy", or the
    /// organization's block).
    var mcpBlockedReasons: [String] = []
    var workdirMode = ""
    var allowMount = false
    var allowHostPorts = false
    var allowYolo = false
    var onSilence = ""
    var maxSilenceAfter = ""
    var processTree = false
    var deleteStoppedAfter = ""
    var policyDigest = ""
    var updatedAt: Date?
    var requestAccess = ""

    /// The managed part of a `policy/explain` answer, or nil. Only an answer
    /// with a non-empty `managed` object is the user's policy: an older
    /// daemon's plain explain (OpenShell settings, no `managed` key) is not
    /// shown as one (SandboxesPanelModel.set_managed_explain).
    static func decode(_ payload: Any?) -> SandboxManagedExplain? {
        guard let managed = (payload as? [String: Any])?["managed"] as? [String: Any], !managed.isEmpty else { return nil }
        return SandboxManagedExplain(managed: managed)
    }

    /// From the `managed` object itself.
    init(managed d: [String: Any]) {
        func text(_ key: String, limit: Int = 0) -> String { SandboxText.safe(Self.text(d[key]), limit: limit) }
        func texts(_ key: String) -> [String] {
            ((d[key] as? [Any]) ?? []).map { SandboxText.safe(Self.text($0)) }
        }
        func flag(_ key: String) -> Bool? { d[key] as? Bool }
        profile = text("profile")
        description = text("description")
        match = text("match")
        matchedGroup = text("matched_group")
        provisional = SandboxDecoding.truthy(d["provisional"])
        allowed = flag("allowed")
        requiredFor = texts("required_for")
        hostRunGate = text("host_run_gate")
        runtimes = texts("runtimes")
        whenUnavailable = text("when_unavailable")
        allowedHarnesses = texts("allowed_harnesses")
        allowedCredentials = texts("allowed_credentials")
        egressAllowOnly = texts("egress_allow_only")
        egressBlock = texts("egress_block")
        userApprovals = text("user_approvals")
        allowUnblock = flag("allow_unblock")
        mcpIncluded = ((d["mcp_included"] as? [Any]) ?? []).count
        mcpBlockedReasons = ((d["mcp_blocked"] as? [Any]) ?? []).map {
            SandboxText.safe(Self.text(($0 as? [String: Any])?["reason"]))
        }
        workdirMode = text("workdir_mode")
        allowMount = SandboxDecoding.truthy(d["allow_mount"])
        allowHostPorts = SandboxDecoding.truthy(d["allow_host_ports"])
        allowYolo = SandboxDecoding.truthy(d["allow_yolo"])
        onSilence = text("on_silence")
        maxSilenceAfter = text("max_silence_after")
        processTree = SandboxDecoding.truthy(d["process_tree"])
        deleteStoppedAfter = text("delete_stopped_after")
        policyDigest = text("policy_digest")
        updatedAt = DCDates.parse(d["updated_at"])
        requestAccess = text("request_access", limit: SandboxText.maxRequestAccessBytes)
            .trimmingCharacters(in: .whitespaces)
    }

    /// sandbox_state._text: a JSON value as text ("" for null).
    private static func text(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return ""
    }

    /// The caller's own switches from the explain
    /// (admin_policy_from_explain): on a managed computer they replace what
    /// config.yaml says.
    func adminPolicy(allowUnblockKey: String) -> SandboxAdminPolicy {
        SandboxAdminPolicy(
            allowUnblock: allowUnblock,
            allowedHarnesses: allowedHarnesses.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
            allowUnblockKey: allowUnblockKey
        )
    }

    /// Whether this explain is not of the policy the status reports
    /// (SandboxesPanelModel.managed_explain_stale).
    static func stale(_ explain: SandboxManagedExplain?, status: SandboxStatus) -> Bool {
        guard let current = status.managed else { return false }
        return (explain?.policyDigest ?? "") != current.effectiveDigest
    }

    /// Whether the app should ask the daemon for the policy now: the cached
    /// explain is stale and the last attempt, if it failed, was long enough
    /// ago, so a daemon that does not answer is not asked on every refresh
    /// (SandboxesPanelModel.managed_explain_due).
    static func due(_ explain: SandboxManagedExplain?, status: SandboxStatus, failedAt: Date?, now: Date = Date()) -> Bool {
        guard stale(explain, status: status) else { return false }
        guard let failedAt else { return true }
        return now.timeIntervalSince(failedAt) >= retrySeconds
    }

    private static func andList(_ words: [String]) -> String {
        guard words.count > 1 else { return words.joined() }
        return words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
    }

    private static func hostList(_ hosts: [String], limit: Int = 4) -> String {
        hosts.prefix(limit).joined(separator: ", ") + (hosts.count > limit ? " (+\(hosts.count - limit) more)" : "")
    }

    /// A floor's runtimes that leave Agent Substrate only (Go SubstrateOnly).
    private var substrateOnly: Bool {
        !runtimes.isEmpty && !runtimes.contains("openshell") && runtimes.contains("substrate")
    }

    /// A floor with no runtime usable by an agent on this managed computer
    /// (sandbox_state._no_managed_runtime, runtime 1.0.12+).
    private var noManagedRuntime: Bool {
        !runtimes.isEmpty && !runtimes.contains("openshell") && !runtimes.contains("substrate")
    }

    /// The caller's own sandbox policy as label/value rows: the same rows
    /// `defenseclaw sandbox policy explain` prints (managed_policy_pairs).
    /// Rows with nothing to say are left out.
    func pairs(now: Date = Date()) -> [(String, String)] {
        var pairs: [(String, String)] = []
        let how: String
        if match == "group" {
            how = matchedGroup.isEmpty ? "one of your groups" : "your group \(matchedGroup)"
        } else {
            how = Self.matchText[match] ?? match
        }
        var profileText = "\(profile.isEmpty ? "(your organization's floor)" : profile)   matched: \(how)"
        if provisional { profileText += "; provisional until your directory answers" }
        pairs.append(("Profile", profileText))
        let about = description.trimmingCharacters(in: .whitespaces)
        if !about.isEmpty { pairs.append(("", about)) }

        let required = requiredFor.map(SandboxHarness.command)
        let agents = Self.andList(required)
        let exempt = "your account is exempt from enrollment (enterprise.enrollment.exempt_users), so required_for doesn't apply to you: "
        if allowed == false {
            pairs.append(("Sandboxes", "your organization doesn't allow sandboxes for you"))
            if !required.isEmpty, hostRunGate == "exempt" {
                pairs.append(("Required", exempt
                    + "\(agents) may run on this computer outside a sandbox, where their calls are still inspected and logged"))
            }
        } else if !required.isEmpty, hostRunGate == "exempt" {
            pairs.append(("Required", exempt
                + "\(agents) may also run on this computer outside a sandbox, where their calls are still inspected and logged"))
        } else if !required.isEmpty, substrateOnly {
            // runtimes: [substrate] (E26): the launcher runs them in an Agent
            // Substrate actor, never on this computer.
            pairs.append(("Required", "\(agents) run only on Agent Substrate, not on this computer: "
                + "start one with defenseclaw substrate run \(required[0])"))
        } else if !required.isEmpty, noManagedRuntime {
            pairs.append(("Required", "\(agents) cannot run on this managed computer: no allowed sandbox runtime is available here"))
        } else if !required.isEmpty {
            var text = "\(agents) run only in a sandbox on this computer"
            if whenUnavailable == "alert" {
                text += "; where sandboxes can't run they are allowed and your administrators are alerted"
            }
            pairs.append(("Required", text))
        } else {
            pairs.append(("Required", "no agent has to run in a sandbox"))
        }
        let harnesses = allowedHarnesses.map(SandboxHarness.command)
        if !harnesses.isEmpty { pairs.append(("Agents", "only \(Self.andList(harnesses)) may run in a sandbox")) }
        if allowedCredentials == ["none"] {
            pairs.append(("Credentials", "no credentials go into a sandbox"))
        } else if !allowedCredentials.isEmpty {
            pairs.append(("Credentials", "only \(Self.andList(allowedCredentials)) may go into a sandbox"))
        }

        var egress: [String] = []
        if !egressAllowOnly.isEmpty {
            let noun = egressAllowOnly.count == 1 ? "host is" : "hosts are"
            egress.append("only \(egressAllowOnly.count) \(noun) reachable (\(Self.hostList(egressAllowOnly)))")
        }
        if !egressBlock.isEmpty {
            let noun = egressBlock.count == 1 ? "host is" : "hosts are"
            egress.append("\(egressBlock.count) \(noun) always blocked (\(Self.hostList(egressBlock)))")
        }
        pairs.append(("Egress", egress.isEmpty
            ? "your organization limits no hosts; the pack's network rules apply" : egress.joined(separator: "; ")))

        // What the managed gateway allows (sandboxreg.CheckApprovals): under
        // allow_unblock: false an approval lasts this session only and
        // approve --always is refused (#1200, GAP-0169).
        var approvals: String
        if userApprovals == "none" {
            approvals = "you can't approve asks; they are refused"
        } else if userApprovals == "session" || allowUnblock == false {
            approvals = "you may approve asks for this session only"
        } else {
            approvals = "you may approve asks for a session or for good"
        }
        if allowUnblock == false { approvals += "; you can't unblock destinations" }
        pairs.append(("Approvals", approvals))

        if mcpIncluded > 0 || !mcpBlockedReasons.isEmpty {
            let byAsset = mcpBlockedReasons.filter { $0 == "asset_policy" }.count
            let byOrganization = mcpBlockedReasons.count - byAsset
            var mcp = "\(mcpIncluded) of your servers included"
            if byOrganization > 0 { mcp += "; \(byOrganization) blocked by your organization" }
            if byAsset > 0 { mcp += "; \(byAsset) left out by your organization's asset policy" }
            pairs.append(("MCP", mcp))
        }

        var workspace = [workdirMode.isEmpty || workdirMode == "copy" ? "copy mode" : "\(workdirMode) mode"]
        if !allowMount { workspace.append("no mounts") }
        if !allowHostPorts { workspace.append("no host ports") }
        if !allowYolo { workspace.append("skip-permissions off") }
        pairs.append(("Workspace", workspace.joined(separator: "; ")))

        var hooks: [String] = []
        if !onSilence.isEmpty || !maxSilenceAfter.isEmpty {
            let who = harnesses.isEmpty ? required : harnesses
            let prefix = who.isEmpty ? "" : "\(Self.andList(who)): "
            let what = onSilence == "stop" ? "a stop" : "an alert"
            hooks.append("\(prefix)\(what) after \(maxSilenceAfter.isEmpty ? "a while" : maxSilenceAfter) of agent work without hooks")
        }
        if processTree { hooks.append("the process tree is watched") }
        if !hooks.isEmpty { pairs.append(("Hooks", hooks.joined(separator: "; "))) }
        if !deleteStoppedAfter.isEmpty {
            pairs.append(("Cleanup", "a stopped sandbox is deleted after \(deleteStoppedAfter)"))
        }

        var policyID: String
        if policyDigest.hasPrefix("sha256:"), policyDigest.count > 19 {
            policyID = String(policyDigest.prefix(19)) + "…"
        } else {
            policyID = policyDigest.isEmpty ? "(none)" : policyDigest
        }
        policyID += " (yours)"
        let ago = SandboxFormat.ago(updatedAt, now: now)
        if !ago.isEmpty { policyID += ", updated \(ago)" }
        policyID += "; access: \(requestAccess.isEmpty ? "contact your IT help desk" : requestAccess)"
        pairs.append(("Policy id", policyID))
        return pairs
    }
}
