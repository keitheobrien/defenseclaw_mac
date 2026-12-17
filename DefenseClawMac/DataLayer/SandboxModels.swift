// Copyright 2026 Cisco Systems, Inc. and its affiliates
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// SPDX-License-Identifier: Apache-2.0

// OpenShell sandboxes as the daemon's /api/v1/sandbox API describes them
// (internal/openshell/sandboxapi). Pure models and decoding only, so the
// menu bar, Overview and the Sandboxes panel render from one snapshot and the
// logic is testable without SwiftUI. Mirrors the TUI's sandbox_state.py.

import Foundation

/// The sentence every openshell.admin refusal starts with (sandboxapi.AdminMessage).
let sandboxAdminMessage = "blocked by your organization's DefenseClaw policy"
/// sandboxapi.HooksUnreachableWarning.
let sandboxHooksUnreachableWarning = "DefenseClaw hooks are not reaching the daemon; every tool call is being blocked"

/// Text a person or the sandbox wrote, made safe to show: a port of
/// sandbox_state._safe (Go sandboxapi.DisplayText). Tabs and line breaks
/// become spaces, every other control character and bidirectional mark
/// becomes U+FFFD, and `limit` cuts the text to that many UTF-8 bytes at a
/// character boundary. The daemon passes a managed profile's name, its
/// description and the request-access contact through from the
/// organization's policy, so none of them may reorder or hide a line.
enum SandboxText {
    /// The longest request-access contact any surface shows
    /// (sandboxapi.MaxRequestAccessBytes).
    static let maxRequestAccessBytes = 512

    private static let bidiControls: Set<UInt32> = {
        var out: Set<UInt32> = [0x061C, 0x200E, 0x200F]
        out.formUnion(0x202A...0x202E)
        out.formUnion(0x2066...0x2069)
        return out
    }()

    static func safe(_ value: String, limit: Int = 0) -> String {
        var out = String.UnicodeScalarView()
        var bytes = 0
        for scalar in value.unicodeScalars {
            let code = scalar.value
            var shown = scalar
            if code == 0x09 || code == 0x0A || code == 0x0D || code == 0x2028 || code == 0x2029 {
                shown = " "
            } else if code < 0x20 || code == 0x7F || (0x80...0x9F).contains(code) || bidiControls.contains(code) {
                shown = "\u{FFFD}"
            }
            if limit > 0 {
                let width = String(shown).utf8.count
                if bytes + width > limit { break }
                bytes += width
            }
            out.append(shown)
        }
        return String(out)
    }
}

/// The managed daemon's reasons the panel words itself (sandbox_state.py,
/// from Go sandboxapi): the temporary setup-change notice
/// (UnavailableSetupChanging), which says to retry and so gets no
/// "contact IT" line; the organization's switch (OrganizationOffReason);
/// and a profile that refuses the account (AccountNotAllowedReason).
enum SandboxManagedText {
    static let setupChangingNotice = "your organization changed how sandboxes run on this computer, and DefenseClaw "
        + "is still setting that up; try again in a few minutes"
    static let organizationOffReason = "sandboxes are turned off by your organization"
    static let accountNotAllowedReason = "your organization doesn't allow sandboxes for your account"
}

/// The `managed` part of the status (sandboxapi.ManagedStatus, the TUI's
/// ManagedPolicy): the caller's own sandbox policy as the managed gateway
/// resolved it for this account. It names no other account. nil on a
/// computer that is not managed.
struct SandboxManagedPolicy: Sendable, Hashable {
    var profile = ""
    var description = ""
    /// The directory could not be reached: the default profile applies
    /// until it can.
    var provisional = false
    var effectiveDigest = ""
    var updatedAt: Date?
    var requestAccess = ""
    var installMode = ""
    var driver = ""
    var openShellVersion = ""
    var pendingRestart = false
    /// Why sandboxes cannot run for the caller ("" when they can).
    var unavailable = ""
    /// The account's profile refuses sandboxes (managed.account_denied): the
    /// account-wide verdict `sandbox run` refuses with (runtime 1.0.12+).
    var accountDenied = false
}

/// The sandbox.admin switches the panel honours before it asks the daemon
/// (the TUI's AdminPolicy). On a computer the user administers they are read
/// from config.yaml (admin_policy_from_config); on a managed computer the
/// daemon's explain answers (admin_policy_from_explain) and the local file
/// is not read. `allowUnblockKey` is the switch as the user's config.yaml
/// spells it (`openshell.admin.allow_unblock` in a config_version 9 file).
struct SandboxAdminPolicy: Sendable, Hashable {
    var allowUnblock: Bool?
    var allowedHarnesses: [String] = []
    var allowUnblockKey = "sandbox.admin.allow_unblock"

    var unblockRefused: Bool { allowUnblock == false }
    /// The next step after an allow_unblock refusal (ADMIN_UNBLOCK_NEXT).
    var unblockNext: String { "ask your DefenseClaw administrator (\(allowUnblockKey) is off)" }
    /// A saved unblock the organization's policy ignores (ADMIN_UNBLOCK_IGNORED).
    var unblockIgnored: String { "your saved unblock is off: \(allowUnblockKey)" }
    /// sandbox_state._unblock_action: why Unblock is not offered at all.
    var unblockRefusal: String { "Unblocking is \(sandboxAdminMessage); \(unblockNext)." }
    /// sandbox_state._ask_action: why "Always" is not offered.
    var alwaysRefusal: String { "Always-approve is \(sandboxAdminMessage); approve once instead." }
}

/// The OpenShell compute driver a gateway runs, as far as the app needs it:
/// a port of the table in internal/openshell/driver.go (the TUI's
/// COMPUTE_DRIVERS). A driver without host mounts runs every sandbox on a
/// copy, and pull brings the work back.
struct SandboxDriver: Sendable, Hashable {
    var name: String
    var label: String
    var hostMounts: Bool

    static let docker = SandboxDriver(name: "docker", label: "docker", hostMounts: true)
    static let vm = SandboxDriver(name: "vm", label: "MicroVM", hostMounts: false)

    /// openshell.LookupDriver: "" is docker (a daemon older than
    /// gateway.driver drove docker only); a driver the table does not know
    /// mounts nothing, as in Go.
    static func lookup(_ name: String) -> SandboxDriver {
        switch name.trimmingCharacters(in: .whitespaces) {
        case "", "docker": return .docker
        case "vm": return .vm
        case let other: return SandboxDriver(name: other, label: other, hostMounts: false)
        }
    }
}

/// The sandbox backends this build knows: a port of
/// cli/defenseclaw/sandbox_backends.py (itself a mirror of
/// internal/sandboxbackend). Names are the values of `sandbox.backend` and
/// `sandbox run --backend` (runtime 1.0.12+).
struct SandboxBackend: Sendable, Hashable {
    var name: String
    var displayName: String
    var preview = false

    /// The display name, with "(preview)" for a preview backend.
    var label: String { preview ? "\(displayName) (preview)" : displayName }

    static let openShell = SandboxBackend(name: "openshell", displayName: "OpenShell")
    static let box = SandboxBackend(name: "box", displayName: "Strands Box", preview: true)
    static let table: [SandboxBackend] = [.openShell, .box]
    static let defaultName = openShell.name

    static func lookup(_ name: String) -> SandboxBackend? {
        table.first { $0.name == name }
    }

    /// sandbox_state.backend_label: a backend as the panel names it — its
    /// display name, or a name this build does not know as is. Empty (a
    /// daemon of a release before backends, which ran OpenShell only) is
    /// the default backend.
    static func label(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let resolved = trimmed.isEmpty ? defaultName : trimmed
        return lookup(resolved)?.label ?? resolved
    }

    /// sandbox_state.launch_backends: the backends a new run may pick, the
    /// configured one first; none with fewer than two set up (no picker).
    static func launchChoices(_ status: SandboxStatus) -> [String] {
        guard status.backends.count >= 2 else { return [] }
        let first = status.backends.contains(status.backend) ? status.backend : status.backends[0]
        return [first] + status.backends.filter { $0 != first }
    }

    /// tui/panels/setup.py sandbox_backend_lines: one line per backend of a
    /// `sandbox backends --json` report, for the Sandbox setup form's
    /// read-only "Backends" section. Empty when the command did not answer.
    static func setupLines(report: Any?) -> [String] {
        guard let rows = (report as? [String: Any])?["backends"] as? [Any] else { return [] }
        func text(_ value: Any?) -> String {
            ((value as? String) ?? "").trimmingCharacters(in: .whitespaces)
        }
        func truthy(_ value: Any?) -> Bool {
            if let flag = value as? Bool { return flag }
            if let number = value as? NSNumber { return number.boolValue }
            return !text(value).isEmpty
        }
        var lines: [String] = []
        for case let row as [String: Any] in rows {
            let name = text(row["name"])
            guard !name.isEmpty else { continue }
            var label = text(row["display_name"]).isEmpty ? name : text(row["display_name"])
            if truthy(row["preview"]) { label += " (preview)" }
            if text(row["platform"]) == "refused" {
                let reason = text(row["platform_reason"])
                lines.append("\(label): not on this machine (\(reason.isEmpty ? "refused" : reason))")
                continue
            }
            let version = text(row["version"])
            let supported = text(row["supported"])
            let state: String
            if !truthy(row["installed"]) {
                state = "not installed"
            } else if !version.isEmpty, !truthy(row["version_supported"]) {
                state = "\(version), not supported (DefenseClaw drives \(supported))"
            } else {
                state = "installed \(version)".trimmingCharacters(in: .whitespaces)
            }
            let on: String
            if row["enabled"] == nil || row["enabled"] is NSNull {
                on = "your organization decides"
            } else {
                on = truthy(row["enabled"]) ? "sandboxes on" : "sandboxes off"
            }
            lines.append("\(label): \(state) · \(on)")
        }
        return lines
    }
}

enum SandboxStopOutcome {
    /// Whether exit 5 was the unsynced-disk refusal rather than the full-disk
    /// one: only the former has a stop-anyway path (`--discard-unsynced`).
    static func refusedForUnsyncedDisk(output: String) -> Bool {
        output.split(whereSeparator: \.isWhitespace).joined(separator: " ").contains("disk could not be synced first")
    }

    static func keptRunning(name: String, output: String) -> String {
        if refusedForUnsyncedDisk(output: output) {
            // GAP-1595: the CLI's own question was not answered on a terminal.
            return "\(name) keeps running: its MicroVM's disk could not be synced first, so a stop now would lose what it wrote "
                + "since its last sync. Save the work you need (Pull to branch, or defenseclaw sandbox pull \(name) --apply), "
                + "confirm the result, then stop it again; defenseclaw sandbox stop \(name) --discard-unsynced stops it anyway, losing that."
        }
        return "\(name) keeps running: its MicroVM disk is full and holds unpulled work. Free space in the sandbox "
            + "(defenseclaw sandbox exec \(name) -- df -h /), save its work (Pull to branch, or sandbox pull \(name) --apply), "
            + "confirm the result, then stop it; delete it to give that work up. See Activity for details."
    }
}

/// The sandbox commands the Sandboxes panel runs beyond stop/pull/undo, kept
/// here so their argv shape is unit-tested against `defenseclaw sandbox --help`.
enum SandboxCommands {
    /// internal/sandbox/sandboxname.Valid: the only names DefenseClaw gives
    /// a sandbox (lowercase letters, digits and '-', at most 63), which also
    /// keeps a name from the daemon's JSON from being read as a flag before
    /// it goes into a command line.
    static func validName(_ name: String) -> Bool {
        name.range(of: "^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil
    }

    /// A word from the daemon's JSON that is safe as one positional
    /// argument: not empty, not something a command line could read as a
    /// flag, and one word (no white space or control character). The app
    /// passes argv arrays, never a shell string, so nothing else in it can
    /// change the command.
    private static func plainArgument(_ word: String, maxBytes: Int) -> Bool {
        guard let first = word.unicodeScalars.first, first != "-", word.utf8.count <= maxBytes else { return false }
        return !word.unicodeScalars.contains {
            $0.properties.isWhitespace || $0.value < 0x20 || $0.value == 0x7F || (0x80...0x9F).contains($0.value)
        }
    }

    /// A destination from the daemon's feed, safe to hand to
    /// `sandbox unblock HOST`: a host name, an IP literal or a "*." pattern.
    static func validHostArgument(_ host: String) -> Bool { plainArgument(host, maxBytes: 255) }

    /// An ask's ID from the daemon's JSON (manager.approvalID: "ap_" and 16
    /// hex digits), safe as the ID of `sandbox approve|reject NAME ID`.
    static func validApprovalID(_ id: String) -> Bool { plainArgument(id, maxBytes: 160) }

    /// `sandbox undo NAME --preview`: only shows what undo would change
    /// (sandboxcli.Undo returns before any stop or restore; for a copy it
    /// previews the revert of the last `pull --apply`). The TUI shows the
    /// same preview before it asks (sandbox_panel._sandbox_undo).
    static func undoPreview(_ name: String) -> [String] {
        ["sandbox", "undo", name, "--preview"]
    }

    /// Whether an undo preview said there is nothing to put back
    /// (sandboxcli.Undo and undoApply: "nothing to undo: …", "nothing else
    /// to undo: …"), so the destructive button is not offered.
    static func undoPreviewIsEmpty(_ output: String) -> Bool {
        let text = output.lowercased()
        return text.contains("nothing to undo") || text.contains("nothing else to undo")
    }

    /// `sandbox stop NAME --yes --discard-unsynced` (runtime 1.0.7): stops a
    /// sandbox whose MicroVM disk could not be synced, losing what it wrote
    /// since its last sync — the command the refusal text names.
    static func stopDiscardingUnsynced(_ name: String) -> [String] {
        ["sandbox", "stop", name, "--yes", "--discard-unsynced"]
    }

    /// `sandbox delete NAME --yes`: the TUI's d key runs the asking command on
    /// a terminal; the Mac asks in a dialog, then answers yes.
    static func delete(_ name: String) -> [String] {
        ["sandbox", "delete", name, "--yes"]
    }

    static func discardUnsyncedWarning(name: String) -> String {
        "Stops \(name) without syncing its MicroVM disk first (sandbox stop --discard-unsynced), so what it wrote "
            + "since its last sync is lost. Save the work you need first: Pull to branch, or defenseclaw sandbox pull "
            + "\(name) --apply."
    }

    static func deleteWarning(name: String, copyMode: Bool) -> String {
        var text = "Deletes \(name) with its providers, credentials and snapshots (sandbox delete). "
        text += copyMode
            ? "Work on its copy that never came back to the folder (never pulled, or pulled and not applied) is discarded."
            : "Its last snapshot goes with it, so Undo is no longer possible afterwards."
        return text
    }
}

struct SandboxStatus: Sendable, Hashable {
    var loaded = false
    var enabled = false
    var available = false
    var reason = ""
    var gateway = ""
    var gatewayName = ""
    var gatewayWorkspace = ""
    var gatewayVersion = ""
    /// gateway.driver: "docker" or "vm"; empty from a daemon older than the
    /// field, or before a gateway answered.
    var driver = ""
    /// The configured sandbox backend and the backends set up for the
    /// account (runtime 1.0.12+); empty from a daemon of a release before
    /// backends, which ran OpenShell only.
    var backend = ""
    var backends: [String] = []
    var pack = ""
    var profile = ""
    var adminConfigured = false
    var adminAuthority = ""
    var adminDetail = ""
    var sandboxes = 0
    var running = 0
    var pendingApprovals = 0
    /// What holds this machine's OpenShell gateway when sandboxes are off
    /// for this account because another account's process runs it
    /// (GAP-0307): setup would stop there.
    var gatewayElsewhere = ""
    /// The caller's own policy on a managed computer (the status's
    /// `managed` object); nil everywhere else.
    var managed: SandboxManagedPolicy?

    /// Why every new run works on a copy (the gateway's driver mounts no
    /// host folders), or "".
    var copyOnlyNote: String {
        let current = SandboxDriver.lookup(driver)
        guard !driver.isEmpty, !current.hostMounts else { return "" }
        return "\(current.label) sandboxes work on a copy; pull brings the changes back."
    }

    /// sandbox_state.SandboxesPanelModel._account_denied.
    var accountDenied: Bool { managed?.accountDenied == true }
}

struct SandboxRow: Identifiable, Sendable, Hashable {
    var name = ""
    var harness = ""
    var harnessName = ""
    /// The sandbox backend it runs on; empty from a daemon of a release
    /// before backends, which ran OpenShell only.
    var backend = ""
    var phase = ""
    var pack = ""
    var profile = ""
    var workdirMode = ""
    var project = ""
    var workdir = ""
    var yolo = false
    var uptimeSeconds = 0
    var destinations = 0
    var blocked = 0
    var pendingApprovals = 0
    var toolCalls = 0
    var toolBlocked = 0
    var toolAsked = 0
    /// The hook verdicts per hook event, as the harness names it, the most
    /// frequent first ("PreToolUse 12"); otherHookEvents counts those past
    /// the daemon's cap.
    var hookEvents: [String] = []
    var otherHookEvents = 0
    var lastBlocked = ""
    var tampered = 0
    var hooksSilent = false
    /// The session's hooks do not reach DefenseClaw (they fail closed, so
    /// the harness can do nothing); ingressRefused counts refused requests.
    var hooksUnreachable = false
    var unreachableReason = ""
    var ingressRefused = 0
    /// Hook posts DefenseClaw answered with an error (a refused route, the
    /// rate limit): each failed closed, so the harness did not do it.
    var hookFailed = 0
    var lastHookFailure = ""
    var orphaned = false
    var undoAvailable = false
    /// The user kept the last session's changes (the daemon's accept): the
    /// next start takes a new undo point, whoever starts the sandbox.
    var undoAccepted = false
    var nestedRepos: [String] = []
    /// The daemon's warnings and policy clamps for the detail (the TUI's
    /// "Warning" and "Policy clamp" rows): a legacy-supervisor session that
    /// runs unprotected names the command that ends it here.
    var warnings: [String] = []
    var violations: [String] = []
    /// The session runs the supervisor of an OpenShell release older than
    /// the oldest supported one; the daemon never stops it on its own.
    var oldSupervisor = false
    /// The harness image, tagged as `sandbox image list` shows it. Not the
    /// run image a MicroVM boots (defenseclaw.invalid/sandbox-run:...), a
    /// name no other view shows (GAP-0188).
    var image = ""
    var createdAt: Date?
    /// egress.model_providers / harness_vendor / shadow_ai: the AI
    /// destinations by kind (GAP-0319).
    var modelProviders = 0
    var harnessVendor = 0
    var shadowAI = 0
    /// The sandbox's processes are sampled while it runs (observe.process_tree).
    var processTree = false
    /// The repository policy (.defenseclaw/sandbox.yaml) its posture
    /// includes, and the settings it made stricter (GAP-0244).
    var repoPolicy = false
    var repoTightened: [String] = []
    /// OpenShell refuses this conversation's requests: it holds a sandbox
    /// credential placeholder (hooks.placeholder_refused_at).
    var placeholderRefused = false
    /// The last hook failure was a hook post of such a conversation, not
    /// DefenseClaw's answer; hooksAnsweredAt is the first verdict after it
    /// (GAP-0377).
    var hookFailurePlaceholder = false
    var hooksAnsweredAt: Date?

    static let repoPolicyPath = ".defenseclaw/sandbox.yaml"

    var id: String { name }
    var running: Bool { ["ready", "running"].contains(phase.lowercased()) }
    /// The sandbox works on a copy: pull brings its work back, and undo
    /// reverts its last `pull --apply` (it needs no snapshot).
    var copyMode: Bool { workdirMode == "copy" }
    var undoOffered: Bool { copyMode || undoAvailable }
    var undoLabel: String {
        if copyMode { return "reverts the last pull --apply" }
        if !undoAvailable { return "no snapshot" }
        return undoAccepted ? "available; the last session's changes were kept, so the next start takes a new undo point" : "available"
    }
    /// Pull shows the work first; --apply, --branch or --patch-out FILE brings it back.
    var pullCommand: String { "defenseclaw sandbox pull \(name)" }
    /// The work on branch dc/<name>; the working tree stays as it is.
    var pullToBranchArguments: [String] { ["sandbox", "pull", name, "--branch"] }
    /// The work on a branch the user names (`--branch-name BRANCH`), as the
    /// TUI's "Put it on a branch you name" pull action runs it.
    func pullToBranchArguments(named branch: String) -> [String] {
        ["sandbox", "pull", name, "--branch-name", branch.trimmingCharacters(in: .whitespacesAndNewlines)]
    }
    /// sandbox_state.branch_name_problem: why Pull cannot use a branch name,
    /// or nil; git judges the rest (GAP-0266).
    static func branchNameProblem(_ value: String) -> String? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Type a branch name." }
        if name.hasPrefix("-") || name.contains(where: \.isWhitespace) {
            return "A branch name has no spaces and does not start with -."
        }
        return nil
    }
    var harnessLabel: String { harnessName.isEmpty ? (harness.isEmpty ? "—" : harness) : harnessName }

    /// The repository policy as the launch banner words it, or "".
    var repoPolicyText: String {
        guard repoPolicy else { return "" }
        if repoTightened.isEmpty { return "\(Self.repoPolicyPath): the policy is as strict already" }
        let settings = repoTightened.count == 1 ? "1 setting" : "\(repoTightened.count) settings"
        return "\(Self.repoPolicyPath): tightened \(settings) (\(repoTightened.joined(separator: ", ")))"
    }

    /// The AI part of the Sites line, by destination kind (GAP-0319): ""
    /// without AI destinations.
    var aiSitesText: String {
        var parts: [String] = []
        if modelProviders > 0 { parts.append(modelProviders == 1 ? "1 model provider" : "\(modelProviders) model providers") }
        if harnessVendor > 0 { parts.append(harnessVendor == 1 ? "1 harness vendor host" : "\(harnessVendor) harness vendor hosts") }
        if shadowAI > 0 { parts.append("\(shadowAI) shadow AI") }
        return parts.isEmpty ? "" : " · AI: \(parts.joined(separator: ", "))"
    }

    /// The detail's Sites line: contacted, blocked, and the AI destinations.
    var sitesText: String { "\(destinations) contacted, \(blocked) blocked\(aiSitesText)" }

    var policyLabel: String {
        let packText = pack.isEmpty ? "—" : pack
        return (!profile.isEmpty && profile != pack) ? "\(packText)/\(profile)" : packText
    }

    var uptimeText: String { running ? SandboxFormat.duration(uptimeSeconds) : "—" }

    /// "PreToolUse 12 · PostToolUse 11 · Stop 2", as `sandbox status` shows
    /// it (the TUI's SandboxRow.hook_events_text).
    var hookEventsText: String {
        (hookEvents + (otherHookEvents > 0 ? ["other events \(otherHookEvents)"] : [])).joined(separator: " · ")
    }
    var hookEventsLabel: String { hookEventsText.isEmpty ? "—" : hookEventsText }

    /// The last tool block as the detail shows it: the verdict without the
    /// advice written for the agent (detail_pairs: verdict_reason).
    var lastToolBlock: String { SandboxVerdict.reason(lastBlocked) }

    /// The failed hook calls, as the daemon's hook.failed event words them
    /// (the TUI's SandboxRow.hook_failure_alert).
    var hookFailureAlert: String {
        guard hookFailed > 0 else { return "" }
        var line = hookFailed == 1
            ? "1 hook call failed, so the harness's action was blocked (hooks fail closed)"
            : "\(hookFailed) hook calls failed, so the harness's actions were blocked (hooks fail closed)"
        var answered = hookFailed == 1 ? "DefenseClaw answered" : "DefenseClaw last answered"
        if hookFailurePlaceholder {
            answered = "the last was a hook post of a conversation OpenShell refuses for its credential placeholder:"
        }
        if !lastHookFailure.isEmpty { line += "; \(answered) \(lastHookFailure)" }
        if let hooksAnsweredAt {
            line += "; hooks answered again since \(SandboxFormat.clock(hooksAnsweredAt))"
        }
        return line
    }

    /// Plain alert lines: hook tamper, planted repositories, failing or silent hooks.
    var alerts: [String] {
        var out: [String] = []
        if tampered > 0 {
            out.append("hook tamper: \(tampered) tool call(s) ran without a DefenseClaw verdict")
        }
        out.append(contentsOf: nestedRepos)
        if hooksUnreachable {
            let why = unreachableReason.isEmpty ? "" : " (\(unreachableReason))"
            out.append("\(sandboxHooksUnreachableWarning)\(why). Run: defenseclaw sandbox doctor")
        } else if ingressRefused > 0 {
            out.append("OpenShell refused \(ingressRefused) hook request(s) to DefenseClaw")
        }
        if placeholderRefused {
            out.append("OpenShell refuses this conversation's requests: it holds a sandbox credential placeholder; "
                + "start a new conversation (defenseclaw sandbox connect \(name), without --continue)")
        }
        if hookFailed > 0 {
            out.append(hookFailureAlert)
        }
        if hooksSilent {
            out.append("hooks are silent: the harness is active but no DefenseClaw hook has been heard")
        }
        if orphaned {
            out.append("no DefenseClaw binding: its hooks cannot authenticate; delete it and run again")
        }
        return out
    }
}

struct SandboxAsk: Identifiable, Sendable, Hashable {
    var id = ""
    var sandbox = ""
    var kind = ""
    var host = ""
    var port = 0
    var binary = ""
    /// Every host:port approving opens: one ask can cover several ports of
    /// one host (triage.withPorts), while host and port name only the first.
    var endpoints: [String] = []
    var risky = false
    var reason = ""
    var rationale = ""
    var status = ""
    var createdAt: Date?
    /// The bare host of each endpoint, and the proposal's allowed IPs: what
    /// decides whether "always" is offered (alwaysRefusal).
    var endpointHosts: [String] = []
    var allowedIPs: [String] = []
    /// OpenShell's own notes on the proposal, and how often the sandbox tried.
    var securityNotes = ""
    var hitCount = 0

    var destination: String { host.isEmpty ? "—" : SandboxFormat.hostPort(host, port) }
    /// What Approve opens: every endpoint when there are several.
    var opens: String { endpoints.count > 1 ? endpoints.joined(separator: ", ") : destination }
    var kindLabel: String {
        switch kind {
        case "host_port": "a port on this machine"
        case "network_rule": "network"
        default: kind.isEmpty ? "—" : kind
        }
    }

    /// Why "always" is not offered for this ask, or "" (the TUI's
    /// AskRow.always_refusal). The daemon opens a port on this machine, a
    /// private or IP-literal address, and a proposal with allowed IPs for
    /// one sandbox only (manager.alwaysApprovable) and refuses
    /// `approve --always` for them; `risky` marks exactly that reach.
    var alwaysRefusal: String {
        let hosts = endpointHosts.isEmpty ? (host.isEmpty ? [] : [host]) : endpointHosts
        if kind == "host_port" || hosts.contains(where: SandboxFormat.isHostLocal) {
            let portText = port > 0 ? " \(port)" : ""
            return "a port on this machine opens for this sandbox only (future sandboxes: run with --host-port\(portText))"
        }
        if risky || !allowedIPs.isEmpty || hosts.contains(where: SandboxFormat.isIPLiteral) {
            return "private, IP-literal and host-local destinations open for this sandbox only"
        }
        return ""
    }

    /// Whether the ask may be approved for every sandbox
    /// (SandboxesPanelModel.always_offered).
    func alwaysOffered(admin: SandboxAdminPolicy) -> Bool {
        alwaysRefusal.isEmpty && !admin.unblockRefused
    }

    /// Why the Always button is off, for its help text and caption: the
    /// ask's own refusal first, then the organization's.
    func alwaysNote(admin: SandboxAdminPolicy) -> String {
        if !alwaysRefusal.isEmpty { return "No always for \(destination): \(alwaysRefusal); approve once instead." }
        return admin.unblockRefused ? admin.alwaysRefusal : ""
    }

    /// The ask's detail rows, in the TUI's order (detail_pairs, Asks view);
    /// the Decide row says which decisions are open, as the Mac's buttons
    /// name them.
    func detailPairs(admin: SandboxAdminPolicy) -> [(String, String)] {
        var pairs: [(String, String)] = [
            ("Sandbox", sandbox.isEmpty ? "—" : sandbox),
            ("Ask", id),
            ("Kind", kindLabel),
            ("Destination", destination),
        ]
        if endpoints.count > 1 { pairs.append(("Opens", endpoints.joined(separator: ", "))) }
        if !binary.isEmpty { pairs.append(("Binary", binary)) }
        pairs.append(("Risk", risky ? "risky: private, IP-literal or host-local reach" : "—"))
        for (label, value) in [("Reason", reason), ("Rationale", rationale), ("Notes", securityNotes)] where !value.isEmpty {
            pairs.append((label, value))
        }
        if hitCount > 0 { pairs.append(("Attempts", String(hitCount))) }
        let decide: String
        if !alwaysRefusal.isEmpty {
            decide = "Approve once or Reject (no always: \(alwaysRefusal))"
        } else if admin.unblockRefused {
            decide = "Approve once or Reject (always-approve is \(sandboxAdminMessage))"
        } else {
            decide = "Approve, Always or Reject"
        }
        pairs.append(("Decide", decide))
        return pairs
    }
}

/// How a sandbox tool verdict's reason reads without the advice written
/// for the agent (sandbox_state.verdict_reason / verdict_subject). A verdict
/// starts "DefenseClaw policy blocked this action (rule ID: Title)." (the
/// host hook's wording, GAP-1885) or an older gateway's "Blocked by
/// DefenseClaw rule ID: Title.", then says "Do not retry it in another
/// form.", which the feed and the detail leave out.
enum SandboxVerdict {
    private static let reasonPattern = try! NSRegularExpression(
        pattern: #"^((?:Blocked|Held for approval|Flagged) by DefenseClaw (?:rule \S+.*?|policy)"#
            + #"|DefenseClaw (?:policy )?(?:blocked this action|needs your confirmation for this action)"#
            + #"(?: under your organization's policy)?(?: \(.*?\))?)\.(?:\s|$)"#,
        options: [.dotMatchesLineSeparators]
    )
    private static let subjectPattern = try! NSRegularExpression(
        pattern: #"^DefenseClaw (?:policy )?(?:blocked this action|needs your confirmation for this action)"#
            + #"(?: under your organization's policy)?(?: \((.*)\))?$"#,
        options: [.dotMatchesLineSeparators]
    )

    /// A tool verdict's reason without the advice addressed to the agent.
    static func reason(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = reasonPattern.firstMatch(in: trimmed, options: [.anchored], range: range),
              let group = Range(match.range(at: 1), in: trimmed) else { return trimmed }
        return String(trimmed[group])
    }

    /// The rules a verdict reason names ("rule ID: Title"; "" for none), or
    /// nil for a reason in another wording.
    static func subject(_ reason: String) -> String? {
        let range = NSRange(reason.startIndex..., in: reason)
        guard let match = subjectPattern.firstMatch(in: reason, options: [.anchored], range: range) else { return nil }
        guard let group = Range(match.range(at: 1), in: reason) else { return "" }
        return String(reason[group])
    }
}

struct SandboxActivity: Identifiable, Sendable, Hashable {
    var seq = 0
    var epoch = ""
    var time: Date?
    var kind = ""
    var sandbox = ""
    var host = ""
    var port = 0
    var category = ""
    var reason = ""
    var message = ""
    var unblockable = false
    var approvalID = ""
    var tool = ""
    var severity = ""
    var rule = ""
    /// The refusals like this one folded into it ("(and N more like it)").
    var repeats = 0
    /// An egress.unblocked event (or an approved ask for the same host)
    /// lifted this block since it happened; `liftedBy` says which
    /// ("unblocked", "approved").
    var unblocked = false
    var liftedBy = ""

    var id: String { "\(epoch)|\(seq)|\(kind)|\(host)" }
    var isBlockedDestination: Bool { kind == "egress.blocked" && !host.isEmpty }

    /// The same feed event (unblock marks aside): a daemon that restarted
    /// numbers its events from one again, so a sequence number alone is not.
    func isSameEvent(as other: SandboxActivity) -> Bool {
        seq == other.seq && time == other.time && kind == other.kind && sandbox == other.sandbox
            && host == other.host && port == other.port
    }

    /// Tool blocks get their own glyph (the TUI's ActivityRow.glyph):
    /// Unblock lifts only blocked destinations (✗), never a tool verdict.
    var glyph: String {
        switch kind {
        case "egress.allowed": "✓"
        case "egress.blocked", "hook.failed": "✗"
        case "tool.blocked", "hook.blocked": "⊘"
        case "egress.unblocked": "↺"
        case "egress.large_upload", "finding": "⚠"
        case "approval.requested", "tool.asked": "?"
        case "dropped": "…"
        default: "·"
        }
    }

    /// Whether the event is a guardrail verdict on a tool call, which
    /// DefenseClaw's rules decide and no unblock changes.
    var isToolVerdict: Bool { kind == "tool.blocked" || kind == "tool.asked" }

    /// Why DefenseClaw blocked the destination, in a sentence when the
    /// daemon sent one (the TUI's ActivityRow.explanation).
    var explanation: String {
        let sentence = reason.trimmingCharacters(in: .whitespaces)
        if !sentence.isEmpty, !SandboxReasonLabels.isToken(sentence) { return sentence }
        return why
    }

    /// The display line without the glyph the daemon's message may carry.
    var summary: String {
        var text = message.trimmingCharacters(in: .whitespaces)
        if let first = text.first, "✓✗⚠?↺⊘".contains(first) {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        switch kind {
        case "egress.allowed":
            if host == SandboxReasonLabels.openShellHostAlias, port > 0 {
                // As sandboxcli.activityLine words it (GAP-0154, GAP-0182).
                return "\(SandboxFormat.hostPort(host, port)) (port \(port) on this machine)"
            }
            return host.isEmpty ? text : SandboxFormat.hostPort(host, port)
        case "egress.blocked":
            guard !host.isEmpty else {
                return text.isEmpty ? (SandboxReasonLabels.label(reason).nonEmpty ?? "a destination was blocked") : text
            }
            let more = repeats > 0 ? " (and \(repeats) more like it)" : ""
            return SandboxFormat.hostPort(host, port) + (why.isEmpty ? "" : " (\(why))") + more
        case "approval.requested":
            // The daemon's message is a whole sentence ("the sandbox asks to
            // reach port 5432 on your machine"), as the Go CLI prints it; a
            // triage reason that does not say what is asked ("approvals are
            // manual for the strict profile") gets the destination first
            // (the TUI's ActivityRow.summary).
            let destination = host.isEmpty ? "" : SandboxFormat.hostPort(host, port)
            if !text.isEmpty, host.isEmpty || text.contains(host) || text.contains("asks to reach") { return text }
            if !text.isEmpty { return "asks to reach \(destination) (\(text))" }
            return "asks to reach " + (destination.isEmpty ? "a destination" : destination)
        case "tool.blocked":
            // The verdict without the advice written for the agent, and the
            // rules it names said once ("Bash blocked by DefenseClaw rule
            // ID: Title").
            let name = tool.isEmpty ? "tool call" : tool
            let verdict = SandboxVerdict.reason(reason)
            if let subject = SandboxVerdict.subject(verdict) {
                return "\(name) blocked by DefenseClaw" + (subject.isEmpty ? "" : " \(subject)")
            }
            if verdict.hasPrefix("Blocked by ") {
                return "\(name) blocked by \(verdict.dropFirst("Blocked by ".count))"
            }
            return "\(name) blocked" + (verdict.isEmpty ? "" : ": \(verdict)")
        case "tool.asked":
            var verdict = SandboxVerdict.reason(reason)
            if let subject = SandboxVerdict.subject(verdict) {
                verdict = subject.isEmpty ? "DefenseClaw policy" : "DefenseClaw \(subject)"
            }
            return (tool.isEmpty ? "tool call" : tool) + " asked for your confirmation" + (verdict.isEmpty ? "" : ": \(verdict)")
        default:
            return text.isEmpty ? (reason.isEmpty ? kind : reason) : text
        }
    }

    /// Why the destination was refused, in words (the TUI's ActivityRow.why):
    /// SSH first, then a large upload, then a metadata or link-local host by
    /// name whatever refused it, then the reason token as a label.
    var why: String {
        if kind == "egress.blocked", port == SandboxReasonLabels.sshPort, !host.isEmpty {
            return SandboxReasonLabels.sshBlockedText(host)
        }
        if category == "large_upload" { return Self.largeUploadBlockedText(reason) }
        let token = category.isEmpty ? reason : category
        if !token.trimmingCharacters(in: .whitespaces).isEmpty, SandboxReasonLabels.metadataOrLinkLocal(host) {
            return SandboxReasonLabels.metadataText
        }
        return SandboxReasonLabels.label(token)
    }

    /// sandboxapi.LargeUploadBlockedText: the words for a block of the
    /// large-upload block (egress.block_large_uploads), from the proxy's
    /// sentence, which names the threshold.
    static func largeUploadBlockedText(_ reason: String) -> String {
        var clause = reason.trimmingCharacters(in: .whitespaces)
        if clause.hasSuffix(".") { clause.removeLast() }
        guard let first = clause.first else { return "large upload blocked" }
        return "large upload blocked: " + first.lowercased() + clause.dropFirst()
    }
}

/// What the unblock and always-allow dialogs say (sandbox_panel._sandbox_unblock
/// and _sandbox_decide). A managed computer's daemon ends a session unblock
/// at the sandbox's next start and keeps an "always" one in the
/// organization's gateway, not in config.yaml (#1205, GAP-0435), so the
/// texts differ there. `key` is `sandbox.egress.unblocked` as the user's
/// config.yaml spells it.
enum SandboxUnblockText {
    /// Why it was blocked, so the user knows what the unblock lifts.
    static func blocked(why: String) -> String {
        why.isEmpty ? "DefenseClaw blocked this destination." : "DefenseClaw blocked this destination: \(why)"
    }

    static func onlyHere(managed: Bool) -> String {
        managed
            ? "Lifts the block for this session of the sandbox; it ends when the sandbox starts again."
            : "Lifts the block for this sandbox until it is deleted."
    }

    static func everywhere(managed: Bool, key: String) -> String {
        managed
            ? "Your organization's DefenseClaw gateway keeps it for every sandbox of yours while your organization's "
                + "policy allows it; private networks stay closed."
            : "Adds the host to \(key); private networks stay closed."
    }

    /// The second confirmation before an unblock in every sandbox.
    static func confirmEverywhere(managed: Bool, key: String) -> String {
        (managed
            ? "Every sandbox of yours, now and future, may reach it while your organization's policy allows it "
                + "(kept by your organization's DefenseClaw gateway). "
            : "Every sandbox, now and future, may reach it (\(key)). ")
            + "Private networks and this machine stay closed."
    }

    /// The confirmation before an ask is approved for every future sandbox.
    static func alwaysAllow(managed: Bool, key: String) -> String {
        managed
            ? "Every future sandbox of yours may reach it too (kept by your organization's DefenseClaw gateway "
                + "while your organization's policy allows it)."
            : "Every future sandbox may reach it too (\(key))."
    }
}

/// One notification the app should post for new activity.
struct SandboxNotification: Sendable, Hashable {
    enum Kind: String, Sendable { case blocked, ask, finding }
    var kind: Kind
    var id: String
    var title: String
    var body: String
    var sandbox: String
    var host = ""
    var approvalID = ""
}

/// The Sandboxes snapshot the menu bar, Overview and panel share.
struct SandboxSnapshot: Sendable {
    /// The feed keeps this many events, as the TUI's does (FEED_LIMIT); the
    /// daemon's own buffer is the history.
    static let feedLimit = 500
    static let notifyWindow: TimeInterval = 60
    /// How long a live policy change stays on the panel as a chip
    /// (POLICY_CHIP_SECONDS).
    static let policyChipSeconds: TimeInterval = 90
    /// The Asks card with nothing waiting, as the TUI says it (NO_ASKS_TEXT):
    /// what asks depends on each sandbox's pack.
    static let noAsksText = "No asks are waiting. An ask appears when a program connects around DefenseClaw's proxy: "
        + "to a private-network address with any pack, to a host off the allowlist with balanced, "
        + "and to every new destination with strict. A port on this machine asks only if the run named it with --host-port PORT; "
        + "approve that ask to open the port."

    var status = SandboxStatus()
    var sandboxes: [SandboxRow] = []
    var asks: [SandboxAsk] = []
    var activity: [SandboxActivity] = []
    var lastSeq = 0
    /// The event lastSeq names, which tells a daemon that started its feed
    /// over from one that stayed quiet (resumePointLost).
    var resumeEvent: SandboxActivity?
    var fetchedAt: Date?
    var error = ""
    /// (sandbox|host) → when it was last notified, so a flapping destination
    /// raises one notification a minute, not one per connection.
    var notifiedBlocks: [String: Date] = [:]
    var notifiedAsks: Set<String> = []
    /// A live change of the caller's managed policy seen while the app ran:
    /// when, and what changed (the chip).
    var policyChangedAt: Date?
    var policyChangeNote = ""

    /// off, unavailable, unreachable, waiting or ready
    /// (SandboxesPanelModel.state).
    var state: String {
        if !status.loaded { return error.isEmpty ? "waiting" : "unreachable" }
        if !status.enabled { return "off" }
        // A profile that refuses the account closes sandboxes whatever the
        // daemon's OpenShell can do (Go Status.ManagedOff).
        if !status.available || status.accountDenied { return "unavailable" }
        return "ready"
    }

    /// The computer is managed: the daemon answers with the caller's own
    /// policy, and nothing about it is read from config.yaml.
    var managed: Bool { status.managed != nil }

    /// Why sandboxes are off or unavailable on a managed computer: no setup
    /// advice, and nothing about another account
    /// (SandboxesPanelModel.managed_off_text). The order is Go
    /// Status.ManagedOff's: the organization's switch, the account's
    /// profile, the install, then another account's gateway.
    var managedOffText: String {
        guard let current = status.managed else { return "" }
        let unavailable = Self.withoutFinalPeriod(current.unavailable)
        var text: String
        if current.accountDenied, unavailable != SandboxManagedText.organizationOffReason {
            let reason = SandboxManagedText.accountNotAllowedReason
            text = reason.prefix(1).uppercased() + reason.dropFirst()
        } else if !current.unavailable.isEmpty {
            text = "Sandboxes aren't available on this computer: \(current.unavailable)"
        } else if !status.gatewayElsewhere.isEmpty {
            text = "Sandboxes aren't available for your account right now: another account is using them"
        } else {
            text = "Sandboxes are off on this computer; your organization manages this setting"
        }
        if unavailable == SandboxManagedText.setupChangingNotice {
            // A notice that clears by itself: retry, with no exception to
            // ask IT for (GAP-0187).
            while text.hasSuffix(".") { text.removeLast() }
            return text + "."
        }
        let contact = current.requestAccess.trimmingCharacters(in: .whitespaces)
        return text + ". " + (contact.isEmpty
            ? "Need an exception? Please contact your IT help desk."
            : "Need an exception? Contact \(contact)")
    }

    private static func withoutFinalPeriod(_ text: String) -> String {
        var out = text.trimmingCharacters(in: .whitespaces)
        while out.hasSuffix(".") { out.removeLast() }
        return out
    }

    /// What an action that needs sandboxes says while they are off
    /// (SandboxesPanelModel.off_hint).
    var offHint: String {
        if managed { return managedOffText }
        if !status.gatewayElsewhere.isEmpty {
            return "Sandboxes are off for this account: another account runs this machine's OpenShell gateway; "
                + "see: defenseclaw sandbox doctor"
        }
        return "Sandboxes are off; run Setup → Sandbox first"
    }

    /// The chip for a live policy change, or "" once it is old
    /// (SandboxesPanelModel.policy_chip).
    func policyChip(now: Date = Date()) -> String {
        guard let policyChangedAt, managed,
              now.timeIntervalSince(policyChangedAt) <= Self.policyChipSeconds else { return "" }
        return "policy changed: \(policyChangeNote)"
    }

    /// The panel's one policy line on a managed computer, or ""
    /// (SandboxesPanelModel.policy_line; the TUI's "e explains" is the
    /// Mac's "Your policy…" button).
    func policyLine(now: Date = Date()) -> String {
        guard let current = status.managed else { return "" }
        var name = current.profile.isEmpty ? "your organization's policy" : current.profile
        if current.provisional { name += " (provisional: your directory couldn't be reached)" }
        var parts = ["Your policy: \(name)"]
        let ago = SandboxFormat.ago(current.updatedAt, now: now)
        if !ago.isEmpty { parts.append("updated \(ago)") }
        let chip = policyChip(now: now)
        if !chip.isEmpty { parts.append("● \(chip)") }
        return parts.joined(separator: " · ")
    }

    /// The line under the headline: the caller's own policy on a managed
    /// computer (the daemon's answer, never the local file), else the
    /// organization policy config.yaml sets (SandboxesPanelModel.admin_line).
    func adminLine(now: Date = Date()) -> String {
        if managed { return policyLine(now: now) }
        guard status.adminConfigured else { return "" }
        return "Organization policy: \(status.adminDetail.isEmpty ? status.adminAuthority : status.adminDetail)"
    }

    /// Remember a policy that changed while the app ran (a regroup, an
    /// update). The first sight of a policy is no change; neither is a
    /// digest that comes and goes with the daemon
    /// (SandboxesPanelModel._note_policy_change).
    private mutating func notePolicyChange(before: SandboxManagedPolicy?, after: SandboxManagedPolicy?, at now: Date) {
        guard let before, let after, !before.effectiveDigest.isEmpty, !after.effectiveDigest.isEmpty,
              before.effectiveDigest != after.effectiveDigest else { return }
        policyChangedAt = now
        if before.profile != after.profile {
            let floor = "organization floor"
            policyChangeNote = "\(before.profile.isEmpty ? floor : before.profile) → \(after.profile.isEmpty ? floor : after.profile)"
        } else {
            policyChangeNote = "updated"
        }
    }

    var active: [SandboxRow] { sandboxes.filter(\.running) }

    /// Set when the rows on screen are the last good snapshot, not the
    /// daemon's current answer (the TUI's stale_note).
    var staleNote: String {
        guard status.loaded, !error.isEmpty else { return "" }
        let age = fetchedAt.map { " (last update \(SandboxFormat.duration(Int(Date().timeIntervalSince($0)))) ago)" } ?? ""
        return "Showing the last good snapshot\(age): \(error)"
    }

    /// The daemon cannot be asked (the gateway health check fails): keep
    /// the rows, but say they are not current.
    mutating func markUnreachable(_ message: String) {
        error = message.isEmpty ? "its health check fails" : message
    }

    /// Blocked destinations still in force, newest first: blocks an unblock
    /// lifted, and blocks of sandboxes that no longer exist, are history.
    var recentBlocks: [SandboxActivity] {
        activity.reversed().filter { $0.isBlockedDestination && !$0.unblocked && sandboxExists($0.sandbox) }
    }

    private func sandboxExists(_ name: String) -> Bool {
        // Before the first list read nothing is known to be gone.
        name.isEmpty || !status.loaded || sandboxes.contains { $0.name == name }
    }

    /// Mark earlier blocks of `host` as lifted: in `sandbox`, or with
    /// `always` in every sandbox. A later block arrives as a new event.
    /// `liftedBy` is what the feed row says instead of offering Unblock
    /// ("unblocked", "approved").
    mutating func markUnblocked(sandbox: String, host: String, always: Bool, liftedBy: String = "unblocked") {
        guard !host.isEmpty else { return }
        for index in activity.indices {
            let event = activity[index]
            guard event.isBlockedDestination, !event.unblocked, always || event.sandbox == sandbox,
                  SandboxFormat.hostMatches(host, event.host) else { continue }
            activity[index].unblocked = true
            activity[index].unblockable = false
            activity[index].liftedBy = liftedBy
        }
    }

    /// Blocked destinations still in force, newest first, in `sandbox` when
    /// one is named (SandboxesPanelModel.current_blocks).
    func currentBlocks(sandbox: String = "") -> [SandboxActivity] {
        recentBlocks.filter { sandbox.isEmpty || $0.sandbox == sandbox }
    }

    /// TUI total_count counts a destination once per sandbox across ports.
    var attentionCount: Int {
        let destinations = currentBlocks().filter(\.unblockable).map {
            [$0.sandbox, SandboxFormat.normalizeHost($0.host)]
        }
        return asks.count + Set(destinations).count
    }

    /// Why the newest block of `host` (in `sandbox`, when named) happened,
    /// for the unblock dialog (SandboxesPanelModel.block_explanation).
    func blockExplanation(sandbox: String, host: String) -> String {
        currentBlocks(sandbox: sandbox)
            .first { SandboxFormat.hostMatches(host, $0.host) && !$0.explanation.isEmpty }?.explanation ?? ""
    }

    /// A block of a host `sandbox.egress.unblocked` lists, while the
    /// organization turns unblocks off
    /// (SandboxesPanelModel.saved_unblock_ignored).
    func savedUnblockIgnored(_ event: SandboxActivity, admin: SandboxAdminPolicy, savedUnblocks: [String]) -> Bool {
        admin.unblockRefused && event.isBlockedDestination
            && savedUnblocks.contains { SandboxFormat.hostMatches($0, event.host) }
    }

    /// What a feed row says after its summary when Unblock is not the
    /// answer: who lifted the block, or that the organization ignores the
    /// saved unblock (SandboxesPanelModel._feed_suffix; "u unblocks" is the
    /// Mac's Unblock menu).
    func feedNote(_ event: SandboxActivity, admin: SandboxAdminPolicy, savedUnblocks: [String]) -> String {
        if event.unblocked { return event.liftedBy.isEmpty ? "unblocked" : event.liftedBy }
        if savedUnblockIgnored(event, admin: admin, savedUnblocks: savedUnblocks) { return admin.unblockIgnored }
        return ""
    }

    /// Whether Unblock lifts this feed row: a blocked destination still in
    /// force that the organization lets the user lift
    /// (SandboxesPanelModel.unblock_offered).
    func unblockOffered(_ event: SandboxActivity, admin: SandboxAdminPolicy) -> Bool {
        event.isBlockedDestination && event.unblockable && !event.unblocked
            && !admin.unblockRefused && sandboxExists(event.sandbox)
    }

    /// One feed event's detail rows, in the TUI's order (detail_pairs,
    /// Activity view): what happened, why, who decided a tool verdict, and
    /// whether (and why not) the block can be lifted.
    func activityDetailPairs(
        _ event: SandboxActivity, admin: SandboxAdminPolicy, savedUnblocks: [String]
    ) -> [(String, String)] {
        var pairs: [(String, String)] = [
            ("Time", event.time.map { ISO8601DateFormatter().string(from: $0) } ?? "—"),
            ("Sandbox", event.sandbox.isEmpty ? "—" : event.sandbox),
            ("Event", event.kind),
            ("Summary", event.summary),
        ]
        if !event.host.isEmpty { pairs.append(("Destination", SandboxFormat.hostPort(event.host, event.port))) }
        let category = SandboxReasonLabels.label(event.category)
        if !category.isEmpty { pairs.append(("Category", category)) }
        let reason = event.isToolVerdict ? SandboxVerdict.reason(event.reason) : SandboxReasonLabels.label(event.reason)
        if !reason.isEmpty, reason != category { pairs.append(("Reason", reason)) }
        if event.isToolVerdict { pairs.append(("Decided by", Self.toolBlockDecidedBy)) }
        if event.isBlockedDestination {
            let unblock: String
            if event.unblocked {
                unblock = "\(event.liftedBy.isEmpty ? "unblocked" : event.liftedBy) since"
            } else if savedUnblockIgnored(event, admin: admin, savedUnblocks: savedUnblocks) {
                unblock = "\(admin.unblockIgnored); \(admin.unblockNext)"
            } else if admin.unblockRefused {
                unblock = "\(sandboxAdminMessage); \(admin.unblockNext)"
            } else if event.unblockable {
                unblock = sandboxExists(event.sandbox) ? "available: use Unblock" : "\(event.sandbox) no longer exists"
            } else if event.port == SandboxReasonLabels.sshPort {
                unblock = "no unblock opens SSH: use an HTTPS remote"
            } else {
                unblock = "not unblockable here (private networks, metadata and your organization's blocks)"
            }
            pairs.append(("Unblock", unblock))
        }
        return pairs
    }

    /// TOOL_BLOCK_DECIDED_BY: DefenseClaw's rules decided a tool verdict,
    /// not the egress policy, so no unblock changes it.
    static let toolBlockDecidedBy = "DefenseClaw's guardrail rules, which Unblock does not change (see: defenseclaw policy list)"

    /// The sandbox that mounts `folder` (or a folder inside or around it)
    /// live, stopped or not (SandboxesPanelModel.live_mount_holder). A
    /// folder takes one live mount (two would each undo the other's work),
    /// so the daemon refuses a second (sandboxcli.liveMountHolder).
    func liveMountHolder(folder: String) -> SandboxRow? {
        guard !folder.isEmpty else { return nil }
        let target = SandboxFormat.realPath((folder as NSString).expandingTildeInPath)
        return sandboxes.sorted { $0.name < $1.name }.first { row in
            guard row.workdirMode == "mount", !row.project.isEmpty, row.phase != "deleted" else { return false }
            return SandboxFormat.pathsOverlap(target, SandboxFormat.realPath(row.project))
        }
    }

    var headline: String {
        // A managed computer says why in the organization's terms, with no
        // setup advice and nothing about another account
        // (SandboxesPanelModel.headline).
        if let current = status.managed, state == "off" || (state == "unavailable"
            && (!current.unavailable.isEmpty || !status.gatewayElsewhere.isEmpty || status.accountDenied)) {
            return managedOffText
        }
        switch state {
        case "waiting": return "Loading sandboxes…"
        case "unreachable": return "The DefenseClaw daemon is not answering: \(error)"
        case "off":
            if !status.gatewayElsewhere.isEmpty {
                // Setup would stop at the other account's gateway (GAP-0307).
                return "Sandboxes are off for this account: another account runs this machine's OpenShell gateway. "
                    + "Run sandboxes from that account, or have it hand the gateway over; see: defenseclaw sandbox doctor"
            }
            return "Sandboxes are off. Run Setup → Sandbox, or: defenseclaw sandbox setup"
        case "unavailable":
            let why = status.reason.isEmpty ? "the daemon is not connected to OpenShell" : status.reason
            return "Sandboxes are unavailable: \(why). Check: defenseclaw sandbox doctor"
        default:
            var parts = ["\(status.running) running", "\(status.sandboxes) total"]
            if !asks.isEmpty { parts.append("\(asks.count) ask(s) waiting") }
            if !status.gateway.isEmpty { parts.append(status.gateway) }
            return parts.joined(separator: " · ")
        }
    }

    /// Replace the REST part of the snapshot after a successful refresh.
    mutating func apply(status newStatus: SandboxStatus, sandboxes rows: [SandboxRow]?, asks newAsks: [SandboxAsk]?, at now: Date = Date()) {
        notePolicyChange(before: status.managed, after: newStatus.managed, at: now)
        status = newStatus
        if let rows {
            sandboxes = rows.sorted { lhs, rhs in
                if lhs.running != rhs.running { return lhs.running }
                return lhs.name < rhs.name
            }
        }
        if let newAsks {
            asks = newAsks.filter { $0.status.isEmpty || $0.status == "pending" }
        }
        error = ""
        fetchedAt = now
    }

    /// Whether the daemon's feed started over, from a read of the events
    /// after lastSeq - 1. The feed keeps the event lastSeq names until newer
    /// events push it out, so a feed that still counts on answers with it
    /// (or newer ones). An empty answer, or another event under that number,
    /// is a new feed: the daemon restarted and numbers from one again. The
    /// daemon's uptime cannot tell: it stops while the Mac sleeps.
    func resumePointLost(_ events: [SandboxActivity]) -> Bool {
        guard lastSeq > 0 else { return false }
        let feed = events.filter { $0.kind != "dropped" }
        if feed.isEmpty { return true }
        // Runtime 1.0.1 identifies each feed explicitly; keep the event-based
        // fallback for older gateways that do not return an epoch.
        if let first = feed.first, let resumeEvent,
           !first.epoch.isEmpty || !resumeEvent.epoch.isEmpty {
            return first.epoch != resumeEvent.epoch
        }
        // Only newer events: they pushed the resume point out of the feed.
        guard let same = feed.first(where: { $0.seq == lastSeq }) else { return false }
        guard let resumeEvent else { return false }
        return !same.isSameEvent(as: resumeEvent)
    }

    /// Read the daemon's feed from its start again (after resumePointLost):
    /// the old events' numbers mean nothing to the new feed.
    mutating func restartFeed() {
        lastSeq = 0
        resumeEvent = nil
        activity = []
    }

    /// Append new events (by sequence number) and return what to notify.
    mutating func merge(events: [SandboxActivity], notify: Bool, now: Date = Date()) -> [SandboxNotification] {
        var out: [SandboxNotification] = []
        for event in events {
            if event.kind != "dropped" {
                // A "dropped" marker shares its sequence with the next event.
                if event.seq > 0 && event.seq <= lastSeq { continue }
                lastSeq = max(lastSeq, event.seq)
                if event.seq > 0, event.seq == lastSeq { resumeEvent = event }
            }
            if event.kind == "egress.unblocked", !event.host.isEmpty {
                // Reason is the scope: "always" lifts the host everywhere.
                markUnblocked(sandbox: event.sandbox, host: event.host, always: event.reason == "always")
            }
            if event.kind == "approval.resolved", !event.host.isEmpty, Self.approved(event) {
                // OpenShell now allows the host: its earlier blocks in that
                // sandbox are resolved (SandboxesPanelModel.add_events).
                markUnblocked(sandbox: event.sandbox, host: event.host, always: false, liftedBy: "approved")
            }
            activity.append(event)
            if event.kind == "approval.resolved", !event.approvalID.isEmpty {
                asks.removeAll { $0.id == event.approvalID }
            }
            guard notify, let note = notification(for: event, now: now) else { continue }
            out.append(note)
        }
        if activity.count > Self.feedLimit {
            activity.removeFirst(activity.count - Self.feedLimit)
        }
        return out
    }

    /// Whether an approval.resolved event says OpenShell applied the
    /// approval (sandbox_state._approved): its reason is then who approved
    /// it (manager.actorOperator, actorAutomatic); a rejection or a failed
    /// apply carries another reason.
    static func approved(_ event: SandboxActivity) -> Bool {
        ["operator", "automatic"].contains(event.reason)
            && event.message.trimmingCharacters(in: .whitespaces).hasPrefix("approved")
    }

    private mutating func notification(for event: SandboxActivity, now: Date) -> SandboxNotification? {
        switch event.kind {
        case "egress.blocked" where event.unblockable && !event.host.isEmpty:
            let key = "\(event.sandbox)|\(event.host)"
            if let last = notifiedBlocks[key], now.timeIntervalSince(last) < Self.notifyWindow { return nil }
            notifiedBlocks[key] = now
            let why = event.why
            return SandboxNotification(
                kind: .blocked,
                id: "sandbox-block-\(event.seq)",
                // An unblockable block holds the host on every port: the
                // port of the first request would say it stops there.
                title: "Blocked \(event.host)",
                body: (event.sandbox.isEmpty ? "A sandbox" : event.sandbox)
                    + " tried to reach it" + (why.isEmpty ? "." : " (\(why)).") + " Unblock it if the agent needs it.",
                sandbox: event.sandbox,
                host: event.host
            )
        case "approval.requested":
            let key = event.approvalID.isEmpty ? "seq-\(event.seq)" : event.approvalID
            guard !notifiedAsks.contains(key) else { return nil }
            notifiedAsks.insert(key)
            let message = event.message.trimmingCharacters(in: .whitespaces)
            let what = message.isEmpty
                ? "It wants to reach \(SandboxFormat.hostPort(event.host, event.port))."
                : message.prefix(1).uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
            return SandboxNotification(
                kind: .ask,
                id: "sandbox-ask-\(key)",
                title: "\(event.sandbox.isEmpty ? "A sandbox" : event.sandbox) asks for access",
                body: "\(what) Review it in DefenseClaw.",
                sandbox: event.sandbox,
                approvalID: event.approvalID
            )
        case "finding" where event.reason == "nested_repo":
            return SandboxNotification(
                kind: .finding,
                id: "sandbox-finding-\(event.seq)",
                title: "\(event.sandbox.isEmpty ? "A sandbox" : event.sandbox): planted git repository",
                body: event.summary,
                sandbox: event.sandbox
            )
        case "finding" where event.reason == "hooks_unreachable":
            return SandboxNotification(
                kind: .finding,
                id: "sandbox-finding-\(event.seq)",
                title: "\(event.sandbox.isEmpty ? "A sandbox" : event.sandbox): hooks are not reaching DefenseClaw",
                body: event.summary,
                sandbox: event.sandbox
            )
        // The TUI toasts these two as well (SandboxesPanelModel._notice_for):
        // hooks that answer again end the "every tool call is blocked"
        // state, and a tool call that ran without a DefenseClaw verdict is
        // the one finding that means the hooks were bypassed.
        case "finding" where event.reason == "hooks_restored":
            return SandboxNotification(
                kind: .finding,
                id: "sandbox-finding-\(event.seq)",
                title: "\(event.sandbox.isEmpty ? "A sandbox" : event.sandbox): hooks are reaching DefenseClaw again",
                body: event.summary,
                sandbox: event.sandbox
            )
        case "finding" where event.reason == "hook_tamper":
            return SandboxNotification(
                kind: .finding,
                id: "sandbox-finding-\(event.seq)",
                title: "\(event.sandbox.isEmpty ? "A sandbox" : event.sandbox): hook tamper",
                body: event.summary + (event.summary.hasSuffix(".") ? "" : ".") + " Open the sandbox in DefenseClaw for details.",
                sandbox: event.sandbox
            )
        default:
            return nil
        }
    }
}

/// sandboxapi.reasonTexts (internal/openshell/sandboxapi/reasons.go), word
/// for word, so the panel reads like `sandbox activity` and the alerts
/// (the TUI's REASON_LABELS).
enum SandboxReasonLabels {
    /// A refused port 22 is git over SSH or ssh, which OpenShell never opens.
    static let sshPort = 22
    /// packs.OpenShellHostAlias: the name a sandbox reaches this machine by.
    static let openShellHostAlias = "host.openshell.internal"
    /// sandboxapi.metadataText: a cloud metadata or link-local destination,
    /// whatever refused it.
    static let metadataText = "cloud metadata or link-local address, never reachable from a sandbox"

    static let labels: [String: String] = [
        "transparent_tcp_policy_denied": "no OpenShell rule allows it",
        "transparent_tcp_mapping_denied": "no OpenShell rule allows this port",
        "policy_dns_ineligible": "no OpenShell rule allows the name",
        "paste_site": "paste site",
        "file_drop": "file-sharing site",
        "webhook_catcher": "webhook catcher",
        "tunnel": "tunnel service",
        "anonymizer": "anonymizer",
        "host_internal": "this machine",
        "private_network": "private network",
        "port_not_allowed": "port not allowed",
        "invalid_destination": "invalid destination",
        "admin_block": "blocked by your organization",
        "admin_allow_only": "not on your organization's allowed list",
        "operator_block": "on your block list",
        "pack_block": "on the pack's block list",
        "repo_policy_block": "on the repository policy's block list, .defenseclaw/sandbox.yaml",
        "firewall_block": "a deny rule of the host egress firewall",
        "not_allowlisted": "not on the allowlist",
        "rate_limited": "rate limited",
        "ip_literal": "IP address instead of a name",
        "unsupported_rule": "no OpenShell rule allows it, and DefenseClaw does not approve the rule drafted for it",
        "no_endpoints": "the rule drafted for it names no destination",
        "wildcard_destination": "wildcard destination",
        "policy_refused": "the sandbox policy refuses it",
        "admin_violation": "blocked by your organization",
        "blocklisted": "on the block list",
        "agent_proposals_disabled": "no OpenShell rule allows it, and this sandbox takes no new rules",
        "resolves_to_host": "the name leads to this machine",
        "unresolved": "the name does not resolve",
        "multiple_hosts": "the rule drafted for it names several hosts",
        "harness_background_fetch": "a background fetch of the harness, which it does without",
        "rule_limit": "the sandbox added its limit of rules this session",
        "too_many_pending": "too many approvals are waiting",
        "model_host_side": "a connection outside the model channel, which stays open; no OpenShell rule allows it",
        "host_local": "this machine",
    ]

    /// sandboxapi.SSHBlockedText: OpenShell opens no SSH out of a sandbox,
    /// which no unblock changes.
    static func sshBlockedText(_ host: String) -> String {
        "SSH does not leave a sandbox: use an HTTPS remote (https://\(host)/…)"
    }

    /// A lower-case snake_case token (`webhook_catcher`) rather than a sentence.
    static func isToken(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, first == "_" || CharacterSet.letters.contains(first) else { return false }
        return text.unicodeScalars.allSatisfy { $0 == "_" || CharacterSet.alphanumerics.contains($0) }
            && text == text.lowercased()
    }

    /// A reason or category token in plain words (sandboxapi.ReasonText);
    /// other text as is.
    static func label(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard isToken(trimmed) else { return trimmed }
        return labels[trimmed] ?? trimmed.replacingOccurrences(of: "_", with: " ")
    }

    /// sandboxapi.metadataOrLinkLocal: a link-local or cloud metadata
    /// address, or metadata.google.internal.
    static func metadataOrLinkLocal(_ host: String) -> Bool {
        var text = host.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("["), text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        if text.hasSuffix(".") { text.removeLast() }
        if text == "metadata.google.internal" { return true }
        if text.hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }
        let v4 = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        if v4.count == 4, v4.allSatisfy({ ($0 ?? -1) >= 0 && ($0 ?? 256) <= 255 }) {
            let octets = v4.map { $0! }
            if octets[0] == 169, octets[1] == 254 { return true }          // link-local
            return octets == [168, 63, 129, 16]                             // Azure wire server
        }
        // IPv6: link-local fe80::/10, site-local fec0::/10, and the metadata hosts.
        let hextets = text.split(separator: ":", omittingEmptySubsequences: false)
        guard hextets.count >= 3, text.contains(":"), let head = UInt16(hextets[0].isEmpty ? "0" : String(hextets[0]), radix: 16) else {
            return false
        }
        if head & 0xffc0 == 0xfe80 || head & 0xffc0 == 0xfec0 { return true }
        return ["fd20:ce::254", "fd00:c1::a9fe:a9fe"].contains(text)
    }
}

/// GET /sandboxes/{name}/logs: how a stopped sandbox's last detached run
/// ended, from the log its stop kept (GAP-0273).
struct SandboxRunLog: Sendable, Hashable {
    var state = ""
    var exit = ""
    var startedAt: Date?

    static func decode(_ json: Any?) -> SandboxRunLog? {
        guard let d = json as? [String: Any] else { return nil }
        return SandboxRunLog(
            state: (d["state"] as? String) ?? "",
            exit: (d["exit"] as? String) ?? "",
            startedAt: DCDates.parse(d["started_at"])
        )
    }

    /// The detail's line (the TUI's detached_run_text), or "" for a state it
    /// does not know.
    func text(name: String) -> String {
        let outcome: String
        switch state {
        case "exited": outcome = "finished: exited with status \(exit.isEmpty ? "?" : exit)"
        case "interrupted": outcome = "did not finish: the sandbox stopped while it ran"
        case "running": outcome = "was still going when the sandbox stopped"
        default: return ""
        }
        let when = startedAt.map { ", started \(SandboxFormat.clock($0, seconds: false))" } ?? ""
        return "\(outcome)\(when) · log: defenseclaw sandbox logs \(name)"
    }
}

/// GET /sandboxes/{name}/processes rendered as the sandbox detail shows it
/// (the TUI's process_tree_lines): each process under its parent, a
/// process whose parent is not listed starting a tree of its own, at most
/// `limit` lines of `width` characters (the agent chooses its processes'
/// names and arguments).
enum SandboxProcessTree {
    static let lineLimit = 12

    static func lines(from json: Any?, limit: Int = lineLimit, width: Int = 72) -> [String] {
        let payload = (json as? [String: Any]) ?? [:]
        func text(_ raw: Any?) -> String { (raw as? String) ?? "" }
        func int(_ raw: Any?) -> Int {
            if let n = raw as? Int { return n }
            if let n = raw as? Double { return Int(n) }
            if let n = raw as? NSNumber { return n.intValue }
            return 0
        }
        let procs = ((payload["processes"] as? [Any]) ?? [])
            .compactMap { $0 as? [String: Any] }
            .filter { int($0["pid"]) > 0 }
        let byPid = Dictionary(procs.map { (int($0["pid"]), $0) }, uniquingKeysWith: { first, _ in first })
        var children: [Int: [[String: Any]]] = [:]
        var roots: [[String: Any]] = []
        for proc in procs {
            let pid = int(proc["pid"]), ppid = int(proc["ppid"])
            if byPid[ppid] != nil, ppid != pid {
                children[ppid, default: []].append(proc)
            } else {
                roots.append(proc)
            }
        }
        var out: [String] = []
        var seen: Set<Int> = []
        func walk(_ proc: [String: Any], depth: Int) {
            let pid = int(proc["pid"])
            guard !seen.contains(pid), depth <= 32 else { return }
            seen.insert(pid)
            let command = text(proc["cmdline"]).nonEmpty ?? text(proc["comm"]).nonEmpty ?? "?"
            let line = String(repeating: "  ", count: depth) + "\(pid) \(command)"
            out.append(line.count <= width ? line : String(line.prefix(width - 1)) + "…")
            for child in (children[pid] ?? []).sorted(by: { int($0["pid"]) < int($1["pid"]) }) {
                walk(child, depth: depth + 1)
            }
        }
        for root in roots.sorted(by: { int($0["pid"]) < int($1["pid"]) }) { walk(root, depth: 0) }
        if out.count > limit {
            let more = out.count - limit
            out = Array(out.prefix(limit)) + ["...and \(more) more (defenseclaw sandbox ps --tree)"]
        }
        return out
    }

    /// The detail's line while no tree is shown: the sampling interval the
    /// daemon reports (every 5 s on docker, 15 s on the MicroVM driver).
    static func placeholder(from json: Any?, running: Bool) -> String {
        guard running else { return "none while it is stopped" }
        let interval = ((json as? [String: Any])?["interval_seconds"] as? Int) ?? 5
        return "none sampled yet (every \(max(interval, 1)) s while it runs)"
    }
}

/// The alerts (the Alerts panel's rows) raised in each listed sandbox (the
/// TUI's set_alert_events / alerts_cell / alerts_text). An alert older than
/// the sandbox belongs to an earlier one of the same name.
enum SandboxRaisedAlerts {
    static func counts(for row: SandboxRow, alerts: [AlertRow]) -> [Severity: Int] {
        var out: [Severity: Int] = [:]
        for alert in alerts {
            guard case .audit(let event) = alert else { continue }
            // cmd_alerts.py: the row's "sandbox" fact names the sandbox; a
            // sandbox-finding row whose target is the sandbox blanks the
            // fact, so there the target names it (no other row does).
            let named = event.runtimeFacts.first { $0.label == "Sandbox" }?.value ?? ""
            guard named == row.name
                || (named.isEmpty && event.action == "sandbox-finding" && event.target == row.name) else { continue }
            if let since = row.createdAt, event.timestamp < since { continue }
            out[event.severity, default: 0] += 1
        }
        return out
    }

    static func total(_ counts: [Severity: Int]) -> Int { counts.values.reduce(0, +) }

    /// "1 alert" / "N alerts", or "".
    static func cellText(_ counts: [Severity: Int]) -> String {
        let count = total(counts)
        guard count > 0 else { return "" }
        return count == 1 ? "1 alert" : "\(count) alerts"
    }

    /// The detail's Alerts line, or "" when the sandbox raised none.
    static func detailText(_ counts: [Severity: Int]) -> String {
        guard !counts.isEmpty else { return "" }
        let ranked = counts.sorted { $0.key > $1.key || ($0.key == $1.key && $0.key.rawValue < $1.key.rawValue) }
        let parts = ranked.map { "\($0.value) \($0.key.rawValue)" }.joined(separator: ", ")
        return "\(total(counts)) (\(parts)): the Alerts panel lists them; or run defenseclaw alerts"
    }
}

enum SandboxFormat {
    /// sandboxapi.HostPort: the host, with its port unless that is 443
    /// (HTTPS) or unknown. Plain HTTP reads host:80, so an HTTPS and an HTTP
    /// refusal of one host are told apart. An IPv6 literal with its port is
    /// bracketed ("[fd00:ec2::254]:80"; "fd00:ec2::254:80" is another
    /// address).
    static func hostPort(_ host: String, _ port: Int) -> String {
        if port == 0 || port == 443 {
            return host
        }
        let shown = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "\(shown):\(port)"
    }

    /// triage.NormalizeHost: lower case, no brackets, no trailing dot.
    static func normalizeHost(_ host: String) -> String {
        var text = host.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasPrefix("["), text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Whether an unblock pattern covers `host` (exact, or "*." for subdomains).
    static func hostMatches(_ pattern: String, _ host: String) -> Bool {
        let pattern = normalizeHost(pattern), host = normalizeHost(host)
        guard !pattern.isEmpty, !host.isEmpty else { return false }
        if pattern.hasPrefix("*.") { return host.hasSuffix(String(pattern.dropFirst())) }
        return pattern == host
    }

    /// triage.IsHostLocal (sandbox_state._host_local): this machine's names
    /// and loopback or unspecified addresses.
    static func isHostLocal(_ host: String) -> Bool {
        let text = normalizeHost(host)
        if ["localhost", SandboxReasonLabels.openShellHostAlias, "host.docker.internal", "gateway.docker.internal"].contains(text) {
            return true
        }
        if text.hasSuffix(".localhost") { return true }
        guard let address = ipAddress(text) else { return false }
        switch address {
        case .v4(let octets):
            return octets[0] == 127 || octets.allSatisfy { $0 == 0 }
        case .v6(let bytes):
            // ::1 and ::
            return bytes.dropLast().allSatisfy { $0 == 0 } && bytes[15] <= 1
        }
    }

    /// sandbox_state._ip_literal: an IPv4 or IPv6 address rather than a name.
    static func isIPLiteral(_ host: String) -> Bool {
        ipAddress(normalizeHost(host)) != nil
    }

    enum IPAddress { case v4([UInt8]), v6([UInt8]) }

    /// The address `text` spells, as Python's ipaddress.ip_address reads it:
    /// a dotted quad or an IPv6 literal. An IPv4-mapped IPv6 address reads
    /// as its IPv4 address, as the TUI unwraps it.
    static func ipAddress(_ text: String) -> IPAddress? {
        var v4 = in_addr()
        if text.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 {
            return .v4(withUnsafeBytes(of: &v4) { Array($0) })
        }
        var v6 = in6_addr()
        guard text.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 else { return nil }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return .v4(Array(bytes[12...]))
        }
        return .v6(bytes)
    }

    /// os.path.realpath: the path with every symbolic link resolved. A part
    /// that does not exist is kept as written under its resolved parent, as
    /// Python's non-strict realpath does. (URL.resolvingSymlinksInPath drops
    /// "/private" from /private/tmp and /private/var, which would count a
    /// folder under /tmp as a top-level system directory.)
    static func realPath(_ path: String) -> String {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        var existing = standardized
        var missing: [String] = []
        while true {
            if let resolved = realpath(existing, nil) {
                defer { free(resolved) }
                let base = String(cString: resolved)
                guard !missing.isEmpty else { return base }
                return (base == "/" ? "" : base) + "/" + missing.reversed().joined(separator: "/")
            }
            guard existing != "/", !existing.isEmpty else { return standardized }
            let url = URL(fileURLWithPath: existing)
            missing.append(url.lastPathComponent)
            existing = url.deletingLastPathComponent().path
        }
    }

    /// sandbox_state._paths_overlap (workspace.Overlaps): the same folder,
    /// or one inside the other.
    static func pathsOverlap(_ a: String, _ b: String) -> Bool {
        func trimmed(_ path: String) -> String {
            var out = path
            while out.count > 1, out.hasSuffix("/") { out.removeLast() }
            return out
        }
        func prefix(_ root: String) -> String { (root == "/" ? "" : root) + "/" }
        let a = trimmed(a), b = trimmed(b)
        return a == b || a.hasPrefix(prefix(b)) || b.hasPrefix(prefix(a))
    }

    /// "2 min ago" for a time, or "" without one (sandbox_state._ago).
    static func ago(_ when: Date?, now: Date = Date()) -> String {
        guard let when else { return "" }
        let seconds = Int(now.timeIntervalSince(when))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60) min ago" }
        if seconds < 48 * 3600 { return "\(seconds / 3600) h ago" }
        return "\(seconds / 86400) days ago"
    }

    /// A local wall-clock time, HH:MM:SS (or HH:MM), as the TUI's
    /// `.astimezone().strftime` renders the daemon's timestamps.
    static func clock(_ date: Date, seconds: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = seconds ? "HH:mm:ss" : "HH:mm"
        return formatter.string(from: date)
    }

    /// 59s, 12m, 3h05m, 2d04h.
    static func duration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)s" }
        let minutes = s / 60
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return String(format: "%dh%02dm", hours, minutes % 60) }
        return String(format: "%dd%02dh", hours / 24, hours % 24)
    }
}

/// Tolerant decoding: an older daemon that omits a field yields the zero value.
enum SandboxDecoding {
    private static func int(_ raw: Any?) -> Int {
        if let n = raw as? Int { return n }
        if let n = raw as? Double, n.isFinite { return Int(n) }
        return 0
    }

    private static func str(_ raw: Any?) -> String { (raw as? String) ?? "" }
    private static func dict(_ raw: Any?) -> [String: Any] { (raw as? [String: Any]) ?? [:] }
    private static func list(_ raw: Any?) -> [Any] { (raw as? [Any]) ?? [] }

    static func status(from json: Any?) -> SandboxStatus {
        let d = dict(json)
        var out = SandboxStatus()
        out.loaded = true
        out.enabled = (d["enabled"] as? Bool) ?? false
        out.available = (d["available"] as? Bool) ?? false
        out.reason = str(d["reason"])
        let gateway = dict(d["gateway"])
        out.gatewayName = str(gateway["name"])
        out.gatewayWorkspace = str(gateway["workspace"])
        out.gatewayVersion = str(gateway["version"])
        out.driver = str(gateway["driver"]).trimmingCharacters(in: .whitespaces)
        if !gateway.isEmpty {
            let version = str(gateway["version"])
            out.gateway = "OpenShell" + (version.isEmpty ? "" : " \(version)") + " gateway \(str(gateway["name"]))"
            var notes: [String] = out.driver.isEmpty ? [] : [SandboxDriver.lookup(out.driver).label]
            if (gateway["healthy"] as? Bool) == false { notes.append("unhealthy") }
            if !notes.isEmpty { out.gateway += " (\(notes.joined(separator: ", ")))" }
        }
        out.backend = str(d["backend"]).trimmingCharacters(in: .whitespaces)
        out.backends = list(d["backends"]).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        out.pack = str(d["pack"])
        out.profile = str(d["profile"])
        let admin = dict(d["admin"])
        out.adminConfigured = (admin["configured"] as? Bool) ?? false
        out.adminAuthority = str(admin["authority"])
        out.adminDetail = str(admin["detail"])
        out.sandboxes = int(d["sandboxes"])
        out.running = int(d["running"])
        out.pendingApprovals = int(d["pending_approvals"])
        out.gatewayElsewhere = str(d["gateway_elsewhere"])
        out.managed = managed(d["managed"])
        return out
    }

    /// The status's `managed` object, or nil when the computer is not
    /// managed (sandbox_state.decode_managed). Every text the organization
    /// wrote goes through SandboxText.safe, the contact cut to the length
    /// every surface shows.
    static func managed(_ raw: Any?) -> SandboxManagedPolicy? {
        guard let d = raw as? [String: Any] else { return nil }
        func safe(_ key: String, limit: Int = 0) -> String { SandboxText.safe(str(d[key]), limit: limit) }
        return SandboxManagedPolicy(
            profile: safe("profile"),
            description: safe("description"),
            provisional: truthy(d["provisional"]),
            effectiveDigest: str(d["effective_digest"]),
            updatedAt: DCDates.parse(d["updated_at"]),
            requestAccess: safe("request_access", limit: SandboxText.maxRequestAccessBytes),
            installMode: safe("install_mode"),
            driver: safe("driver"),
            openShellVersion: safe("openshell_version"),
            pendingRestart: truthy(d["pending_restart"]),
            unavailable: safe("unavailable"),
            // Only an explicit true refuses the account.
            accountDenied: (d["account_denied"] as? Bool) == true
        )
    }

    /// Python truthiness for a decoded JSON value, as the TUI's `bool(...)`
    /// reads the daemon's switches.
    static func truthy(_ raw: Any?) -> Bool {
        if let flag = raw as? Bool { return flag }
        if let number = raw as? NSNumber { return number.doubleValue != 0 }
        if let text = raw as? String { return !text.isEmpty }
        if let items = raw as? [Any] { return !items.isEmpty }
        if let map = raw as? [String: Any] { return !map.isEmpty }
        return false
    }

    static func sandboxes(from json: Any?) -> [SandboxRow] {
        list(dict(json)["sandboxes"]).compactMap(sandbox)
    }

    static func sandbox(_ raw: Any) -> SandboxRow? {
        let d = dict(raw)
        let name = str(d["name"])
        guard !name.isEmpty else { return nil }
        let hooks = dict(d["hooks"])
        let egress = dict(d["egress"])
        let snapshot = dict(d["snapshot"])
        var row = SandboxRow()
        row.name = name
        row.harness = str(d["harness"])
        row.harnessName = str(d["harness_name"])
        row.backend = str(d["backend"]).trimmingCharacters(in: .whitespaces)
        row.phase = str(d["phase"]).lowercased()
        row.pack = str(d["pack"])
        row.profile = str(d["profile"])
        row.workdirMode = str(d["workdir_mode"])
        row.project = str(d["project"])
        row.workdir = str(d["workdir"])
        row.yolo = (d["yolo"] as? Bool) ?? false
        row.uptimeSeconds = int(d["uptime_seconds"])
        row.destinations = int(egress["destinations"])
        row.blocked = int(egress["blocked"])
        row.pendingApprovals = int(d["pending_approvals"])
        row.toolCalls = int(hooks["tool_calls"])
        row.toolBlocked = int(hooks["tool_blocked"])
        row.toolAsked = int(hooks["tool_asked"])
        row.hookEvents = dict(hooks["events"])
            .map { (name: $0.key, count: int($0.value)) }
            .filter { !$0.name.isEmpty && $0.count > 0 }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
            .map { "\($0.name) \($0.count)" }
        row.otherHookEvents = int(hooks["other_events"])
        row.lastBlocked = str(hooks["last_blocked"])
        row.tampered = int(hooks["tampered"])
        row.hooksSilent = (hooks["silent"] as? Bool) ?? false
        row.hooksUnreachable = (hooks["unreachable"] as? Bool) ?? false
        row.unreachableReason = str(hooks["unreachable_reason"])
        row.ingressRefused = int(hooks["ingress_refused"])
        row.hookFailed = int(hooks["hook_failed"])
        row.lastHookFailure = str(hooks["last_hook_failure"])
        row.placeholderRefused = DCDates.parse(hooks["placeholder_refused_at"]) != nil
        row.hookFailurePlaceholder = str(hooks["last_hook_failure_cause"]) == "credential_placeholder_refused"
        row.hooksAnsweredAt = DCDates.parse(hooks["hooks_answered_at"])
        row.orphaned = (d["orphaned"] as? Bool) ?? false
        row.oldSupervisor = (d["old_supervisor"] as? Bool) ?? false
        row.warnings = list(d["warnings"]).map { str($0) }.filter { !$0.isEmpty }
        // The daemon's violations are objects (sandboxapi.Violation); the TUI
        // shows each one's message, else its detail (sandbox_state.py).
        row.violations = list(d["violations"]).map { raw -> String in
            let violation = dict(raw)
            let message = str(violation["message"])
            return message.isEmpty ? str(violation["detail"]) : message
        }.filter { !$0.isEmpty }
        row.image = str(d["image"])
        row.createdAt = DCDates.parse(d["created_at"])
        row.modelProviders = int(egress["model_providers"])
        row.harnessVendor = int(egress["harness_vendor"])
        row.shadowAI = int(egress["shadow_ai"])
        row.processTree = (d["process_tree"] as? Bool) ?? false
        let repoPolicy = dict(d["repo_policy"])
        row.repoPolicy = !repoPolicy.isEmpty
        row.repoTightened = list(repoPolicy["tightened"]).map { str($0) }.filter { !$0.isEmpty }
        // undone_at is omitted until undo ran (Go omitzero).
        row.undoAvailable = !snapshot.isEmpty && DCDates.parse(snapshot["undone_at"]) == nil
        // accepted_at is omitted until the user keeps a session's changes.
        row.undoAccepted = !snapshot.isEmpty && DCDates.parse(snapshot["accepted_at"]) != nil
        row.nestedRepos = list(d["nested_repos"]).compactMap { item in
            let repo = dict(item)
            let path = str(repo["path"])
            guard !path.isEmpty else { return nil }
            if str(repo["kind"]) == "gitlink" { return "gitlink added to the index: \(path)" }
            let error = str(repo["error"])
            if !error.isEmpty { return "new git repository at \(path) (not quarantined: \(error))" }
            return "new git repository at \(path) quarantined as \(str(repo["quarantined"]))"
        }
        return row
    }

    static func approvals(from json: Any?) -> [SandboxAsk] {
        list(dict(json)["approvals"]).compactMap { raw in
            let d = dict(raw)
            let id = str(d["id"])
            guard !id.isEmpty else { return nil }
            let endpointHosts = list(d["endpoints"]).map { str(dict($0)["host"]) }.filter { !$0.isEmpty }
            return SandboxAsk(
                id: id,
                sandbox: str(d["sandbox"]),
                kind: str(d["kind"]),
                host: str(d["host"]),
                port: int(d["port"]),
                binary: str(d["binary"]),
                endpoints: list(d["endpoints"]).compactMap { item in
                    let endpoint = dict(item)
                    let host = str(endpoint["host"])
                    return host.isEmpty ? nil : SandboxFormat.hostPort(host, int(endpoint["port"]))
                },
                risky: (d["risky"] as? Bool) ?? false,
                reason: str(d["reason"]),
                rationale: str(d["rationale"]),
                status: str(d["status"]),
                createdAt: DCDates.parse(d["created_at"]),
                endpointHosts: endpointHosts,
                allowedIPs: list(d["allowed_ips"]).map { str($0) }.filter { !$0.isEmpty },
                securityNotes: str(d["security_notes"]),
                hitCount: int(d["hit_count"])
            )
        }
    }

    static func activity(from json: Any?) -> [SandboxActivity] {
        list(dict(json)["events"]).compactMap(event)
    }

    static func event(_ raw: Any) -> SandboxActivity? {
        let d = dict(raw)
        let kind = str(d["kind"])
        guard !kind.isEmpty else { return nil }
        var message = str(d["message"])
        if kind == "sandbox.lifecycle", message.isEmpty, !str(d["phase"]).isEmpty {
            message = "now \(str(d["phase"]).lowercased())"
        }
        return SandboxActivity(
            seq: int(d["seq"]),
            epoch: str(d["epoch"]),
            time: DCDates.parse(d["time"]),
            kind: kind,
            sandbox: str(d["sandbox"]),
            host: str(d["host"]),
            port: int(d["port"]),
            category: str(d["category"]),
            reason: str(d["reason"]),
            message: message,
            // A refused port 22 is SSH, which no unblock opens (the daemon
            // sends false; the TUI guards the same way).
            unblockable: ((d["unblockable"] as? Bool) ?? false)
                && !(kind == "egress.blocked" && int(d["port"]) == SandboxReasonLabels.sshPort),
            approvalID: str(d["approval_id"]),
            tool: str(d["tool"]),
            severity: str(d["severity"]),
            rule: str(d["rule"]),
            repeats: int(d["repeats"])
        )
    }

    /// A plain line for a failed sandbox call: the daemon's own sentence for
    /// API refusals (GatewayErrorBody.sandboxMessage), never a raw body.
    static func message(for error: Error) -> String {
        if let gateway = error as? GatewayError {
            return gateway.errorDescription ?? "The DefenseClaw daemon refused the request."
        }
        return error.localizedDescription
    }
}

/// The sandbox config keys an administrator constrains, with the reason
/// (mirrors openshell_admin_locks in tui/panels/setup.py at runtime 1.0.13).
/// Keys are named in the config_version 10 shape (`sandbox.*`); the caller
/// spells them for an older runtime (SandboxConfigKeys.runtimeKey).
enum SandboxAdminLocks {
    static let lockedConfigKeys: [String: [String]] = [
        "pack": ["sandbox.pack", "sandbox.pack_dir"],
        "profile": ["sandbox.profile"],
        "yolo": ["sandbox.yolo"],
        "workdir.mode": ["sandbox.workdir.mode"],
        "workdir.unmask": ["sandbox.workdir.unmask"],
        "mcp.import": ["sandbox.mcp.import"],
        "mcp.host_ports": ["sandbox.mcp.host_ports"],
        "resources": ["sandbox.resources.cpu", "sandbox.resources.memory"],
    ]

    /// `admin` is the sandbox.admin mapping as scalars ("true"/"false") and
    /// lists; `managed` marks an administrator-owned config.yaml; `adminKey`
    /// is the admin block as the user's file spells it (`openshell.admin` in
    /// a config_version 9 file).
    static func locks(
        admin: [String: Any], managed: Bool, keys: [String], adminKey: String = "sandbox.admin"
    ) -> [String: String] {
        if managed {
            return Dictionary(uniqueKeysWithValues: keys.map { ($0, "config.yaml is administrator-owned (managed_enterprise)") })
        }
        var out: [String: String] = [:]
        func lock(_ targets: [String], _ reason: String) {
            for key in targets where out[key] == nil { out[key] = reason }
        }
        func isFalse(_ key: String) -> Bool {
            if let b = admin[key] as? Bool { return !b }
            return (admin[key] as? String)?.lowercased() == "false"
        }
        func isTrue(_ key: String) -> Bool {
            if let b = admin[key] as? Bool { return b }
            return (admin[key] as? String)?.lowercased() == "true"
        }
        if let required = admin["required_pack"] as? String, !required.isEmpty {
            lock(["sandbox.pack", "sandbox.pack_dir"], "your organization requires the \(required) pack")
        }
        if isFalse("allow_yolo") { lock(["sandbox.yolo"], "skip-permissions mode is not allowed") }
        if isFalse("allow_mount") { lock(["sandbox.workdir.mode"], "your organization requires copy mode") }
        if isFalse("allow_host_ports") { lock(["sandbox.mcp.host_ports"], "opening host ports is not allowed") }
        if isFalse("allow_unblock") {
            lock(["sandbox.egress.allow", "sandbox.egress.unblocked", "sandbox.egress.feed"],
                 "unblocking and allow entries are not allowed")
        }
        if isTrue("block_large_uploads") {
            lock(["sandbox.egress.block_large_uploads"], "your organization blocks large uploads to first-seen hosts")
        }
        for entry in (admin["locked"] as? [String]) ?? [] {
            if let targets = lockedConfigKeys[entry] {
                lock(targets, "locked by your organization (\(adminKey).locked: \(entry))")
            }
        }
        return out
    }
}
