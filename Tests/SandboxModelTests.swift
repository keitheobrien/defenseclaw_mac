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

import Foundation
import UserNotifications

@main
struct SandboxModelTests {
    private static var failureCount = 0

    static func main() {
        let unsynced = SandboxStopOutcome.keptRunning(name: "fixture", output: "disk could not be\nsynced first")
        expect(unsynced.contains("keeps running") && unsynced.contains("could not be synced"), "unsynced stop preserves the running sandbox")
        let full = SandboxStopOutcome.keptRunning(name: "fixture", output: "disk is full")
        expect(full.contains("full") && full.contains("pull"), "full disk stop explains how to recover work")
        decodesTheStatusAndSandboxes()
        sortsRunningSandboxesFirstAndKeepsPendingAsks()
        mergesEventsBySequenceAndNotifiesOnce()
        droppedMarkersDoNotSwallowTheNextEvent()
        aFeedThatStartedOverIsReadFromItsStart()
        resolvedAsksLeaveTheSnapshot()
        headlineExplainsEachState()
        anUnreachableDaemonIsNotShownAsCurrent()
        activitySummariesArePlain()
        decodesSandboxAPIErrorBodies()
        adminLocksMirrorThePythonEditor()
        decodingToleratesOmittedFields()
        theStatusNamesTheGatewaysComputeDriver()
        copyRowsPullAndUndoTheLastApply()
        unreachableHooksAreAnAlertAndANotification()
        failedHookCallsAreAnAlert()
        hookEventsAreCountedPerEvent()
        unblockedDestinationsAreNoLongerOffered()
        askTextIsTheDaemonsSentence()
        anAskShowsEveryPortItOpens()
        notificationUnblockNeedsAnUnlockedMac()
        noAsksTextHoldsForEveryPackAndMatchesTheTUI()
        anotherAccountsGatewayIsNotASetupProblem()
        sshBlocksSayUseAnHTTPSRemote()
        reasonTokensReadAsWords()
        decodesTheRuntime103RowFields()
        placeholderRefusalsAreAttributedAndRecoveryShown()
        processTreeLinesMirrorTheTUI()
        detachedRunTextMirrorsTheTUI()
        branchNamesAreValidated()
        raisedAlertsAreCountedPerSandbox()
        stopAnywayAndDeleteMatchTheCLI()
        organizationTextIsSafeAndBounded()
        aManagedComputerSaysWhyInTheOrganizationsWords()
        aProfileThatRefusesTheAccountClosesSandboxes()
        thePolicyLineAndItsChip()
        managedPolicyRowsFollowTheTUI()
        theExplainSetsTheSwitchesAndBacksOff()
        alwaysIsNotOfferedForAsksThatOpenOneSandboxOnly()
        toolVerdictsReadWithoutAdviceForTheAgent()
        anApprovedAskLiftsEarlierBlocks()
        restoredAndTamperedHooksNotify()
        organizationRefusalsAreExplained()
        feedEventsHaveDetailRows()
        theLaunchBuildsTheTUIsArgv()
        launchFoldersAreCheckedLikeTheDaemon()
        wrappersFollowTheConfiguredHarnesses()
        substrateListsParseLikeTheTUI()
        namesFromTheDaemonAreCheckedBeforeArgv()
        theFeedKeepsTheTUIsWindow()
        theHarnessTableAndManagedTextsMatchTheRuntime()
        policyClampRowsReadTheDaemonsViolationObjects()
        if failureCount > 0 {
            FileHandle.standardError.write("\(failureCount) failure(s)\n".data(using: .utf8)!)
            exit(1)
        }
        print("SandboxModelTests: all checks passed")
    }

    /// 1.0.7: a stop refused for an unsynced disk names `--discard-unsynced`;
    /// the TUI's d key runs `sandbox delete`, which asks (`--yes` answers).
    /// sandboxapi.Violation objects: the TUI shows each one's message, else
    /// its detail (sandbox_state.py), so a clamped sandbox gets its Policy
    /// clamp rows instead of an empty list.
    private static func policyClampRowsReadTheDaemonsViolationObjects() {
        var raw = running
        raw["violations"] = [
            ["key": "network_mode", "source": "openshell.admin", "attempted": "open",
             "message": "network_mode: open is not allowed by openshell.admin", "detail": "clamped to egress"],
            ["key": "approvals", "detail": "approvals lowered to policy"],
            ["key": "empty"],
            "not-an-object",
        ]
        raw["warnings"] = ["supervisor is old"]
        let row = SandboxDecoding.sandbox(raw)!
        expect(row.violations == ["network_mode: open is not allowed by openshell.admin", "approvals lowered to policy"],
               "message, else detail, per violation object: \(row.violations)")
        expect(row.warnings == ["supervisor is old"], "warnings stay plain strings")
        expect(SandboxDecoding.sandbox(running)!.violations.isEmpty, "no violations key, no rows")
    }

    private static func stopAnywayAndDeleteMatchTheCLI() {
        expect(SandboxStopOutcome.refusedForUnsyncedDisk(output: "fixture keeps running: its disk could not be\n  synced first"),
               "the unsynced refusal is recognised across line breaks")
        expect(!SandboxStopOutcome.refusedForUnsyncedDisk(output: "disk is full"), "a full disk has no stop-anyway path")
        expect(SandboxCommands.stopDiscardingUnsynced("fixture") == ["sandbox", "stop", "fixture", "--yes", "--discard-unsynced"],
               "stop anyway is the command the refusal names")
        expect(SandboxCommands.delete("fixture") == ["sandbox", "delete", "fixture", "--yes"], "delete answers the CLI's question")
        expect(SandboxCommands.discardUnsyncedWarning(name: "fixture").contains("--discard-unsynced"), "the stop-anyway dialog names the command")
        expect(SandboxCommands.deleteWarning(name: "fixture", copyMode: true).contains("never pulled"), "deleting a copy says what work is discarded")
    }

    private static func anotherAccountsGatewayIsNotASetupProblem() {
        var snapshot = SandboxSnapshot()
        snapshot.apply(status: SandboxDecoding.status(from: [
            "enabled": false, "available": false,
            "reason": "another account runs this machine's OpenShell gateway",
            "gateway_elsewhere": "uid 502 (pid 4411)",
        ]), sandboxes: [], asks: [])
        expect(snapshot.state == "off", "still off")
        expect(snapshot.status.gatewayElsewhere == "uid 502 (pid 4411)", "gateway_elsewhere decoded")
        expect(snapshot.headline.contains("another account runs this machine's OpenShell gateway")
               && snapshot.headline.contains("defenseclaw sandbox doctor") && !snapshot.headline.contains("sandbox setup"),
               "the headline sends the user to doctor, not setup: \(snapshot.headline)")
        snapshot.apply(status: SandboxDecoding.status(from: ["enabled": false, "available": false]), sandboxes: [], asks: [])
        expect(snapshot.headline.contains("defenseclaw sandbox setup"), "an ordinary off install still points at setup")
    }

    private static func sshBlocksSayUseAnHTTPSRemote() {
        let event = SandboxDecoding.event([
            "seq": 9, "kind": "egress.blocked", "sandbox": "docs", "host": "github.com", "port": 22,
            "reason": "transparent_tcp_policy_denied", "unblockable": true,
            "message": "✗ github.com (SSH does not leave a sandbox: use an HTTPS remote (https://github.com/…))",
        ])!
        expect(event.summary == "github.com:22 (SSH does not leave a sandbox: use an HTTPS remote (https://github.com/…))",
               "a refused port 22 says how to fix it: \(event.summary)")
        expect(!event.unblockable, "no unblock opens SSH")
    }

    private static func reasonTokensReadAsWords() {
        let token = SandboxDecoding.event([
            "seq": 10, "kind": "egress.blocked", "sandbox": "docs", "host": "webhook.site", "port": 443,
            "category": "webhook_catcher", "repeats": 3, "message": "✗ webhook.site (webhook catcher) (and 3 more like it)",
        ])!
        expect(token.summary == "webhook.site (webhook catcher) (and 3 more like it)", "tokens become labels, repeats fold: \(token.summary)")
        let unknown = SandboxDecoding.event([
            "seq": 11, "kind": "egress.blocked", "sandbox": "docs", "host": "example.net", "port": 80, "reason": "some_new_reason",
        ])!
        expect(unknown.summary == "example.net:80 (some new reason)", "an unknown token reads with spaces: \(unknown.summary)")
        let metadata = SandboxDecoding.event([
            "seq": 12, "kind": "egress.blocked", "sandbox": "docs", "host": "169.254.169.254", "port": 80, "reason": "host_internal",
        ])!
        expect(metadata.summary.contains("cloud metadata or link-local address"), "a metadata host says so whatever refused it: \(metadata.summary)")
        expect(SandboxReasonLabels.metadataOrLinkLocal("metadata.google.internal") && SandboxReasonLabels.metadataOrLinkLocal("[fe80::1]")
               && SandboxReasonLabels.metadataOrLinkLocal("168.63.129.16") && !SandboxReasonLabels.metadataOrLinkLocal("10.0.0.5")
               && !SandboxReasonLabels.metadataOrLinkLocal("github.com"), "metadata and link-local detection")
        expect(SandboxReasonLabels.label("exfil destination") == "exfil destination", "a sentence is not a token")
        let alias = SandboxDecoding.event([
            "seq": 13, "kind": "egress.allowed", "sandbox": "docs", "host": "host.openshell.internal", "port": 5432,
        ])!
        expect(alias.summary == "host.openshell.internal:5432 (port 5432 on this machine)", "the host alias names the port on this machine: \(alias.summary)")
    }

    private static func decodesTheRuntime103RowFields() {
        var raw = running
        raw["created_at"] = "2026-10-20T08:00:00Z"
        raw["process_tree"] = true
        raw["repo_policy"] = ["path": ".defenseclaw/sandbox.yaml", "digest": "abc", "tightened": ["egress", "yolo"]]
        raw["egress"] = ["destinations": 23, "blocked": 1, "model_providers": 1, "harness_vendor": 2, "shadow_ai": 1]
        let row = SandboxDecoding.sandbox(raw)!
        expect(row.createdAt != nil && row.processTree, "created_at and process_tree decode")
        expect(row.repoPolicyText == ".defenseclaw/sandbox.yaml: tightened 2 settings (egress, yolo)", "repo policy text: \(row.repoPolicyText)")
        expect(row.sitesText == "23 contacted, 1 blocked · AI: 1 model provider, 2 harness vendor hosts, 1 shadow AI", "sites text: \(row.sitesText)")
        var asStrict = raw
        asStrict["repo_policy"] = ["path": ".defenseclaw/sandbox.yaml"]
        expect(SandboxDecoding.sandbox(asStrict)!.repoPolicyText == ".defenseclaw/sandbox.yaml: the policy is as strict already", "as strict already")
        let plain = SandboxDecoding.sandbox(running)!
        expect(!plain.repoPolicy && plain.repoPolicyText.isEmpty && plain.aiSitesText.isEmpty && !plain.processTree, "absent fields stay off")
    }

    private static func placeholderRefusalsAreAttributedAndRecoveryShown() {
        var raw = stopped
        raw["hooks"] = [
            "hook_failed": 2, "last_hook_failure": "HTTP 400",
            "last_hook_failure_cause": "credential_placeholder_refused",
            "placeholder_refused_at": "2026-10-21T09:00:00Z",
            "hooks_answered_at": "2026-10-21T09:05:30Z",
        ]
        let row = SandboxDecoding.sandbox(raw)!
        expect(row.placeholderRefused && row.hookFailurePlaceholder && row.hooksAnsweredAt != nil, "placeholder fields decode")
        expect(row.hookFailureAlert.contains("the last was a hook post of a conversation OpenShell refuses for its credential placeholder: HTTP 400")
               && !row.hookFailureAlert.contains("DefenseClaw last answered"),
               "the failure is attributed to the placeholder, not DefenseClaw: \(row.hookFailureAlert)")
        expect(row.hookFailureAlert.contains("; hooks answered again since "), "recovery is shown: \(row.hookFailureAlert)")
        expect(row.alerts.contains { $0.hasPrefix("OpenShell refuses this conversation's requests") && $0.contains("defenseclaw sandbox connect docs, without --continue") },
               "the persistent alert names the remedy: \(row.alerts)")
        var plain = stopped
        plain["hooks"] = ["hook_failed": 1, "last_hook_failure": "HTTP 503"]
        let ordinary = SandboxDecoding.sandbox(plain)!
        expect(ordinary.hookFailureAlert == "1 hook call failed, so the harness's action was blocked (hooks fail closed); DefenseClaw answered HTTP 503",
               "an ordinary failure still says DefenseClaw answered: \(ordinary.hookFailureAlert)")
    }

    private static func processTreeLinesMirrorTheTUI() {
        let payload: [String: Any] = ["enabled": true, "interval_seconds": 15, "processes": [
            ["pid": 1, "ppid": 0, "comm": "init"],
            ["pid": 30, "ppid": 1, "cmdline": "claude --resume"],
            ["pid": 31, "ppid": 30, "cmdline": "bash -lc make test"],
            ["pid": 20, "ppid": 999, "comm": "orphan"],
            ["pid": 0, "comm": "ignored"],
        ]]
        let lines = SandboxProcessTree.lines(from: payload)
        expect(lines == ["1 init", "  30 claude --resume", "    31 bash -lc make test", "20 orphan"], "tree order and indent: \(lines)")
        expect(SandboxProcessTree.placeholder(from: payload, running: true) == "none sampled yet (every 15 s while it runs)", "the interval the daemon reports")
        expect(SandboxProcessTree.placeholder(from: nil, running: false) == "none while it is stopped", "stopped placeholder")
        let many: [String: Any] = ["processes": (1...15).map { ["pid": $0, "ppid": 0, "comm": "p\($0)"] }]
        let capped = SandboxProcessTree.lines(from: many)
        expect(capped.count == 13 && capped.last == "...and 3 more (defenseclaw sandbox ps --tree)", "capped at 12 lines with a trailer: \(capped.count)")
        let long: [String: Any] = ["processes": [["pid": 7, "cmdline": String(repeating: "x", count: 100)]]]
        expect(SandboxProcessTree.lines(from: long)[0].count == 72 && SandboxProcessTree.lines(from: long)[0].hasSuffix("…"), "long lines are cut")
    }

    private static func detachedRunTextMirrorsTheTUI() {
        let exited = SandboxRunLog.decode(["name": "docs", "state": "exited", "exit": "0", "log": "done"])!
        expect(exited.text(name: "docs") == "finished: exited with status 0 · log: defenseclaw sandbox logs docs", "exited: \(exited.text(name: "docs"))")
        let interrupted = SandboxRunLog.decode(["state": "interrupted", "started_at": "2026-10-21T09:05:30Z"])!
        let text = interrupted.text(name: "docs")
        expect(text.hasPrefix("did not finish: the sandbox stopped while it ran, started ") && text.hasSuffix(" · log: defenseclaw sandbox logs docs"), "interrupted with start time: \(text)")
        expect(SandboxRunLog.decode(["state": "running"])!.text(name: "x") == "was still going when the sandbox stopped · log: defenseclaw sandbox logs x", "running")
        expect(SandboxRunLog.decode(["state": "weird"])!.text(name: "x").isEmpty && SandboxRunLog.decode("nope") == nil, "unknown states and bodies yield nothing")
    }

    private static func branchNamesAreValidated() {
        expect(SandboxRow.branchNameProblem("  ") == "Type a branch name.", "empty")
        expect(SandboxRow.branchNameProblem("-x") != nil && SandboxRow.branchNameProblem("feat x") != nil, "dash prefix and spaces")
        expect(SandboxRow.branchNameProblem("feat/x") == nil, "a plain name is for git to judge")
        let row = SandboxDecoding.sandbox(stopped)!
        expect(row.pullToBranchArguments(named: " feat/x ") == ["sandbox", "pull", "docs", "--branch-name", "feat/x"], "named branch argv")
    }

    private static func raisedAlertsAreCountedPerSandbox() {
        var raw = running
        raw["created_at"] = "2026-10-20T08:00:00Z"
        let row = SandboxDecoding.sandbox(raw)!
        func alert(_ id: String, at: String, severity: Severity, sandbox: String, target: String = "", action: String = "sandbox-finding") -> AlertRow {
            .audit(AuditEvent(id: id, timestamp: DCDates.parse(at)!, action: action, eventType: "runtime-alert",
                              connector: "claudecode", target: target, actor: "", details: "", structuredJSON: "",
                              severity: severity, runID: "",
                              runtimeFacts: sandbox.isEmpty ? [] : [InventoryField(label: "Sandbox", value: sandbox)]))
        }
        let alerts = [
            alert("a", at: "2026-10-21T09:00:00Z", severity: .high, sandbox: row.name),
            alert("b", at: "2026-10-21T09:01:00Z", severity: .medium, sandbox: row.name),
            alert("c", at: "2026-10-21T09:02:00Z", severity: .high, sandbox: "", target: row.name),
            alert("old", at: "2026-10-19T09:00:00Z", severity: .critical, sandbox: row.name),
            alert("other", at: "2026-10-21T09:03:00Z", severity: .critical, sandbox: "docs"),
            // A skill named like the sandbox: not a sandbox finding, so its target does not name the sandbox.
            alert("skill", at: "2026-10-21T09:04:00Z", severity: .critical, sandbox: "", target: row.name, action: "scan-finding"),
        ]
        let counts = SandboxRaisedAlerts.counts(for: row, alerts: alerts)
        expect(counts == [.high: 2, .medium: 1], "alerts since the sandbox was created, by sandbox fact or target: \(counts)")
        expect(SandboxRaisedAlerts.cellText(counts) == "3 alerts" && SandboxRaisedAlerts.cellText([:]).isEmpty, "cell text")
        expect(SandboxRaisedAlerts.detailText(counts) == "3 (2 HIGH, 1 MEDIUM): the Alerts panel lists them; or run defenseclaw alerts",
               "detail text: \(SandboxRaisedAlerts.detailText(counts))")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            failureCount += 1
            FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!)
        }
    }

    private static let running: [String: Any] = [
        "name": "myapp-claude-7f3a", "harness": "claudecode", "harness_name": "Claude Code",
        "phase": "ready", "pack": "open", "profile": "open", "workdir_mode": "mount",
        "uptime_seconds": 3725, "egress": ["destinations": 23, "blocked": 1],
        "hooks": ["tool_calls": 57, "tool_blocked": 1, "tampered": 2],
        "snapshot": ["kind": "git"],
        "nested_repos": [["kind": "repository", "path": "vendor/x/.git", "quarantined": "vendor/x/.git.dc"]],
    ]
    private static let stopped: [String: Any] = [
        "name": "docs", "harness": "claudecode", "phase": "stopped", "pack": "open", "profile": "strict",
        "workdir_mode": "copy", "snapshot": ["kind": "git", "undone_at": "2026-09-27T10:00:00Z"],
    ]
    private static let blocked: [String: Any] = [
        "seq": 5, "kind": "egress.blocked", "sandbox": "myapp-claude-7f3a", "host": "webhook.site",
        "category": "exfil destination", "unblockable": true, "message": "✗ webhook.site (exfil destination)",
    ]

    private static func decodesTheStatusAndSandboxes() {
        let status = SandboxDecoding.status(from: [
            "enabled": true, "available": true, "sandboxes": 2, "running": 1, "pending_approvals": 1,
            "gateway": ["name": "openshell", "version": "0.1.1", "healthy": true],
            "admin": ["configured": true, "authority": "authoritative", "detail": "administrator-owned"],
        ])
        expect(status.loaded && status.enabled && status.available, "status flags")
        expect(status.gateway == "OpenShell 0.1.1 gateway openshell", "gateway text: \(status.gateway)")
        expect(status.adminConfigured && status.adminAuthority == "authoritative", "admin status")

        let rows = SandboxDecoding.sandboxes(from: ["sandboxes": [running, stopped, ["phase": "ready"]]])
        expect(rows.count == 2, "a row without a name is dropped")
        let row = rows[0]
        expect(row.running && row.uptimeText == "1h02m", "uptime \(row.uptimeText)")
        expect(row.undoAvailable, "snapshot not undone yet")
        expect(row.alerts.contains { $0.contains("2 tool call(s) ran without a DefenseClaw verdict") }, "tamper alert")
        expect(row.alerts.contains { $0.contains("quarantined as vendor/x/.git.dc") }, "nested repo alert")
        expect(rows[1].policyLabel == "open/strict" && !rows[1].undoAvailable && rows[1].uptimeText == "—",
               "stopped row")
    }

    private static func sortsRunningSandboxesFirstAndKeepsPendingAsks() {
        var snapshot = SandboxSnapshot()
        snapshot.apply(
            status: SandboxDecoding.status(from: ["enabled": true, "available": true]),
            sandboxes: SandboxDecoding.sandboxes(from: ["sandboxes": [stopped, running]]),
            asks: SandboxDecoding.approvals(from: ["approvals": [
                ["id": "a1", "sandbox": "x", "status": "pending", "host": "host.openshell.internal", "port": 5432],
                ["id": "a2", "sandbox": "x", "status": "approved"],
            ]])
        )
        expect(snapshot.sandboxes.map(\.name) == ["myapp-claude-7f3a", "docs"], "running first")
        expect(snapshot.asks.map(\.id) == ["a1"], "only pending asks")
        expect(snapshot.asks[0].destination == "host.openshell.internal:5432", "ask destination")
        expect(snapshot.state == "ready", "ready state")
    }

    private static func mergesEventsBySequenceAndNotifiesOnce() {
        var snapshot = SandboxSnapshot()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let events = SandboxDecoding.activity(from: ["events": [
            ["seq": 4, "kind": "egress.allowed", "host": "registry.npmjs.org"],
            blocked,
            ["seq": 6, "kind": "egress.blocked", "host": "10.0.0.5", "unblockable": false],
            ["seq": 7, "kind": "approval.requested", "sandbox": "myapp-claude-7f3a", "approval_id": "a1",
             "message": "host.openshell.internal:5432"],
        ]])
        let notes = snapshot.merge(events: events, notify: true, now: start)
        expect(notes.map(\.kind) == [.blocked, .ask], "one block and one ask notification")
        expect(notes[0].host == "webhook.site" && notes[0].sandbox == "myapp-claude-7f3a", "block target")
        expect(notes[0].title == "Blocked webhook.site", "block title \(notes[0].title)")
        // An unblockable block holds the host on every port, and the
        // notification is once per host: the first request's ":80" would
        // say the block stops there.
        var plain = SandboxSnapshot()
        var http = blocked
        http["port"] = 80
        let first = plain.merge(events: SandboxDecoding.activity(from: ["events": [http]]), notify: true, now: start)
        expect(first.first?.title == "Blocked webhook.site", "block title without the port \(first.first?.title ?? "")")
        expect(notes[1].approvalID == "a1", "ask id")
        expect(snapshot.lastSeq == 7, "last seq")
        expect(snapshot.merge(events: events, notify: true, now: start).isEmpty, "a replay adds nothing")
        var again = blocked
        again["seq"] = 8
        let soon = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [again]]),
                                  notify: true, now: start.addingTimeInterval(30))
        expect(soon.isEmpty, "the same destination within a minute does not notify again")
        again["seq"] = 9
        let later = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [again]]),
                                   notify: true, now: start.addingTimeInterval(61))
        expect(later.count == 1, "after a minute it notifies again")
        expect(snapshot.recentBlocks.first?.seq == 9, "recent blocks are newest first")
        var backlog = SandboxSnapshot()
        expect(backlog.merge(events: events, notify: false).isEmpty, "backlog never notifies")
    }

    private static func droppedMarkersDoNotSwallowTheNextEvent() {
        var snapshot = SandboxSnapshot()
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [
            ["seq": 10, "kind": "dropped", "message": "12 events were skipped"],
            ["seq": 10, "kind": "egress.allowed", "host": "a"],
        ]]), notify: true)
        expect(snapshot.activity.map(\.kind) == ["dropped", "egress.allowed"], "marker plus event")
    }

    private static func aFeedThatStartedOverIsReadFromItsStart() {
        var snapshot = SandboxSnapshot()
        let last: [String: Any] = ["seq": 40, "kind": "egress.allowed", "host": "a.example", "time": "2026-09-27T12:00:00Z"]
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [last]]), notify: false)
        func lost(_ events: [[String: Any]]) -> Bool {
            snapshot.resumePointLost(SandboxDecoding.activity(from: ["events": events]))
        }
        var newer = blocked
        newer["seq"] = 45
        expect(!lost([last, newer]), "the daemon still holds the resume point")
        expect(!lost([newer]), "only newer events pushed it out")
        expect(lost([]), "a restarted daemon with fewer events")
        var other = last
        other["time"] = "2026-09-27T13:00:00Z"
        expect(lost([other]), "another event under that number")
        var epochEvent = last
        epochEvent["epoch"] = "first-daemon"
        snapshot.restartFeed()
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [epochEvent]]), notify: false)
        var laterEpoch = newer
        laterEpoch["epoch"] = "first-daemon"
        expect(!lost([laterEpoch]), "same epoch keeps the cursor even when the resume event aged out")
        laterEpoch["epoch"] = "next-daemon"
        expect(lost([laterEpoch]), "new epoch resets even when sequence exceeds old cursor")
        let decoded = SandboxDecoding.activity(from: ["events": [epochEvent, laterEpoch]])
        expect(decoded[0].epoch == "first-daemon" && decoded[0].id != decoded[1].id, "epoch decoded and included in identity")
        snapshot.restartFeed()
        expect(snapshot.lastSeq == 0 && snapshot.activity.isEmpty && !lost([]), "read from the start again")
    }

    private static func resolvedAsksLeaveTheSnapshot() {
        var snapshot = SandboxSnapshot()
        snapshot.asks = [SandboxAsk(id: "a1", sandbox: "x", status: "pending")]
        _ = snapshot.merge(events: [SandboxActivity(seq: 3, kind: "approval.resolved", approvalID: "a1")], notify: true)
        expect(snapshot.asks.isEmpty, "resolved ask removed")
    }

    private static func headlineExplainsEachState() {
        var snapshot = SandboxSnapshot()
        expect(snapshot.state == "waiting", "waiting")
        snapshot.error = "the DefenseClaw daemon is not reachable"
        expect(snapshot.state == "unreachable" && snapshot.headline.contains("not answering"), "unreachable")
        snapshot.apply(status: SandboxDecoding.status(from: ["enabled": false]), sandboxes: [], asks: [])
        expect(snapshot.state == "off" && snapshot.headline.contains("defenseclaw sandbox setup"), "off")
        snapshot.apply(status: SandboxDecoding.status(from: ["enabled": true, "reason": "gateway down"]),
                       sandboxes: [], asks: [])
        expect(snapshot.state == "unavailable" && snapshot.headline.contains("gateway down"), "unavailable")
    }

    private static func anUnreachableDaemonIsNotShownAsCurrent() {
        var never = SandboxSnapshot()
        never.markUnreachable("")
        expect(never.state == "unreachable", "never reached: not Loading forever (\(never.state))")
        expect(never.headline == "The DefenseClaw daemon is not answering: its health check fails",
               "headline says why: \(never.headline)")

        var stale = SandboxSnapshot()
        stale.apply(status: SandboxDecoding.status(from: ["enabled": true, "available": true]),
                    sandboxes: SandboxDecoding.sandboxes(from: ["sandboxes": [running]]), asks: [])
        expect(stale.staleNote.isEmpty, "a fresh snapshot has no note")
        stale.markUnreachable("the DefenseClaw gateway is offline")
        expect(stale.staleNote.hasPrefix("Showing the last good snapshot"), "stale note: \(stale.staleNote)")
        expect(stale.staleNote.hasSuffix(": the DefenseClaw gateway is offline"), "stale note says why")
        expect(stale.sandboxes.count == 1, "the rows stay")
    }

    private static func activitySummariesArePlain() {
        let block = SandboxDecoding.event(blocked)!
        expect(block.summary == "webhook.site (exfil destination)", "block summary \(block.summary)")
        let tool = SandboxActivity(kind: "tool.blocked", tool: "Bash")
        expect(tool.summary == "Bash blocked", "tool summary")
        let ask = SandboxActivity(kind: "tool.asked", reason: "C2-WEBHOOK-SITE", tool: "Bash")
        expect(ask.glyph == "?" && ask.summary == "Bash asked for your confirmation: C2-WEBHOOK-SITE", "ask summary \(ask.summary)")
        // A refused port 22 is SSH whatever refused it (the TUI words SSH
        // first); another port keeps the reason.
        let privatePort = SandboxActivity(kind: "egress.blocked", host: "10.0.0.5", port: 5432, reason: "private_network")
        expect(privatePort.summary == "10.0.0.5:5432 (private network)", "private summary: \(privatePort.summary)")
        let lifecycle = SandboxDecoding.event(["seq": 1, "kind": "sandbox.lifecycle", "phase": "Stopped"])!
        expect(lifecycle.summary == "now stopped", "lifecycle summary")
        // The large-upload block names the threshold the upload crossed.
        let upload = SandboxActivity(kind: "egress.blocked", host: "files.example.net", category: "large_upload",
                                     reason: "This sandbox tried to send more than 10 MiB to a destination it had not contacted before.")
        expect(upload.summary == "files.example.net (large upload blocked: this sandbox tried to send more than 10 MiB "
               + "to a destination it had not contacted before)", "large upload summary \(upload.summary)")
        // An HTTPS and a plain-HTTP refusal of one host read apart (PR 1022
        // live retest N3): the port shows unless it is 443.
        let https = SandboxActivity(kind: "egress.blocked", host: "httpbin.org", port: 443, category: "large_upload", reason: "Blocked.")
        let http = SandboxActivity(kind: "egress.blocked", host: "httpbin.org", port: 80, category: "large_upload", reason: "Blocked.")
        expect(https.summary == "httpbin.org (large upload blocked: blocked)", "https summary \(https.summary)")
        expect(http.summary == "httpbin.org:80 (large upload blocked: blocked)", "http summary \(http.summary)")
        // An IPv6 literal with its port is bracketed: "fd00:ec2::254:80" is
        // another address (PR 1022 review of N3).
        expect(SandboxFormat.hostPort("fd00:ec2::254", 80) == "[fd00:ec2::254]:80", "ipv6 host port")
        expect(SandboxFormat.hostPort("fd00:ec2::254", 443) == "fd00:ec2::254", "ipv6 on 443")
        expect(SandboxFormat.hostPort("[::1]", 8080) == "[::1]:8080", "bracketed ipv6 host port")
    }

    private static func decodesSandboxAPIErrorBodies() {
        let admin = GatewayErrorBody.sandboxMessage(
            body: #"{"code":"admin_violation","error":"unblocking is not allowed"}"#)
        expect(admin == "\(sandboxAdminMessage): unblocking is not allowed", "admin prefix: \(admin ?? "nil")")
        let already = GatewayErrorBody.sandboxMessage(
            body: #"{"code":"admin_violation","error":"blocked by your organization's DefenseClaw policy: x"}"#)
        expect(already == "blocked by your organization's DefenseClaw policy: x", "no double prefix")
        let flagged = GatewayErrorBody.sandboxMessage(
            body: #"{"code":"policy_violation","error":"approve-always is off","violation":{"admin":true}}"#)
        expect(flagged == "\(sandboxAdminMessage): approve-always is off", "violation.admin prefix")
        let conflict = GatewayErrorBody.sandboxMessage(body: #"{"code":"conflict","error":"stop sandbox x first"}"#)
        expect(conflict == "stop sandbox x first", "conflict message")
        expect(GatewayErrorBody.sandboxMessage(body: "plain text") == nil, "not a sandbox error")
        expect(GatewayErrorBody.sandboxMessage(body: #"{"error":"no code"}"#) == nil, "needs a code")
        let degraded = GatewayError.degraded(status: 403, body: #"{"code":"admin_violation","error":"no"}"#)
        expect(SandboxDecoding.message(for: degraded) == "\(sandboxAdminMessage): no", "degraded 403 reads plainly")
    }

    private static func adminLocksMirrorThePythonEditor() {
        // Runtime 1.0.12+ names the keys in the config_version 10 shape.
        let keys = ["sandbox.pack", "sandbox.yolo", "sandbox.profile", "sandbox.egress.unblocked",
                    "sandbox.resources.cpu", "sandbox.egress.block_large_uploads"]
        let locks = SandboxAdminLocks.locks(
            admin: ["required_pack": "balanced", "allow_yolo": "false", "allow_unblock": false,
                    "block_large_uploads": "true", "locked": ["resources"]],
            managed: false,
            keys: keys,
            adminKey: "openshell.admin"
        )
        expect(locks["sandbox.pack"] == "your organization requires the balanced pack", "required pack")
        expect(locks["sandbox.yolo"] == "skip-permissions mode is not allowed", "yolo")
        expect(locks["sandbox.egress.unblocked"] == "unblocking and allow entries are not allowed", "unblock")
        expect(locks["sandbox.resources.cpu"] == "locked by your organization (openshell.admin.locked: resources)",
               "locked, naming the admin block as a config_version 9 file spells it")
        expect(locks["sandbox.profile"] == nil, "profile stays editable")
        expect(locks["sandbox.egress.block_large_uploads"] == "your organization blocks large uploads to first-seen hosts",
               "upload block")
        let v10 = SandboxAdminLocks.locks(admin: ["locked": ["yolo"]], managed: false, keys: keys)
        expect(v10["sandbox.yolo"] == "locked by your organization (sandbox.admin.locked: yolo)", "config_version 10 admin block name")
        let managed = SandboxAdminLocks.locks(admin: [:], managed: true, keys: keys)
        expect(managed.count == keys.count, "managed_enterprise locks every key")
    }

    private static func unreachableHooksAreAnAlertAndANotification() {
        var raw = running
        raw["hooks"] = ["unreachable": true, "unreachable_reason": "no hook arrived in 90s"]
        let row = SandboxDecoding.sandbox(raw)!
        expect(row.alerts.contains {
            $0.hasPrefix("\(sandboxHooksUnreachableWarning) (no hook arrived in 90s)")
                && $0.contains("defenseclaw sandbox doctor")
        }, "unreachable alert: \(row.alerts)")
        raw["hooks"] = ["ingress_refused": 2]
        expect(SandboxDecoding.sandbox(raw)!.alerts.contains { $0.contains("refused 2 hook request(s)") },
               "refused ingress alert")
        var snapshot = SandboxSnapshot()
        let notes = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [
            ["seq": 50, "kind": "finding", "sandbox": "x", "reason": "hooks_unreachable",
             "message": "⚠ \(sandboxHooksUnreachableWarning) (why). Run: defenseclaw sandbox doctor"],
        ]]), notify: true)
        expect(notes.count == 1 && notes[0].title == "x: hooks are not reaching DefenseClaw", "unreachable note")
        expect(notes.first?.body.hasPrefix(sandboxHooksUnreachableWarning) == true, "note body without the glyph")
    }

    private static func failedHookCallsAreAnAlert() {
        var hooks = running
        hooks["hooks"] = ["hook_failed": 3, "last_hook_failure": "HTTP 429 Too Many Requests"]
        let row = SandboxDecoding.sandbox(hooks)
        let expected = "3 hook calls failed, so the harness's actions were blocked (hooks fail closed); "
            + "DefenseClaw last answered HTTP 429 Too Many Requests"
        expect(row?.alerts.contains(expected) == true, "hook failure alert (the TUI's wording): \(row?.alerts ?? [])")
        hooks["hooks"] = ["hook_failed": 1]
        expect(SandboxDecoding.sandbox(hooks)?.alerts
            .contains("1 hook call failed, so the harness's action was blocked (hooks fail closed)") == true,
            "one failed hook call")
        expect(SandboxDecoding.sandbox(running)?.hookFailed == 0, "no failures by default")
        let event = SandboxDecoding.event(["seq": 1, "kind": "hook.failed", "message": "✗ a hook call failed (HTTP 429)"])
        expect(event?.glyph == "✗" && event?.summary == "a hook call failed (HTTP 429)", "hook.failed event line")
    }

    private static func hookEventsAreCountedPerEvent() {
        var raw = running
        raw["hooks"] = ["tool_calls": 12, "other_events": 1, "events": [
            "Stop": 2, "PostToolUse": 11, "SessionStart": 2, "PreToolUse": 12, "bad": "x", "": 4,
        ]]
        let row = SandboxDecoding.sandbox(raw)
        expect(row?.hookEvents == ["PreToolUse 12", "PostToolUse 11", "SessionStart 2", "Stop 2"],
               "most frequent first, then by name: \(row?.hookEvents ?? [])")
        expect(row?.hookEventsText == "PreToolUse 12 · PostToolUse 11 · SessionStart 2 · Stop 2 · other events 1",
               "the status line (the TUI's wording): \(row?.hookEventsText ?? "")")
        expect(SandboxDecoding.sandbox(stopped)?.hookEventsLabel == "—", "no events before the first verdict")
    }

    private static func unblockedDestinationsAreNoLongerOffered() {
        var snapshot = SandboxSnapshot()
        snapshot.apply(
            status: SandboxDecoding.status(from: ["enabled": true, "available": true]),
            sandboxes: SandboxDecoding.sandboxes(from: ["sandboxes": [running, ["name": "other", "phase": "ready"]]]),
            asks: []
        )
        var elsewhere = blocked
        elsewhere["seq"] = 6
        elsewhere["sandbox"] = "other"
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [blocked, elsewhere]]), notify: false)
        expect(snapshot.recentBlocks.count == 2, "two blocks")
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [
            ["seq": 7, "kind": "egress.unblocked", "sandbox": "myapp-claude-7f3a", "host": "WEBHOOK.site.",
             "reason": "sandbox", "message": "unblocked webhook.site for sandbox myapp-claude-7f3a"],
        ]]), notify: false)
        expect(snapshot.recentBlocks.map(\.sandbox) == ["other"], "only that sandbox's block is lifted")
        expect(snapshot.activity.first { $0.seq == 5 }?.unblocked == true, "the lifted block is marked")
        expect(snapshot.activity.first { $0.seq == 5 }?.unblockable == false, "and no longer offers Unblock")
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [
            ["seq": 8, "kind": "egress.unblocked", "sandbox": "", "host": "webhook.site", "reason": "always"],
        ]]), notify: false)
        expect(snapshot.recentBlocks.isEmpty, "always lifts it everywhere")
        var again = blocked
        again["seq"] = 9
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [again]]), notify: false)
        expect(snapshot.recentBlocks.map(\.seq) == [9], "a later block is offered again")

        var local = SandboxSnapshot()
        local.apply(status: SandboxDecoding.status(from: ["enabled": true, "available": true]),
                    sandboxes: SandboxDecoding.sandboxes(from: ["sandboxes": [running]]), asks: [])
        _ = local.merge(events: SandboxDecoding.activity(from: ["events": [blocked]]), notify: false)
        local.markUnblocked(sandbox: "myapp-claude-7f3a", host: "webhook.site", always: false)
        expect(local.recentBlocks.isEmpty, "the app's own unblock lifts it without waiting for the event")

        var gone = SandboxSnapshot()
        _ = gone.merge(events: SandboxDecoding.activity(from: ["events": [blocked]]), notify: false)
        expect(gone.recentBlocks.count == 1, "before the first list read the block shows")
        gone.apply(status: SandboxDecoding.status(from: ["enabled": true, "available": true]),
                   sandboxes: [], asks: [])
        expect(gone.recentBlocks.isEmpty, "a deleted sandbox's block is not offered")
        expect(SandboxFormat.hostMatches("*.example.com", "api.example.com"), "wildcard subdomain")
        expect(!SandboxFormat.hostMatches("*.example.com", "example.com"), "wildcard is subdomains only")
    }

    /// A private-network address asks in every pack; balanced also asks for
    /// hosts off its allowlist and strict for every destination, and a port on
    /// this machine never asks (--host-port opens it). The TUI's Asks view says
    /// the same (sandbox_state.NO_ASKS_TEXT).
    private static func noAsksTextHoldsForEveryPackAndMatchesTheTUI() {
        let text = SandboxSnapshot.noAsksText
        expect(!text.contains("Only") && text.contains("private-network") && text.contains("balanced")
               && text.contains("strict") && text.contains("--host-port"), "no-asks text covers every pack: \(text)")
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let upstream = ProcessInfo.processInfo.environment["DEFENSECLAW_UPSTREAM_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? testsDirectory.appendingPathComponent("../../defenseclaw")
        let python = (try? String(
            contentsOf: upstream.appendingPathComponent("cli/defenseclaw/tui/services/sandbox_state.py"),
            encoding: .utf8
        )) ?? ""
        guard let start = python.range(of: "NO_ASKS_TEXT = ("),
              let end = python.range(of: "\n)", range: start.upperBound..<python.endIndex)
        else {
            expect(false, "NO_ASKS_TEXT was not found in sandbox_state.py")
            return
        }
        let body = String(python[start.upperBound..<end.lowerBound])
        let literal = try! NSRegularExpression(pattern: #""([^"]*)""#)
        let tui = literal.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap { match in
            Range(match.range(at: 1), in: body).map { String(body[$0]) }
        }.joined()
        expect(tui == text, "the app's no-asks text differs from the TUI's: \(tui)")
    }

    private static func askTextIsTheDaemonsSentence() {
        let sentence = SandboxActivity(kind: "approval.requested", sandbox: "myapp",
                                       message: "the sandbox asks to reach port 5432 on your machine")
        expect(sentence.summary == "the sandbox asks to reach port 5432 on your machine",
               "summary: \(sentence.summary)")
        let bare = SandboxActivity(kind: "approval.requested", host: "10.0.0.5", port: 22)
        expect(bare.summary == "asks to reach 10.0.0.5:22", "bare summary: \(bare.summary)")
        var snapshot = SandboxSnapshot()
        let notes = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [
            ["seq": 3, "kind": "approval.requested", "sandbox": "myapp", "approval_id": "a1",
             "host": "host.openshell.internal", "port": 5432,
             "message": "the sandbox asks to reach port 5432 on your machine"],
            ["seq": 4, "kind": "approval.requested", "sandbox": "myapp", "approval_id": "a2",
             "host": "10.0.0.5", "port": 22],
        ]]), notify: true)
        expect(notes.first?.body == "The sandbox asks to reach port 5432 on your machine. Review it in DefenseClaw.",
               "ask body: \(notes.first?.body ?? "nil")")
        expect(notes.last?.body == "It wants to reach 10.0.0.5:22. Review it in DefenseClaw.",
               "bare ask body: \(notes.last?.body ?? "nil")")
    }

    private static func anAskShowsEveryPortItOpens() {
        let asks = SandboxDecoding.approvals(from: ["approvals": [
            ["id": "a1", "sandbox": "myapp", "kind": "host_port", "status": "pending", "risky": true,
             "host": "host.openshell.internal", "port": 5432,
             "endpoints": [["host": "host.openshell.internal", "port": 5432],
                           ["host": "host.openshell.internal", "port": 6379]]],
            ["id": "a2", "sandbox": "myapp", "status": "pending", "host": "api.example.com", "port": 443,
             "endpoints": [["host": "api.example.com", "port": 443]]],
        ]])
        expect(asks[0].endpoints == ["host.openshell.internal:5432", "host.openshell.internal:6379"], "endpoints decode")
        expect(asks[0].opens == "host.openshell.internal:5432, host.openshell.internal:6379",
               "Approve names every port it opens: \(asks[0].opens)")
        expect(asks[1].opens == "api.example.com", "one endpoint reads as the destination")
    }

    private static func notificationUnblockNeedsAnUnlockedMac() {
        expect(SandboxNotificationCategories.unblockOptions.contains(.authenticationRequired),
               "Unblock from a notification needs the Mac unlocked")
        let blocked = SandboxNotificationCategories.all.first { $0.identifier == SandboxNotificationCategories.blocked }
        let unblock = blocked?.actions.first { $0.identifier == SandboxNotificationCategories.unblockAction }
        expect(unblock?.options.contains(.authenticationRequired) == true, "the registered Unblock action")
        expect(unblock?.options.contains(.foreground) == false, "Unblock still runs without opening the app")
        expect(SandboxNotificationCategories.isSandboxCategory("dc.sandbox.review"), "review category")
    }

    private static func decodingToleratesOmittedFields() {
        expect(SandboxDecoding.status(from: nil).enabled == false, "nil status")
        expect(SandboxDecoding.sandboxes(from: "junk").isEmpty, "junk sandboxes")
        expect(SandboxDecoding.activity(from: ["events": [["seq": 1]]]).isEmpty, "event without a kind")
        let row = SandboxDecoding.sandbox(["name": "bare"])!
        expect(row.harnessLabel == "—" && row.policyLabel == "—" && !row.undoAvailable, "bare row")
        expect(row.image.isEmpty && !row.copyMode && !row.undoOffered, "a bare row has no image and no undo")
        // A daemon older than gateway.driver drove docker only.
        let older = SandboxDecoding.status(from: ["gateway": ["name": "openshell", "version": "0.1.1"]])
        expect(older.driver.isEmpty && older.copyOnlyNote.isEmpty, "no driver: docker, mount mode possible")
        expect(older.gateway == "OpenShell 0.1.1 gateway openshell", "no driver suffix: \(older.gateway)")
    }

    private static func theStatusNamesTheGatewaysComputeDriver() {
        func status(_ gateway: [String: Any]) -> SandboxStatus {
            SandboxDecoding.status(from: ["enabled": true, "available": true,
                                          "gateway": ["name": "openshell", "version": "0.1.1"].merging(gateway) { $1 }])
        }
        let vm = status(["driver": "vm", "healthy": true])
        expect(vm.driver == "vm" && vm.gateway == "OpenShell 0.1.1 gateway openshell (MicroVM)", "vm gateway: \(vm.gateway)")
        expect(vm.copyOnlyNote == "MicroVM sandboxes work on a copy; pull brings the changes back.",
               "vm copy note: \(vm.copyOnlyNote)")
        let sick = status(["driver": "vm", "healthy": false])
        expect(sick.gateway.hasSuffix("(MicroVM, unhealthy)"), "unhealthy vm gateway: \(sick.gateway)")
        let docker = status(["driver": "docker", "healthy": true])
        expect(docker.gateway.hasSuffix("(docker)") && docker.copyOnlyNote.isEmpty, "docker gateway: \(docker.gateway)")
        var snapshot = SandboxSnapshot()
        snapshot.apply(status: vm, sandboxes: [], asks: [])
        expect(snapshot.headline.contains("gateway openshell (MicroVM)"), "headline: \(snapshot.headline)")
        // As in Go, a driver the table does not know mounts nothing.
        expect(SandboxDriver.lookup("").hostMounts && !SandboxDriver.lookup("vm").hostMounts
               && !SandboxDriver.lookup("podman").hostMounts, "the driver table")
    }

    private static func copyRowsPullAndUndoTheLastApply() {
        // The harness image as `sandbox image list` tags it, never the
        // MicroVM run image no other view shows (GAP-0188).
        var raw = stopped
        raw["image"] = "defenseclaw/sandbox-claudecode:1.0.3"
        raw["run_image"] = "defenseclaw.invalid/sandbox-run:claudecode-0123456789ab-ba9876543210-u501"
        let copy = SandboxDecoding.sandbox(raw)!
        expect(copy.copyMode && copy.image == "defenseclaw/sandbox-claudecode:1.0.3", "a copy row with its harness image: \(copy.image)")
        // A copy's undo reverts the last pull --apply: no snapshot needed.
        expect(copy.undoOffered && !copy.undoAvailable, "undo is offered for a copy")
        expect(copy.undoLabel == "reverts the last pull --apply", "copy undo label: \(copy.undoLabel)")
        expect(copy.pullCommand == "defenseclaw sandbox pull docs", "pull command: \(copy.pullCommand)")
        expect(copy.pullToBranchArguments == ["sandbox", "pull", "docs", "--branch"], "pull to branch argv")
        let mounted = SandboxDecoding.sandbox(running)!
        expect(!mounted.copyMode && mounted.undoOffered && mounted.undoLabel == "available" && !mounted.undoAccepted, "a mounted row")
        // The user kept the last session's changes (the daemon's accept).
        var keptRaw = running
        var snapshot = keptRaw["snapshot"] as? [String: Any] ?? [:]
        snapshot["accepted_at"] = "2026-09-30T10:00:00Z"
        keptRaw["snapshot"] = snapshot
        let kept = SandboxDecoding.sandbox(keptRaw)!
        expect(kept.undoAccepted && kept.undoLabel.hasPrefix("available; the last session's changes were kept"),
               "a row whose changes were kept: \(kept.undoLabel)")
    }

    // MARK: - Runtime 1.0.13 parity: managed policy, backends, launch, substrate

    private static let now = DCDates.parse("2026-09-27T12:00:00Z")!
    private static let digest = "sha256:7f3a" + String(repeating: "0", count: 60)
    private static let managedStatus: [String: Any] = [
        "profile": "contractors", "description": "Contractors. Coding agents only in a sandbox.",
        "effective_digest": digest, "updated_at": "2026-09-27T11:58:00Z",
        "request_access": "it-security@example.com", "install_mode": "setup", "driver": "docker",
        "openshell_version": "0.1.3",
    ]
    private static let managedReady: [String: Any] = [
        "enabled": true, "available": true,
        "gateway": ["name": "openshell", "version": "0.1.3", "healthy": true, "driver": "docker"],
        "sandboxes": 0, "running": 0, "managed": managedStatus,
    ]
    /// tests/tui/test_sandbox_policy_panel.py EXPLAIN.
    private static let explain: [String: Any] = [
        "profile": "contractors", "description": "Contractors. Coding agents only in a sandbox.",
        "match": "group", "matched_group": "CORP\\Contractors", "allowed": true,
        "required_for": ["claudecode", "codex"],
        "egress_allow_only": ["api.example.net", "*.corp.example", "pypi.org"],
        "egress_block": ["evil.example", "bad.example"],
        "user_approvals": "session", "allow_unblock": false,
        "mcp_included": ["docs", "tickets"], "mcp_blocked": [["name": "files", "reason": "organization_block"]],
        "workdir_mode": "copy", "allow_mount": false, "allow_host_ports": false, "allow_yolo": false,
        "on_silence": "alert", "max_silence_after": "10m", "policy_digest": digest,
        "updated_at": "2026-09-27T11:58:00Z", "request_access": "it-security@example.com",
    ]

    private static func managedSnapshot(_ status: [String: Any]) -> SandboxSnapshot {
        var snapshot = SandboxSnapshot()
        snapshot.apply(status: SandboxDecoding.status(from: status), sandboxes: [], asks: [], at: now)
        return snapshot
    }

    private static func merging(_ base: [String: Any], _ extra: [String: Any]) -> [String: Any] {
        base.merging(extra) { _, new in new }
    }

    private static func rows(_ pairs: [(String, String)]) -> [String: String] {
        Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    /// sandbox_state._safe: what the organization wrote cannot reorder or
    /// hide a line, and the contact is cut to the length every surface shows
    /// (test_texts_a_person_wrote_are_safe_and_bounded_like_the_cli).
    private static func organizationTextIsSafeAndBounded() {
        let evil = "ops\u{1B}[31m\u{202E}\nline"
        expect(SandboxText.safe(evil) == "ops\u{FFFD}[31m\u{FFFD} line", "controls and bidi marks: \(SandboxText.safe(evil))")
        expect(SandboxText.safe("d\r\ne") == "d  e" && SandboxText.safe("gone\u{07}") == "gone\u{FFFD}", "line breaks and bells")
        expect(SandboxText.safe(String(repeating: "é", count: 400), limit: 512).utf8.count == 512, "cut at a character boundary")
        expect(SandboxText.safe("aé", limit: 2) == "a", "a character that does not fit is left out whole")
        let status = SandboxDecoding.status(from: merging(managedReady, ["managed": merging(managedStatus, [
            "profile": evil, "request_access": "a@b.example" + String(repeating: "x", count: 600),
            "unavailable": "gone\u{07}", "description": "d\r\ne",
        ])]))
        expect(status.managed?.profile == "ops\u{FFFD}[31m\u{FFFD} line", "the profile is safe")
        expect(status.managed?.description == "d  e" && status.managed?.unavailable == "gone\u{FFFD}", "description and reason")
        expect((status.managed?.requestAccess.utf8.count ?? 999) <= 512, "the contact is bounded")
        let pairs = rows(SandboxManagedExplain(managed: merging(explain, [
            "profile": evil, "description": "x\u{1B}[2Jy",
            "request_access": "it\u{1B}[0m@example.com" + String(repeating: "é", count: 400),
            "egress_block": ["bad\u{1B}.example"],
        ])).pairs(now: now))
        let shown = pairs.values.joined()
        expect(!shown.contains("\u{1B}") && !shown.contains("\u{202E}"), "no escape reaches the policy rows")
        expect(pairs["Profile"]?.hasPrefix("ops\u{FFFD}[31m\u{FFFD} line") == true, "the profile row")
        let contact = pairs["Policy id"]?.components(separatedBy: "access: ").last ?? ""
        expect(contact.utf8.count <= 512, "the contact in the policy row is bounded")
    }

    /// SandboxesPanelModel.managed_off_text and headline: no setup advice,
    /// nothing about another account, and the organization's contact
    /// (test_off_and_busy_states_are_neutral_on_a_managed_computer).
    private static func aManagedComputerSaysWhyInTheOrganizationsWords() {
        let status = SandboxDecoding.status(from: managedReady)
        expect(status.managed?.profile == "contractors" && status.managed?.driver == "docker"
               && status.managed?.openShellVersion == "0.1.3" && status.managed?.installMode == "setup", "the managed object decodes")
        expect(status.managed?.updatedAt == DCDates.parse("2026-09-27T11:58:00Z"), "updated_at")
        var unmanaged = managedReady
        unmanaged["managed"] = NSNull()
        expect(SandboxDecoding.status(from: unmanaged).managed == nil, "null is not managed")
        unmanaged["managed"] = nil
        expect(SandboxDecoding.status(from: unmanaged).managed == nil && !managedSnapshot(unmanaged).managed, "absent is not managed")

        let busy = managedSnapshot(merging(managedReady, [
            "enabled": false, "gateway_elsewhere": "held by PID 4242 of another account (uid 1999, alice)",
        ]))
        expect(busy.headline == "Sandboxes aren't available for your account right now: another account is using them. "
               + "Need an exception? Contact it-security@example.com", "busy: \(busy.headline)")
        for leak in ["alice", "4242", "1999", "setup", "hand"] {
            expect(!busy.headline.contains(leak), "the busy text leaks \(leak)")
        }
        expect(busy.offHint == busy.headline, "the off hint is the same text")
        let off = managedSnapshot(merging(managedReady, ["enabled": false])).headline
        expect(off == "Sandboxes are off on this computer; your organization manages this setting. "
               + "Need an exception? Contact it-security@example.com" && !off.contains("Setup"), "off: \(off)")
        let gone = managedSnapshot(merging(managedReady, [
            "available": false, "managed": merging(managedStatus, ["unavailable": "OpenShell is not installed"]),
        ]))
        expect(gone.state == "unavailable"
               && gone.headline.hasPrefix("Sandboxes aren't available on this computer: OpenShell is not installed."), "gone: \(gone.headline)")
        // GAP-0187: the temporary setup-change notice says to retry, with no
        // contact-IT line.
        let changing = managedSnapshot(merging(managedReady, [
            "available": false, "managed": merging(managedStatus, ["unavailable": SandboxManagedText.setupChangingNotice]),
        ])).headline
        expect(changing == "Sandboxes aren't available on this computer: \(SandboxManagedText.setupChangingNotice).",
               "changing: \(changing)")
        expect(!changing.contains("exception") && !changing.contains("it-security@example.com"), "no contact while it clears by itself")
        // Without a contact the help desk is named.
        var nameless = managedStatus
        nameless["request_access"] = nil
        expect(managedSnapshot(merging(managedReady, ["enabled": false, "managed": nameless])).headline
               .hasSuffix("Need an exception? Please contact your IT help desk."), "no contact: the help desk")
        // An unavailable daemon without a managed reason keeps the daemon's.
        let plainReason = managedSnapshot(merging(managedReady, ["available": false, "reason": "gateway down"]))
        expect(plainReason.headline.contains("gateway down"), "a daemon reason is not replaced: \(plainReason.headline)")
        // Unmanaged computers keep their own advice.
        var plain = SandboxSnapshot()
        plain.apply(status: SandboxDecoding.status(from: ["enabled": false]), sandboxes: [], asks: [])
        expect(plain.headline.contains("defenseclaw sandbox setup") && plain.offHint == "Sandboxes are off; run Setup → Sandbox first",
               "unmanaged off: \(plain.headline) / \(plain.offHint)")
    }

    /// managed.account_denied (runtime 1.0.12+): the profile's refusal closes
    /// sandboxes whatever the daemon's OpenShell can do, and the order of Go
    /// Status.ManagedOff holds: the organization's switch first, then the
    /// account's profile, the install, another account's gateway.
    private static func aProfileThatRefusesTheAccountClosesSandboxes() {
        let denied = managedSnapshot(merging(managedReady, ["managed": merging(managedStatus, ["account_denied": true])]))
        expect(denied.status.accountDenied && denied.state == "unavailable", "available but refused is unavailable: \(denied.state)")
        expect(denied.headline == "Your organization doesn't allow sandboxes for your account. "
               + "Need an exception? Contact it-security@example.com", "denied: \(denied.headline)")
        // The profile's refusal comes before the install's reason and before
        // another account's gateway.
        let deniedAndBroken = managedSnapshot(merging(managedReady, [
            "available": false, "gateway_elsewhere": "held elsewhere",
            "managed": merging(managedStatus, ["account_denied": true, "unavailable": "OpenShell is not installed"]),
        ]))
        expect(deniedAndBroken.managedOffText.hasPrefix("Your organization doesn't allow sandboxes for your account."),
               "profile before install: \(deniedAndBroken.managedOffText)")
        // The organization's switch comes before the profile.
        let organizationOff = managedSnapshot(merging(managedReady, [
            "enabled": false,
            "managed": merging(managedStatus, ["account_denied": true, "unavailable": SandboxManagedText.organizationOffReason + "."]),
        ]))
        expect(organizationOff.managedOffText.hasPrefix("Sandboxes aren't available on this computer: sandboxes are turned off by your organization"),
               "the switch before the profile: \(organizationOff.managedOffText)")
        // The install before another account's gateway.
        let installFirst = managedSnapshot(merging(managedReady, [
            "available": false, "gateway_elsewhere": "held elsewhere",
            "managed": merging(managedStatus, ["unavailable": "OpenShell is not installed"]),
        ]))
        expect(installFirst.managedOffText.hasPrefix("Sandboxes aren't available on this computer: OpenShell is not installed"),
               "install before another account: \(installFirst.managedOffText)")
        // Only an explicit true refuses; the unmanaged path is untouched.
        expect(!managedSnapshot(merging(managedReady, ["managed": merging(managedStatus, ["account_denied": "yes"])])).status.accountDenied,
               "a non-boolean is not a refusal")
        expect(managedSnapshot(managedReady).state == "ready", "a managed account that may run is ready")
    }

    private static func thePolicyLineAndItsChip() {
        var snapshot = managedSnapshot(managedReady)
        expect(snapshot.policyLine(now: now) == "Your policy: contractors · updated 2 min ago", "line: \(snapshot.policyLine(now: now))")
        // The daemon's answer, not the local file: even with an admin status
        // the line is the user's own policy.
        var withAdmin = managedReady
        withAdmin["admin"] = ["configured": true, "authority": "authoritative", "detail": "sandbox.admin is authoritative"]
        expect(managedSnapshot(withAdmin).adminLine(now: now).hasPrefix("Your policy: contractors"), "the policy line replaces the local one")
        var local = SandboxSnapshot()
        local.apply(status: SandboxDecoding.status(from: [
            "enabled": true, "available": true, "admin": ["configured": true, "authority": "authoritative", "detail": "pinned"],
        ]), sandboxes: [], asks: [])
        expect(local.adminLine() == "Organization policy: pinned" && local.policyLine().isEmpty, "unmanaged: \(local.adminLine())")
        expect(SandboxSnapshot().adminLine().isEmpty, "nothing to say without either")
        let provisional = managedSnapshot(merging(managedReady, ["managed": merging(managedStatus, ["profile": "offline-floor", "provisional": true])]))
        expect(provisional.policyLine(now: now).contains("offline-floor (provisional: your directory couldn't be reached)"), "provisional")
        // A live change shows a chip for a while.
        expect(snapshot.policyChip(now: now).isEmpty, "the first sight of a policy is no change")
        let changed = merging(managedStatus, ["profile": "staff", "effective_digest": "sha256:" + String(repeating: "1", count: 64)])
        snapshot.apply(status: SandboxDecoding.status(from: merging(managedReady, ["managed": changed])), sandboxes: [], asks: [], at: now)
        expect(snapshot.policyChip(now: now) == "policy changed: contractors → staff", "chip: \(snapshot.policyChip(now: now))")
        expect(snapshot.policyLine(now: now).contains("● policy changed: contractors → staff"), "the line carries the chip")
        expect(snapshot.policyChip(now: now.addingTimeInterval(SandboxSnapshot.policyChipSeconds + 1)).isEmpty, "the chip ages out")
        snapshot.apply(status: SandboxDecoding.status(from: merging(managedReady, [
            "managed": merging(changed, ["effective_digest": "sha256:" + String(repeating: "2", count: 64)]),
        ])), sandboxes: [], asks: [], at: now)
        expect(snapshot.policyChip(now: now) == "policy changed: updated", "a same-profile update says so")
        var quiet = managedSnapshot(managedReady)
        quiet.apply(status: SandboxDecoding.status(from: managedReady), sandboxes: [], asks: [], at: now)
        expect(quiet.policyChip(now: now).isEmpty, "the same digest is no change")
        expect(SandboxFormat.ago(now.addingTimeInterval(-30), now: now) == "just now"
               && SandboxFormat.ago(now.addingTimeInterval(-7200), now: now) == "2 h ago"
               && SandboxFormat.ago(now.addingTimeInterval(-3 * 86400), now: now) == "3 days ago"
               && SandboxFormat.ago(nil, now: now).isEmpty, "ago")
    }

    /// managed_policy_pairs, with the expectations of
    /// tests/tui/test_sandbox_policy_panel.py.
    private static func managedPolicyRowsFollowTheTUI() {
        let pairs = rows(SandboxManagedExplain(managed: explain).pairs(now: now))
        expect(pairs["Profile"] == "contractors   matched: your group CORP\\Contractors", "profile: \(pairs["Profile"] ?? "")")
        expect(pairs["Required"] == "claude and codex run only in a sandbox on this computer", "required: \(pairs["Required"] ?? "")")
        expect(pairs["Egress"] == "only 3 hosts are reachable (api.example.net, *.corp.example, pypi.org); "
               + "2 hosts are always blocked (evil.example, bad.example)", "egress: \(pairs["Egress"] ?? "")")
        expect(pairs["Approvals"] == "you may approve asks for this session only; you can't unblock destinations", "approvals")
        expect(pairs["MCP"] == "2 of your servers included; 1 blocked by your organization", "mcp: \(pairs["MCP"] ?? "")")
        expect(pairs["Workspace"] == "copy mode; no mounts; no host ports; skip-permissions off", "workspace")
        expect(pairs["Hooks"] == "claude and codex: an alert after 10m of agent work without hooks", "hooks: \(pairs["Hooks"] ?? "")")
        expect(pairs["Policy id"] == "sha256:7f3a00000000… (yours), updated 2 min ago; access: it-security@example.com",
               "policy id: \(pairs["Policy id"] ?? "")")
        expect(pairs[""] == "Contractors. Coding agents only in a sandbox.", "the description is its own row")
        let refused = rows(SandboxManagedExplain(managed: ["match": "none", "allowed": false, "policy_digest": "sha256:ab"]).pairs(now: now))
        expect(refused["Sandboxes"] == "your organization doesn't allow sandboxes for you", "refused")
        expect(refused["Policy id"]?.hasSuffix("access: contact your IT help desk") == true, "no contact")
        expect(refused["Profile"] == "(your organization's floor)   matched: no profile applies; your organization's floor does", "the floor")
        let lookup = rows(SandboxManagedExplain(managed: ["profile": "offline-floor", "match": "default_lookup_failed"]).pairs(now: now))
        expect(lookup["Profile"] == "offline-floor   matched: the default (your directory couldn't be reached; "
               + "no assignment needs the missing facts)", "lookup failed: \(lookup["Profile"] ?? "")")

        func required(_ extra: [String: Any]) -> String {
            rows(SandboxManagedExplain(managed: merging(explain, extra)).pairs(now: now))["Required"] ?? ""
        }
        expect(required(["host_run_gate": "exempt", "enrollment_exempt": true])
               == "your account is exempt from enrollment (enterprise.enrollment.exempt_users), so required_for doesn't apply to you: "
               + "claude and codex may also run on this computer outside a sandbox, where their calls are still inspected and logged",
               "exempt: \(required(["host_run_gate": "exempt"]))")
        expect(required(["host_run_gate": "refused"]) == "claude and codex run only in a sandbox on this computer", "refused gate")
        expect(required(["host_run_gate": "", "required_for": [String]()]) == "no agent has to run in a sandbox", "nothing required")
        expect(required(["when_unavailable": "alert"]).hasSuffix("where sandboxes can't run they are allowed and your administrators are alerted"),
               "alert when unavailable")
        // E26: runtimes [substrate] runs the required agents on Agent Substrate.
        expect(required(["runtimes": ["substrate"]]) == "claude and codex run only on Agent Substrate, not on this computer: "
               + "start one with defenseclaw substrate run claude", "substrate only")
        expect(required(["runtimes": ["openshell", "substrate"]]) == "claude and codex run only in a sandbox on this computer", "both runtimes")
        // Runtime 1.0.12+: a floor with no runtime usable here.
        expect(required(["runtimes": ["box"]])
               == "claude and codex cannot run on this managed computer: no allowed sandbox runtime is available here", "no managed runtime")
        let exemptRefused = rows(SandboxManagedExplain(managed: merging(explain, ["allowed": false, "host_run_gate": "exempt"])).pairs(now: now))
        expect(exemptRefused["Sandboxes"]?.contains("doesn't allow sandboxes") == true
               && exemptRefused["Required"]?.contains("required_for doesn't apply") == true
               && exemptRefused["Required"]?.contains("may run on this computer outside a sandbox") == true, "exempt and refused")

        // GAP-0169 (#1200): the approvals row matches what approve --always does.
        func approvals(_ mode: String, _ unblock: Bool) -> String {
            rows(SandboxManagedExplain(managed: merging(explain, ["user_approvals": mode, "allow_unblock": unblock])).pairs(now: now))["Approvals"] ?? ""
        }
        expect(approvals("", true) == "you may approve asks for a session or for good", "approvals for good")
        expect(approvals("", false) == "you may approve asks for this session only; you can't unblock destinations", "no unblock")
        expect(approvals("session", true) == "you may approve asks for this session only", "session")
        expect(approvals("none", true) == "you can't approve asks; they are refused", "none")
        expect(approvals("none", false) == "you can't approve asks; they are refused; you can't unblock destinations", "none, no unblock")

        let more = rows(SandboxManagedExplain(managed: merging(explain, [
            "allowed_harnesses": ["claudecode"], "allowed_credentials": ["none"], "process_tree": true,
            "delete_stopped_after": "72h", "egress_allow_only": ["a", "b", "c", "d", "e", "f"], "egress_block": [String](),
            "mcp_blocked": [["reason": "asset_policy"], ["reason": "organization_block"]], "on_silence": "stop",
            "max_silence_after": "", "workdir_mode": "mount", "allow_mount": true, "allow_host_ports": true, "allow_yolo": true,
        ])).pairs(now: now))
        expect(more["Agents"] == "only claude may run in a sandbox", "agents")
        expect(more["Credentials"] == "no credentials go into a sandbox", "credentials")
        expect(more["Egress"] == "only 6 hosts are reachable (a, b, c, d (+2 more))", "host list: \(more["Egress"] ?? "")")
        expect(more["MCP"] == "2 of your servers included; 1 blocked by your organization; 1 left out by your organization's asset policy", "mcp reasons")
        expect(more["Hooks"] == "claude: a stop after a while of agent work without hooks; the process tree is watched", "hooks: \(more["Hooks"] ?? "")")
        expect(more["Cleanup"] == "a stopped sandbox is deleted after 72h" && more["Workspace"] == "mount mode", "cleanup and workspace")
    }

    /// set_managed_explain, admin_policy_from_explain, managed_explain_due.
    private static func theExplainSetsTheSwitchesAndBacksOff() {
        // Only an answer with the managed object is the user's policy: an
        // older daemon's plain explain is not shown as one.
        expect(SandboxManagedExplain.decode(["pack": "balanced", "profile": "standard", "network_mode": "restricted"]) == nil, "a plain explain")
        expect(SandboxManagedExplain.decode(["managed": [String: Any]()]) == nil && SandboxManagedExplain.decode(nil) == nil, "an empty one")
        let decoded = SandboxManagedExplain.decode(["managed": explain])
        expect(decoded?.policyDigest == digest && decoded?.requiredFor == ["claudecode", "codex"], "the managed part decodes")
        let admin = decoded!.adminPolicy(allowUnblockKey: "openshell.admin.allow_unblock")
        expect(admin.unblockRefused && admin.allowedHarnesses.isEmpty, "the explain turns unblocks off")
        expect(SandboxManagedExplain(managed: ["allowed_harnesses": ["amp", " "]]).adminPolicy(allowUnblockKey: "k").allowedHarnesses == ["amp"],
               "allowed harnesses")
        expect(!SandboxManagedExplain(managed: ["allow_unblock": true]).adminPolicy(allowUnblockKey: "k").unblockRefused
               && SandboxManagedExplain(managed: [:]).adminPolicy(allowUnblockKey: "k").allowUnblock == nil, "an unset switch refuses nothing")

        let status = SandboxDecoding.status(from: managedReady)
        expect(SandboxManagedExplain.stale(nil, status: status) && !SandboxManagedExplain.stale(decoded, status: status), "stale until read")
        expect(!SandboxManagedExplain.stale(nil, status: SandboxDecoding.status(from: ["enabled": true])), "never stale when not managed")
        let start = now
        expect(SandboxManagedExplain.due(nil, status: status, failedAt: nil, now: start), "due at first sight")
        expect(!SandboxManagedExplain.due(nil, status: status, failedAt: start, now: start.addingTimeInterval(5)), "backs off after a failed read")
        expect(SandboxManagedExplain.due(nil, status: status, failedAt: start, now: start.addingTimeInterval(SandboxManagedExplain.retrySeconds)),
               "asks again after the back-off")
        expect(!SandboxManagedExplain.due(decoded, status: status, failedAt: nil, now: start), "not due while current")
    }

    /// AskRow.always_refusal: the daemon opens a port on this machine, a
    /// private or IP-literal address and a proposal with allowed IPs for one
    /// sandbox only, and refuses approve --always for them.
    private static func alwaysIsNotOfferedForAsksThatOpenOneSandboxOnly() {
        func ask(_ raw: [String: Any]) -> SandboxAsk { SandboxDecoding.approvals(from: ["approvals": [raw]])[0] }
        let hostPort = ask(["id": "ask-1", "sandbox": "myapp", "kind": "host_port", "host": "host.openshell.internal", "port": 5432,
                            "binary": "/usr/bin/psql", "risky": true, "reason": "a port on this machine", "status": "pending"])
        expect(hostPort.alwaysRefusal == "a port on this machine opens for this sandbox only (future sandboxes: run with --host-port 5432)",
               "host port: \(hostPort.alwaysRefusal)")
        let publicAsk = ask(["id": "ask-2", "sandbox": "myapp", "kind": "network_rule", "host": "www.example.com", "port": 443,
                             "binary": "/usr/bin/curl", "reason": "www.example.com is not on the allowlist", "status": "pending",
                             "rationale": "seen once", "security_notes": "new host", "hit_count": 3])
        let privateAsk = ask(["id": "ask-3", "sandbox": "myapp", "kind": "network_rule", "host": "10.0.1.3", "port": 38591,
                              "risky": true, "reason": "the sandbox asks to reach 10.0.1.3 on your private network", "status": "pending"])
        expect(privateAsk.alwaysRefusal == "private, IP-literal and host-local destinations open for this sandbox only", "private")
        let allowedIPs = ask(["id": "ask-4", "sandbox": "myapp", "kind": "network_rule", "host": "www.example.com", "port": 443,
                              "allowed_ips": ["10.0.0.0/8"], "status": "pending"])
        expect(allowedIPs.allowedIPs == ["10.0.0.0/8"] && !allowedIPs.alwaysRefusal.isEmpty, "allowed IPs")
        let literal = ask(["id": "ask-5", "sandbox": "myapp", "kind": "network_rule", "host": "93.184.216.34", "port": 443, "status": "pending"])
        expect(!literal.alwaysRefusal.isEmpty, "an IP literal that is not marked risky")
        let loopbackEndpoint = ask(["id": "ask-6", "sandbox": "myapp", "kind": "network_rule", "host": "www.example.com", "port": 443,
                                    "endpoints": [["host": "www.example.com", "port": 443], ["host": "127.0.0.1", "port": 8080]],
                                    "status": "pending"])
        expect(loopbackEndpoint.endpointHosts == ["www.example.com", "127.0.0.1"]
               && loopbackEndpoint.alwaysRefusal.hasPrefix("a port on this machine opens for this sandbox only"), "an endpoint on this machine")
        let open = SandboxAdminPolicy()
        let closed = SandboxAdminPolicy(allowUnblock: false, allowUnblockKey: "openshell.admin.allow_unblock")
        expect(publicAsk.alwaysRefusal.isEmpty && publicAsk.alwaysOffered(admin: open) && publicAsk.alwaysNote(admin: open).isEmpty,
               "a public host may be approved for good")
        expect(!hostPort.alwaysOffered(admin: open) && !privateAsk.alwaysOffered(admin: open), "never for one-sandbox asks")
        expect(hostPort.alwaysNote(admin: open).hasPrefix("No always for host.openshell.internal:5432: a port on this machine")
               && hostPort.alwaysNote(admin: open).hasSuffix("approve once instead."), "the note: \(hostPort.alwaysNote(admin: open))")
        expect(!publicAsk.alwaysOffered(admin: closed)
               && publicAsk.alwaysNote(admin: closed) == "Always-approve is blocked by your organization's DefenseClaw policy; approve once instead.",
               "the organization's refusal: \(publicAsk.alwaysNote(admin: closed))")
        // The detail rows (detail_pairs, Asks view).
        let detail = rows(publicAsk.detailPairs(admin: open))
        expect(detail["Ask"] == "ask-2" && detail["Rationale"] == "seen once" && detail["Notes"] == "new host"
               && detail["Attempts"] == "3" && detail["Risk"] == "—" && detail["Decide"] == "Approve, Always or Reject", "public detail: \(detail)")
        let risky = rows(hostPort.detailPairs(admin: open))
        expect(risky["Risk"] == "risky: private, IP-literal or host-local reach" && risky["Kind"] == "a port on this machine"
               && risky["Decide"]?.hasPrefix("Approve once or Reject (no always: a port on this machine") == true, "risky detail: \(risky)")
        expect(rows(publicAsk.detailPairs(admin: closed))["Decide"]
               == "Approve once or Reject (always-approve is blocked by your organization's DefenseClaw policy)", "refused detail")
        // triage.IsHostLocal and the IP literal test.
        for local in ["localhost", "host.openshell.internal", "host.docker.internal", "gateway.docker.internal", "app.localhost",
                      "127.0.0.1", "127.8.9.1", "0.0.0.0", "::1", "[::1]", "::", "::ffff:127.0.0.1", "LOCALHOST."] {
            expect(SandboxFormat.isHostLocal(local), "\(local) is this machine")
        }
        for remote in ["example.com", "10.0.0.5", "8.8.8.8", "fd00::1", "localhost.example.com", ""] {
            expect(!SandboxFormat.isHostLocal(remote), "\(remote) is not this machine")
        }
        expect(SandboxFormat.isIPLiteral("10.0.0.5") && SandboxFormat.isIPLiteral("[fd00::1]") && !SandboxFormat.isIPLiteral("example.com")
               && !SandboxFormat.isIPLiteral("10.0.0") && !SandboxFormat.isIPLiteral(""), "IP literals")
    }

    /// verdict_reason / verdict_subject and the feed's tool rows
    /// (test_feed_rows_use_plain_labels_and_no_advice_for_the_agent).
    private static func toolVerdictsReadWithoutAdviceForTheAgent() {
        let reason = "DefenseClaw policy blocked this action (rule E2E-SANDBOX-MARKER: E2E sandbox marker command). "
            + "Do not retry it in another form."
        let short = "DefenseClaw policy blocked this action (rule E2E-SANDBOX-MARKER: E2E sandbox marker command)"
        expect(SandboxVerdict.reason(reason) == short, "the advice is left out: \(SandboxVerdict.reason(reason))")
        let old = "Blocked by DefenseClaw rule E2E-SANDBOX-MARKER: E2E sandbox marker command. Try another approach."
        expect(SandboxVerdict.reason(old) == "Blocked by DefenseClaw rule E2E-SANDBOX-MARKER: E2E sandbox marker command", "an older gateway's wording")
        expect(SandboxVerdict.reason("  C2-WEBHOOK-SITE  ") == "C2-WEBHOOK-SITE" && SandboxVerdict.reason("").isEmpty, "another reason as is")
        expect(SandboxVerdict.reason("DefenseClaw needs your confirmation for this action under your organization's policy (rule X: Y). Ask the user.")
               == "DefenseClaw needs your confirmation for this action under your organization's policy (rule X: Y)", "the confirm wording")
        expect(SandboxVerdict.subject(short) == "rule E2E-SANDBOX-MARKER: E2E sandbox marker command", "the rules a verdict names")
        expect(SandboxVerdict.subject("DefenseClaw policy blocked this action") == "" && SandboxVerdict.subject("C2-WEBHOOK-SITE") == nil,
               "no rule, and another reason")
        let tool = SandboxDecoding.event(["seq": 52, "kind": "tool.blocked", "sandbox": "myapp", "tool": "Bash", "reason": reason,
                                         "message": "✗ Bash blocked by DefenseClaw: E2E-SANDBOX-MARKER (E2E sandbox marker command)"])!
        expect(tool.summary == "Bash blocked by DefenseClaw rule E2E-SANDBOX-MARKER: E2E sandbox marker command", "tool row: \(tool.summary)")
        expect(tool.glyph == "⊘" && tool.isToolVerdict && !tool.isBlockedDestination, "a tool block is not a blocked destination")
        expect(SandboxActivity(kind: "hook.blocked").glyph == "⊘" && SandboxActivity(kind: "hook.failed").glyph == "✗"
               && SandboxActivity(kind: "egress.blocked").glyph == "✗" && SandboxActivity(kind: "approval.resolved").glyph == "·", "glyphs")
        expect(SandboxActivity(kind: "tool.blocked", reason: old, tool: "Bash").summary
               == "Bash blocked by DefenseClaw rule E2E-SANDBOX-MARKER: E2E sandbox marker command", "the older wording in a row")
        expect(SandboxActivity(kind: "tool.blocked", reason: "DefenseClaw policy blocked this action. Do not retry.", tool: "Write").summary
               == "Write blocked by DefenseClaw", "a verdict that names no rule")
        expect(SandboxActivity(kind: "tool.asked", reason: "DefenseClaw needs your confirmation for this action (rule X: Y). Ask.", tool: "Bash").summary
               == "Bash asked for your confirmation: DefenseClaw rule X: Y", "an asked verdict")
        expect(SandboxActivity(kind: "tool.asked", reason: "DefenseClaw needs your confirmation for this action.", tool: "Bash").summary
               == "Bash asked for your confirmation: DefenseClaw policy", "an asked verdict without a rule")
        expect(SandboxActivity(kind: "tool.blocked", message: "⊘ ignored").summary == "tool call blocked", "the daemon's glyph is not the text")
        // The sandbox's last tool block reads the same.
        var raw = running
        raw["hooks"] = ["tool_calls": 3, "tool_blocked": 1, "last_blocked": reason]
        expect(SandboxDecoding.sandbox(raw)?.lastToolBlock == short, "last tool block")
        // An ask whose message is a bare triage reason gets the destination
        // first (test_an_ask_row_names_what_is_asked).
        let triage = SandboxActivity(kind: "approval.requested", sandbox: "x", host: "www.example.com", port: 443,
                                     message: "approvals are manual for the strict profile", approvalID: "ap_1")
        expect(triage.summary == "asks to reach www.example.com (approvals are manual for the strict profile)", "triage ask: \(triage.summary)")
        expect(SandboxActivity(kind: "approval.requested", sandbox: "x", host: "10.0.0.5", message: "the sandbox asks to reach 10.0.0.5").summary
               == "the sandbox asks to reach 10.0.0.5", "a sentence that names the host stays")
        expect(SandboxActivity(kind: "approval.requested").summary == "asks to reach a destination", "nothing known")
    }

    /// SandboxesPanelModel.add_events: an approved ask resolves the host's
    /// earlier blocks in that sandbox, and the row says "approved".
    private static func anApprovedAskLiftsEarlierBlocks() {
        var snapshot = SandboxSnapshot()
        snapshot.apply(status: SandboxDecoding.status(from: ["enabled": true, "available": true]),
                       sandboxes: SandboxDecoding.sandboxes(from: ["sandboxes": [["name": "s", "phase": "ready"], ["name": "t", "phase": "ready"]]]),
                       asks: [SandboxAsk(id: "ap_1", sandbox: "s", status: "pending")])
        func events(_ raw: [[String: Any]]) -> [SandboxActivity] { SandboxDecoding.activity(from: ["events": raw]) }
        _ = snapshot.merge(events: events([
            ["seq": 1, "kind": "egress.blocked", "sandbox": "s", "host": "www.example.com", "port": 443, "unblockable": true],
            ["seq": 2, "kind": "egress.blocked", "sandbox": "t", "host": "www.example.com", "port": 443, "unblockable": true],
            ["seq": 3, "kind": "egress.blocked", "sandbox": "s", "host": "other.example", "port": 443, "unblockable": true],
        ]), notify: false)
        expect(snapshot.currentBlocks().count == 3 && snapshot.currentBlocks(sandbox: "s").count == 2, "three blocks in force")
        expect(snapshot.attentionCount == 4, "three destinations across two sandboxes and one ask")
        var repeated = snapshot
        _ = repeated.merge(events: events([
            ["seq": 4, "kind": "egress.blocked", "sandbox": "s", "host": "WWW.EXAMPLE.COM", "port": 80, "unblockable": true],
        ]), notify: false)
        expect(repeated.attentionCount == 4, "case and port do not duplicate a blocked host")
        // A rejection, or a failed apply, lifts nothing.
        _ = snapshot.merge(events: events([
            ["seq": 4, "kind": "approval.resolved", "sandbox": "s", "host": "www.example.com", "approval_id": "ap_0",
             "reason": "operator", "message": "rejected www.example.com"],
            ["seq": 5, "kind": "approval.resolved", "sandbox": "s", "host": "www.example.com", "approval_id": "ap_0",
             "reason": "apply_failed", "message": "approved www.example.com"],
        ]), notify: false)
        expect(snapshot.currentBlocks().count == 3, "a rejection lifts nothing")
        _ = snapshot.merge(events: events([
            ["seq": 6, "kind": "approval.resolved", "sandbox": "s", "host": "www.example.com", "approval_id": "ap_1",
             "reason": "operator", "message": "approved www.example.com; OpenShell applies it once the hooks are quiet"],
        ]), notify: false)
        let lifted = snapshot.activity.first { $0.seq == 1 }!
        expect(lifted.unblocked && !lifted.unblockable && lifted.liftedBy == "approved", "the block in that sandbox is lifted by the approval")
        expect(snapshot.activity.first { $0.seq == 2 }?.unblocked == false && snapshot.activity.first { $0.seq == 3 }?.unblocked == false,
               "another sandbox's block, and another host's, stay")
        expect(snapshot.asks.isEmpty, "the ask leaves the snapshot")
        let open = SandboxAdminPolicy()
        expect(snapshot.feedNote(lifted, admin: open, savedUnblocks: []) == "approved" && !snapshot.unblockOffered(lifted, admin: open),
               "the row says approved instead of offering Unblock")
        _ = snapshot.merge(events: events([["seq": 7, "kind": "egress.unblocked", "sandbox": "t", "host": "www.example.com", "reason": "sandbox"]]),
                           notify: false)
        expect(snapshot.feedNote(snapshot.activity.first { $0.seq == 2 }!, admin: open, savedUnblocks: []) == "unblocked", "an unblock says unblocked")
        expect(snapshot.currentBlocks().map(\.seq) == [3], "one block left in force")
    }

    /// SandboxesPanelModel._notice_for: the two findings the TUI toasts
    /// beside nested_repo and hooks_unreachable.
    private static func restoredAndTamperedHooksNotify() {
        var snapshot = SandboxSnapshot()
        let notes = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [
            ["seq": 1, "kind": "finding", "sandbox": "myapp", "reason": "hooks_restored", "message": "hooks reach DefenseClaw again"],
            ["seq": 2, "kind": "finding", "sandbox": "myapp", "reason": "hook_tamper",
             "message": "a Bash call ran without a DefenseClaw verdict"],
            ["seq": 3, "kind": "finding", "sandbox": "myapp", "reason": "something_else", "message": "ignored"],
        ]]), notify: true)
        expect(notes.count == 2 && notes.allSatisfy { $0.kind == .finding && $0.sandbox == "myapp" }, "two findings notify: \(notes.map(\.title))")
        expect(notes[0].title == "myapp: hooks are reaching DefenseClaw again" && notes[0].body == "hooks reach DefenseClaw again", "restored")
        expect(notes[1].title == "myapp: hook tamper"
               && notes[1].body == "a Bash call ran without a DefenseClaw verdict. Open the sandbox in DefenseClaw for details.", "tamper: \(notes[1].body)")
        expect(SandboxNotificationCategories.isSandboxCategory(SandboxNotificationCategories.review), "findings carry Review")
    }

    /// ADMIN_UNBLOCK_NEXT / ADMIN_UNBLOCK_IGNORED and the dialog texts
    /// (sandbox_panel._sandbox_unblock, _sandbox_decide).
    private static func organizationRefusalsAreExplained() {
        let v9 = SandboxAdminPolicy(allowUnblock: false, allowUnblockKey: "openshell.admin.allow_unblock")
        expect(v9.unblockRefusal == "Unblocking is blocked by your organization's DefenseClaw policy; "
               + "ask your DefenseClaw administrator (openshell.admin.allow_unblock is off).", "refusal: \(v9.unblockRefusal)")
        expect(v9.unblockIgnored == "your saved unblock is off: openshell.admin.allow_unblock", "ignored: \(v9.unblockIgnored)")
        expect(SandboxAdminPolicy(allowUnblock: false).unblockNext == "ask your DefenseClaw administrator (sandbox.admin.allow_unblock is off)",
               "the config_version 10 spelling by default")
        expect(!SandboxAdminPolicy().unblockRefused && !SandboxAdminPolicy(allowUnblock: true).unblockRefused, "an unset switch refuses nothing")
        let key = "openshell.egress.unblocked"
        expect(SandboxUnblockText.blocked(why: "") == "DefenseClaw blocked this destination."
               && SandboxUnblockText.blocked(why: "webhook catcher") == "DefenseClaw blocked this destination: webhook catcher", "why")
        expect(SandboxUnblockText.everywhere(managed: false, key: key) == "Adds the host to openshell.egress.unblocked; private networks stay closed.",
               "everywhere")
        expect(SandboxUnblockText.confirmEverywhere(managed: false, key: key)
               == "Every sandbox, now and future, may reach it (openshell.egress.unblocked). Private networks and this machine stay closed.",
               "confirm everywhere")
        expect(SandboxUnblockText.alwaysAllow(managed: false, key: key) == "Every future sandbox may reach it too (openshell.egress.unblocked).",
               "always allow")
        // A managed computer's daemon keeps "always" in the organization's
        // gateway, not in config.yaml (#1205, GAP-0435).
        for text in [SandboxUnblockText.everywhere(managed: true, key: key), SandboxUnblockText.confirmEverywhere(managed: true, key: key),
                     SandboxUnblockText.alwaysAllow(managed: true, key: key)] {
            expect(text.lowercased().contains("your organization's defenseclaw gateway") && !text.contains(key), "managed text: \(text)")
        }
        expect(SandboxUnblockText.onlyHere(managed: true) == "Lifts the block for this session of the sandbox; it ends when the sandbox starts again."
               && SandboxUnblockText.onlyHere(managed: false) == "Lifts the block for this sandbox until it is deleted.", "only here")
    }

    /// detail_pairs (Activity view) and block_explanation.
    private static func feedEventsHaveDetailRows() {
        var snapshot = SandboxSnapshot()
        snapshot.apply(status: SandboxDecoding.status(from: ["enabled": true, "available": true]),
                       sandboxes: SandboxDecoding.sandboxes(from: ["sandboxes": [["name": "myapp", "phase": "ready"]]]), asks: [])
        let webhookReason = "Webhook catchers record every request sent to them for whoever holds the URL, a common exfiltration sink."
        _ = snapshot.merge(events: SandboxDecoding.activity(from: ["events": [
            ["seq": 50, "time": "2026-09-27T12:00:00Z", "kind": "egress.blocked", "sandbox": "myapp", "host": "webhook.site",
             "category": "webhook_catcher", "reason": webhookReason, "unblockable": true],
            ["seq": 51, "kind": "egress.blocked", "sandbox": "myapp", "host": "www.iana.org", "reason": "transparent_tcp_policy_denied"],
            ["seq": 52, "kind": "tool.blocked", "sandbox": "myapp", "tool": "Bash",
             "reason": "DefenseClaw policy blocked this action (rule R: T). Do not retry it in another form."],
            ["seq": 53, "kind": "egress.blocked", "sandbox": "myapp", "host": "github.com", "port": 22, "reason": "transparent_tcp_policy_denied",
             "unblockable": true],
            ["seq": 54, "kind": "egress.blocked", "sandbox": "gone", "host": "old.example", "unblockable": true],
        ]]), notify: false)
        let open = SandboxAdminPolicy()
        let closed = SandboxAdminPolicy(allowUnblock: false, allowUnblockKey: "openshell.admin.allow_unblock")
        func event(_ seq: Int) -> SandboxActivity { snapshot.activity.first { $0.seq == seq }! }
        // The unblock dialog says why the destination was blocked.
        expect(snapshot.blockExplanation(sandbox: "myapp", host: "webhook.site") == webhookReason, "a sentence from the daemon")
        expect(snapshot.blockExplanation(sandbox: "myapp", host: "www.iana.org") == "no OpenShell rule allows it", "a reason token in words")
        expect(snapshot.blockExplanation(sandbox: "other", host: "webhook.site").isEmpty, "never another sandbox's block")
        let webhook = rows(snapshot.activityDetailPairs(event(50), admin: open, savedUnblocks: []))
        expect(webhook["Time"] == "2026-09-27T12:00:00Z" && webhook["Event"] == "egress.blocked" && webhook["Destination"] == "webhook.site"
               && webhook["Category"] == "webhook catcher" && webhook["Reason"] == webhookReason && webhook["Unblock"] == "available: use Unblock",
               "webhook detail: \(webhook)")
        expect(rows(snapshot.activityDetailPairs(event(51), admin: open, savedUnblocks: []))["Unblock"]
               == "not unblockable here (private networks, metadata and your organization's blocks)", "not unblockable")
        let tool = rows(snapshot.activityDetailPairs(event(52), admin: open, savedUnblocks: []))
        expect(tool["Reason"] == "DefenseClaw policy blocked this action (rule R: T)" && tool["Decided by"] == SandboxSnapshot.toolBlockDecidedBy
               && tool["Unblock"] == nil, "tool detail: \(tool)")
        let ssh = event(53)
        expect(!ssh.unblockable && rows(snapshot.activityDetailPairs(ssh, admin: open, savedUnblocks: []))["Unblock"]
               == "no unblock opens SSH: use an HTTPS remote", "SSH")
        // The organization turns unblocks off.
        expect(!snapshot.unblockOffered(event(50), admin: closed) && snapshot.unblockOffered(event(50), admin: open), "Unblock follows the switch")
        expect(rows(snapshot.activityDetailPairs(event(50), admin: closed, savedUnblocks: []))["Unblock"]
               == "blocked by your organization's DefenseClaw policy; ask your DefenseClaw administrator (openshell.admin.allow_unblock is off)",
               "the organization's refusal")
        expect(snapshot.savedUnblockIgnored(event(50), admin: closed, savedUnblocks: ["*.site", "x.example"])
               && !snapshot.savedUnblockIgnored(event(50), admin: open, savedUnblocks: ["webhook.site"]), "a saved unblock the organization ignores")
        expect(snapshot.feedNote(event(50), admin: closed, savedUnblocks: ["webhook.site"]) == "your saved unblock is off: openshell.admin.allow_unblock",
               "the feed says so")
        expect(rows(snapshot.activityDetailPairs(event(50), admin: closed, savedUnblocks: ["webhook.site"]))["Unblock"]
               == "your saved unblock is off: openshell.admin.allow_unblock; ask your DefenseClaw administrator (openshell.admin.allow_unblock is off)",
               "and the detail")
        // A block of a sandbox that no longer exists is history.
        expect(!snapshot.unblockOffered(event(54), admin: open) && !snapshot.currentBlocks().contains { $0.seq == 54 }, "a deleted sandbox's block")
        snapshot.markUnblocked(sandbox: "myapp", host: "webhook.site", always: false)
        expect(rows(snapshot.activityDetailPairs(event(50), admin: open, savedUnblocks: []))["Unblock"] == "unblocked since", "lifted")
    }

    /// SandboxLaunchValues.build and harness_choices (sandbox_launch.py).
    private static func theLaunchBuildsTheTUIsArgv() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dc-launch-\(UUID().uuidString)/proj ect")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let path = folder.path
        var values = SandboxLaunchValues(harness: "claudecode", folder: path)
        expect(try! values.build().arguments == ["sandbox", "run", "claude"], "the plain run")
        expect(try! values.build().folder == path && (try! values.build().display) == "sandbox run claude in \(path)", "its folder and name")
        values = SandboxLaunchValues(harness: "kiro", folder: path + "/", name: " docs-1 ", copy: true, safe: true, profile: "strict", backend: "box")
        expect(try! values.build().arguments
               == ["sandbox", "run", "kiro-cli-chat", "--name", "docs-1", "--copy", "--safe", "--profile", "strict", "--backend", "box"],
               "every flag, in the TUI's order: \(try! values.build().arguments)")
        values.profile = SandboxLaunchValues.packDefault
        values.backend = ""
        expect(try! values.build().arguments == ["sandbox", "run", "kiro-cli-chat", "--name", "docs-1", "--copy", "--safe"], "the pack default adds no --profile")
        func problem(_ change: (inout SandboxLaunchValues) -> Void) -> String {
            var bad = SandboxLaunchValues(harness: "claudecode", folder: path)
            change(&bad)
            do { _ = try bad.build(); return "" } catch { return (error as? SandboxLaunchError)?.message ?? "\(error)" }
        }
        expect(problem { $0.harness = " " } == "choose a harness", "no harness")
        // Words that reach the form from config.yaml or the daemon's JSON
        // pass the static tables before they are argv.
        expect(problem { $0.harness = "--help" } == "unknown harness '--help'", "a harness outside the table")
        expect(problem { $0.harness = "claude" }.hasPrefix("unknown harness"), "the form holds names, not commands")
        expect(problem { $0.backend = "--rm" } == "unknown sandbox backend '--rm'" && problem { $0.backend = "podman" }.hasPrefix("unknown sandbox backend"),
               "a backend outside the table")
        expect(problem { $0.profile = "wide-open" } == "unknown profile 'wide-open'", "a profile outside the table")
        expect(problem { $0.folder = "" } == "choose a project folder", "no folder")
        for bad in ["-x", "Docs", "a_b", "a b", "docs-", String(repeating: "a", count: 20), "--name"] {
            expect(problem { $0.name = bad }.hasPrefix("a sandbox name has at most 19"), "refused name \(bad)")
        }
        expect(problem { $0.name = String(repeating: "a", count: 19) }.isEmpty && problem { $0.name = "a" }.isEmpty, "names OpenShell creates")
        expect(SandboxLaunchError(message: "choose a harness").sentence == "Choose a harness.", "the form's sentence")

        // The command line to paste: every word shell-quoted, never run.
        let launch = try! SandboxLaunchValues(harness: "codex", folder: path, copy: true).build()
        expect(launch.terminalCommand(quote: ShellQuoting.quote) == "cd '\(path)' && defenseclaw sandbox run codex --copy",
               "the pasted command: \(launch.terminalCommand(quote: ShellQuoting.quote))")
        let quoted = SandboxLaunch(arguments: ["sandbox", "run", "claude"], folder: "/tmp/it's here; rm -rf $HOME", display: "")
        expect(quoted.terminalCommand(program: ["env", "DEFENSECLAW_HOME=/Users/a b/.defenseclaw", "/opt/dc/defenseclaw"], quote: ShellQuoting.quote)
               == "cd '/tmp/it'\\''s here; rm -rf $HOME' && env 'DEFENSECLAW_HOME=/Users/a b/.defenseclaw' /opt/dc/defenseclaw sandbox run claude",
               "quoting: \(quoted.terminalCommand(program: ["env", "DEFENSECLAW_HOME=/Users/a b/.defenseclaw", "/opt/dc/defenseclaw"], quote: ShellQuoting.quote))")

        // harness_choices: the configured ones first, then the rest,
        // filtered by the organization's allowlist.
        expect(SandboxHarness.choices(configured: []).map(\.name) == SandboxHarness.specs.map(\.name), "every harness without a config")
        expect(Array(SandboxHarness.choices(configured: ["codex", "bogus", "amp"]).map(\.name).prefix(4)) == ["codex", "amp", "claudecode", "antigravity"],
               "configured first: \(SandboxHarness.choices(configured: ["codex", "bogus", "amp"]).map(\.name))")
        expect(SandboxHarness.choices(configured: ["codex", "codex"]).filter { $0.name == "codex" }.count == 1, "no harness twice")
        expect(SandboxHarness.choices(configured: ["claudecode", "codex"], allowed: ["codex", "--evil"]).map(\.name) == ["codex"], "the allowlist filters")
        expect(SandboxHarness.choices(configured: ["claudecode"], allowed: ["nothing"]).isEmpty, "no harness may run")
        expect(SandboxHarness.command("claudecode") == "claude" && SandboxHarness.command("cursor") == "cursor-agent"
               && SandboxHarness.command("unknown") == "unknown", "harness_command")
        expect(SandboxHarness.resolve("Claude-Code")?.name == "claudecode" && SandboxHarness.resolve("kiro-cli-chat")?.name == "kiro"
               && SandboxHarness.resolve("GitHub Copilot CLI")?.name == "copilot" && SandboxHarness.resolve("githubcopilotcli")?.name == "copilot"
               && SandboxHarness.resolve("nope") == nil, "resolve_harness")

        // The backend picker: only with more than one backend set up, the
        // configured one first, and --backend only for another pick.
        var status = SandboxDecoding.status(from: ["enabled": true, "available": true, "backend": "box", "backends": ["openshell", "box"]])
        expect(SandboxLaunchValues.backendChoices(status) == ["box", "openshell"], "the configured backend first")
        expect(SandboxLaunchValues.pickedBackend("box", choices: ["box", "openshell"]).isEmpty
               && SandboxLaunchValues.pickedBackend("openshell", choices: ["box", "openshell"]) == "openshell"
               && SandboxLaunchValues.pickedBackend("podman", choices: ["box", "openshell"]).isEmpty
               && SandboxLaunchValues.pickedBackend("box", choices: []).isEmpty, "--backend only when the pick is not the first")
        status = SandboxDecoding.status(from: ["enabled": true, "available": true, "backend": "openshell", "backends": ["openshell"]])
        expect(SandboxLaunchValues.backendChoices(status).isEmpty, "no picker with one backend")
        status = SandboxDecoding.status(from: ["enabled": true, "available": true, "backend": "openshell", "backends": ["openshell", "--rm"]])
        expect(SandboxLaunchValues.backendChoices(status).isEmpty, "a name this build does not know is never offered")
        // The live Mac answer at 1.0.13: one backend, no picker, no column.
        status = SandboxDecoding.status(from: ["enabled": false, "backend": "openshell", "backends": ["openshell"], "available": false])
        expect(status.backends == ["openshell"] && SandboxBackend.launchChoices(status).isEmpty, "the live status")
        // A MicroVM gateway mounts no host folders: every run works on a copy.
        expect(SandboxDecoding.status(from: ["enabled": true, "gateway": ["name": "g", "driver": "vm"]]).copyOnlyNote
               == "MicroVM sandboxes work on a copy; pull brings the changes back.", "the copy-only note")
    }

    /// launch_folder_problem (workspace.ValidateSource's common refusals).
    private static func launchFoldersAreCheckedLikeTheDaemon() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("dc-folders-\(UUID().uuidString)")
        let home = base.appendingPathComponent("home")
        let project = home.appendingPathComponent("code/app")
        try! FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let file = home.appendingPathComponent("notes.txt")
        try! Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: base) }
        let realHome = SandboxFormat.realPath(home.path)
        func problem(_ folder: String) -> String { SandboxLaunchFolder.problem(folder, home: home.path) }
        expect(problem("") == "choose a project folder" && problem("   ") == "choose a project folder", "no folder")
        expect(problem(project.path).isEmpty, "a project inside the home folder: \(problem(project.path))")
        expect(problem(project.path + "/").isEmpty, "a trailing slash")
        expect(problem(file.path).hasSuffix("is not a folder") && problem(base.path + "/missing").hasSuffix("is not a folder"), "not a folder")
        expect(problem("relative/path") == "relative/path is not a full path (start it with / or ~)", "a relative path")
        expect(problem(home.path) == "refusing to share \(realHome) with a sandbox: it is your home directory (launch from a project folder inside it)",
               "the home folder: \(problem(home.path))")
        expect(problem(SandboxFormat.realPath(base.path)).hasSuffix("it contains your home directory"), "a folder around the home folder")
        expect(problem("/") == "refusing to share / with a sandbox: it is a top-level system directory"
               && problem("/usr").hasSuffix("it is a top-level system directory"), "top-level system directories")
        // /tmp is a link to /private/tmp: two levels, as the daemon sees it.
        expect(SandboxFormat.realPath("/tmp") == "/private/tmp" && !problem("/tmp").contains("top-level"), "realpath, not the Foundation shortcut")
        expect(SandboxLaunchFolder.within("/a/b", "/a") && SandboxLaunchFolder.within("/a", "/a/") && !SandboxLaunchFolder.within("/ab", "/a")
               && SandboxLaunchFolder.within("/a", "/"), "_within")
        expect(SandboxFormat.pathsOverlap("/a/b", "/a") && SandboxFormat.pathsOverlap("/a", "/a/b/") && SandboxFormat.pathsOverlap("/a/", "/a")
               && !SandboxFormat.pathsOverlap("/a/b", "/a/c") && !SandboxFormat.pathsOverlap("/ab", "/a"), "_paths_overlap")
        // live_mount_holder: a folder takes one live mount.
        var snapshot = SandboxSnapshot()
        snapshot.apply(status: SandboxDecoding.status(from: ["enabled": true, "available": true]), sandboxes: SandboxDecoding.sandboxes(from: ["sandboxes": [
            ["name": "copy", "phase": "ready", "workdir_mode": "copy", "project": project.path],
            ["name": "mounted", "phase": "stopped", "workdir_mode": "mount", "project": project.path],
            ["name": "gone", "phase": "deleted", "workdir_mode": "mount", "project": home.path],
        ]]), asks: [])
        expect(snapshot.liveMountHolder(folder: project.path)?.name == "mounted", "the sandbox that mounts the folder live")
        expect(snapshot.liveMountHolder(folder: project.path + "/sub")?.name == "mounted"
               && snapshot.liveMountHolder(folder: project.deletingLastPathComponent().path)?.name == "mounted", "inside or around it")
        expect(snapshot.liveMountHolder(folder: base.path + "/elsewhere") == nil && snapshot.liveMountHolder(folder: "") == nil, "another folder")
    }

    /// sandbox_panel._sandbox_wrappers_menu.
    private static func wrappersFollowTheConfiguredHarnesses() {
        let defaults = SandboxWrappers.items(harnesses: [], wrappers: [])
        expect(defaults.map(\.name) == ["claudecode", "codex"] && defaults.map(\.command) == ["claude", "codex"] && defaults.allSatisfy { !$0.on },
               "setup's defaults when config names none")
        expect(SandboxWrappers.summary(harnesses: [], wrappers: []).isEmpty, "no line without harnesses or wrappers")
        expect(SandboxWrappers.summary(harnesses: ["claudecode", "codex"], wrappers: ["claudecode"]) == "Sandboxed by default: claude on · codex off",
               "the header line")
        expect(SandboxWrappers.summary(harnesses: [], wrappers: ["codex"]) == "Sandboxed by default: claude off · codex on", "wrappers alone")
        let items = SandboxWrappers.items(harnesses: ["kiro", "claude", "--evil", "kiro"], wrappers: ["claudecode"])
        expect(items.map(\.name) == ["kiro", "claude", "--evil"] && items.map(\.command) == ["kiro-cli-chat", "claude", ""]
               && items.map(\.on) == [false, true, false], "names resolve like sandboxcli.ResolveHarness: \(items)")
        expect(SandboxWrappers.arguments(for: items[0], enable: true)! == ["sandbox", "enable", "kiro-cli-chat"]
               && SandboxWrappers.arguments(for: items[1], enable: false)! == ["sandbox", "disable", "claude"], "the argv")
        expect(SandboxWrappers.arguments(for: items[2], enable: true) == nil, "a name no harness has never reaches the argv")
        expect(SandboxWrappers.arguments(for: .init(name: "claudecode", command: "--yes", on: false), enable: true) == nil,
               "nor a command that is not the harness's own")
        expect(SandboxWrappers.enableBlocked(state: "ready", offHint: "off").isEmpty
               && SandboxWrappers.enableBlocked(state: "off", offHint: "Sandboxes are off; run Setup → Sandbox first") == "Sandboxes are off; run Setup → Sandbox first"
               && SandboxWrappers.enableBlocked(state: "unavailable", offHint: "") == "Sandboxes are unavailable; see: defenseclaw sandbox doctor"
               && SandboxWrappers.enableBlocked(state: "waiting", offHint: "") == "Sandbox status is still loading; try again in a moment"
               && SandboxWrappers.enableBlocked(state: "unreachable", offHint: "") == "The DefenseClaw daemon is not answering; check: defenseclaw sandbox doctor",
               "enable needs sandboxes that can run")
        expect(SandboxWrappers.hint(for: items[0], blocked: "") == "Turn on: defenseclaw sandbox enable kiro-cli-chat"
               && SandboxWrappers.hint(for: items[1], blocked: "blocked") == "Turn off: defenseclaw sandbox disable claude"
               && SandboxWrappers.hint(for: items[0], blocked: "blocked") == "blocked"
               && SandboxWrappers.hint(for: items[2], blocked: "").hasSuffix("is not a harness this DefenseClaw runs"), "hints")
    }

    /// substrate_state.parse_substrate_list, with the cases of
    /// tests/tui/test_substrate_state.py.
    private static func substrateListsParseLikeTheTUI() {
        let listNow = DCDates.parse("2026-11-12T12:00:00Z")!
        func actor(_ name: String, _ atespace: String = "team-a", _ extra: [String: Any] = [:]) -> [String: Any] {
            merging(["atespace": atespace, "name": name, "uid": "u-" + name, "profile": "standard", "connector": "claude",
                     "template": "agent-claude:1", "state": "running", "created_at": "2026-11-12T10:25:00Z"], extra)
        }
        func json(_ actors: [[String: Any]]) -> String {
            String(data: try! JSONSerialization.data(withJSONObject: ["actors": actors]), encoding: .utf8)!
        }
        let result = SubstrateAgents.parse(exitCode: 0, output: json([
            actor("fix-tests-7f3a"), actor("dup", "team-b", ["state": "suspended"]), actor("dup", "team-a"),
        ]))
        expect(result.rows.map(\.ref) == ["team-a/dup", "team-b/dup", "fix-tests-7f3a"], "sorted, a shared name keeps its atespace: \(result.rows.map(\.ref))")
        expect(result.rows[2].connector == "claude" && result.rows[2].profile == "standard" && result.rows[1].state == "suspended", "fields")
        expect(result.rows[2].ageText(now: listNow) == "1h35m" && result.more == 0 && result.note.isEmpty && result.line.isEmpty, "age and no note")
        expect(result.rows[2].detailLine(now: listNow) == "fix-tests-7f3a · claude · running · profile standard · up 1h35m", "detail line")
        expect(SubstrateAgents.parse(exitCode: 0, output: json([actor("solo", "team-a", ["unattended": true, "created_at": "0001-01-01T00:00:00Z"])]))
               .rows[0].detailLine(now: listNow) == "solo · claude · running · profile standard · unattended", "unattended, no start time")
        for empty in ["{\"actors\": []}", "{\"actors\": null}", "{}"] {
            expect(SubstrateAgents.parse(exitCode: 0, output: empty) == SubstrateAgentList(), "an empty list has no rows and no note: \(empty)")
        }
        let signedOut = SubstrateAgents.parse(exitCode: 4, output: "Error: you have not signed in to a cluster yet")
        expect(signedOut.rows.isEmpty && signedOut.signedOut && signedOut.note == SubstrateAgents.signedOutNote && signedOut.line == signedOut.note,
               "signed out is the sign-in line")
        let failures: [(Int32, String, String)] = [
            (1, "starting\nthe cluster could not do that right now (unavailable); try again in a minute\n", "cluster could not"),
            (3, "this cluster does not offer that yet", "does not offer"),
            (2, "Error: No such command 'substrate'.", "No such command"),
            (127, "", "exited 127"),
            (0, "not json", "could not be read"),
            (0, "[1, 2]", "could not be read"),
            (0, "{\"actors\": \"x\"}", "could not be read"),
        ]
        for (code, output, reason) in failures {
            let failed = SubstrateAgents.parse(exitCode: code, output: output)
            expect(failed.rows.isEmpty && failed.note.hasPrefix("Agent Substrate: ") && failed.note.contains(reason) && !failed.note.contains("\n"),
                   "a failure is one line with its reason: \(failed.note)")
        }
        expect(SubstrateAgents.parse(exitCode: 1, output: String(repeating: "long words ", count: 40)).note.count
               <= SubstrateAgents.notePrefix.count + SubstrateAgents.noteLimit, "a long reason is cut")
        let huge = SubstrateAgents.parse(exitCode: 0, output: json((0..<(SubstrateAgents.maxRows + 70)).map { actor(String(format: "agent-%03d", $0)) }))
        expect(huge.rows.count == SubstrateAgents.maxRows && huge.more == 70 && huge.line.contains("+70 more"), "a huge list is cut with a count")
        // Names a command line could misread are dropped.
        let unsafe = SubstrateAgents.parse(exitCode: 0, output: json([
            actor("ok"), actor("--yes"), actor("a b"), actor("x", "bad name"), actor("gone", "team-a", ["deleted": true]),
        ]))
        expect(unsafe.rows.map(\.ref) == ["ok"], "unsafe names never become rows: \(unsafe.rows.map(\.ref))")
        let hostile = SubstrateAgents.parse(exitCode: 0, output: json([actor("ok", "team-a", ["state": "run\u{1B}[31mning", "profile": "p\nq"])]))
        expect(!hostile.rows[0].state.contains("\u{1B}") && hostile.rows[0].profile == "p q", "terminal text in a field is neutralised")
        // The per-agent commands (sandbox_panel._substrate_terminal, _substrate_delete).
        expect(SubstrateAgents.deleteArguments(ref: "team-a/dup")! == ["substrate", "delete", "team-a/dup", "--yes"]
               && SubstrateAgents.deleteArguments(ref: "ok")! == ["substrate", "delete", "ok", "--yes"], "delete argv")
        expect(SubstrateAgents.terminalArguments(verb: "connect", ref: "ok")! == ["substrate", "connect", "ok"]
               && SubstrateAgents.terminalArguments(verb: "pull", ref: "team-a/dup")! == ["substrate", "pull", "team-a/dup"], "terminal argv")
        for bad in ["--all", "", "a/b/c", "a/", "/a", "a b", "-y", "a;b"] {
            expect(SubstrateAgents.deleteArguments(ref: bad) == nil && SubstrateAgents.terminalArguments(verb: "connect", ref: bad) == nil,
                   "refused reference \(bad)")
        }
        expect(SubstrateAgents.terminalArguments(verb: "delete", ref: "ok") == nil && SubstrateAgents.terminalArguments(verb: "--help", ref: "ok") == nil,
               "only connect and pull are copied for a terminal")
        expect(SubstrateAgents.deleteConsequence(ref: "ok") == "ok, its snapshots and the checkpoints saved inside it are removed from the cluster. "
               + "Changes you did not pull are lost." && SubstrateAgents.deleteSummary == "This is a destructive action and cannot be undone.",
               "the consequence")
    }

    private static func namesFromTheDaemonAreCheckedBeforeArgv() {
        for good in ["myapp-claude-7f3a", "a", "docs", "0abc", String(repeating: "a", count: 63)] {
            expect(SandboxCommands.validName(good), "sandbox name \(good)")
        }
        for bad in ["", "-x", "--yes", "a b", "A", "a_b", "a.", "docs-", String(repeating: "a", count: 64), "a\nb"] {
            expect(!SandboxCommands.validName(bad), "refused sandbox name \(bad)")
        }
        for good in ["example.invalid", "webhook.site", "*.corp.example", "10.0.0.5", "fd00:ec2::254", "[::1]", "host.openshell.internal"] {
            expect(SandboxCommands.validHostArgument(good), "host \(good)")
        }
        for bad in ["", "--always", "-h", "a b", "a\tb", "a\nb", "a\u{1B}[0m", String(repeating: "a", count: 256)] {
            expect(!SandboxCommands.validHostArgument(bad), "refused host \(bad)")
        }
        // The app passes argv arrays, never a shell string: what matters is
        // that the word cannot be read as a flag or split in two.
        expect(SandboxCommands.validHostArgument("bücher.example"), "a non-ASCII host name is one word")
        expect(SandboxCommands.validApprovalID("ap_0123456789abcdef") && SandboxCommands.validApprovalID("a1")
               && !SandboxCommands.validApprovalID("--always") && !SandboxCommands.validApprovalID("") && !SandboxCommands.validApprovalID("a b"),
               "ask IDs")
        expect(SandboxCommands.undoPreview("docs") == ["sandbox", "undo", "docs", "--preview"], "the read-only preview")
        expect(SandboxCommands.undoPreviewIsEmpty("✓ nothing to undo: docs's folder matches its undo point")
               && SandboxCommands.undoPreviewIsEmpty("nothing else to undo: the rest of docs's folder matches its undo point")
               && SandboxCommands.undoPreviewIsEmpty("✓ nothing to undo: docs works on a copy, and no `pull --apply` of its work is left to revert")
               && !SandboxCommands.undoPreviewIsEmpty("Undo will revert the last `pull --apply` of docs in ~/code (2 paths):"), "an empty preview")
        // The codes of sandboxapi/errors.go, the 1.0.12 ones included.
        for code in ["backend_unsupported", "rule_unenforceable", "unsynced", "needs_copy", "internal"] {
            expect(GatewayErrorBody.sandboxMessage(body: "{\"code\":\"\(code)\",\"error\":\"the daemon's sentence\"}") == "the daemon's sentence",
                   "the daemon's sentence for \(code)")
        }
        expect(GatewayErrorBody.sandboxMessage(body: "{\"code\":\"made_up\",\"error\":\"x\"}") == nil, "an unknown code is not a sandbox refusal")
        // Backends (runtime 1.0.12+): the detail's label and the raw name.
        expect(SandboxBackend.label("") == "OpenShell" && SandboxBackend.label("box") == "Strands Box (preview)" && SandboxBackend.label("podman") == "podman",
               "backend_label")
        expect(SandboxDecoding.sandbox(["name": "docs", "backend": " box "])?.backend == "box"
               && SandboxDecoding.sandbox(["name": "docs"])?.backend == "", "the row's backend")
    }

    private static func upstreamSource(_ relative: String) -> String {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let upstream = ProcessInfo.processInfo.environment["DEFENSECLAW_UPSTREAM_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? testsDirectory.appendingPathComponent("../../defenseclaw")
        return (try? String(contentsOf: upstream.appendingPathComponent(relative), encoding: .utf8)) ?? ""
    }

    /// FEED_LIMIT: the feed keeps what the TUI's does.
    private static func theFeedKeepsTheTUIsWindow() {
        let python = upstreamSource("cli/defenseclaw/tui/services/sandbox_state.py")
        expect(python.contains("FEED_LIMIT = \(SandboxSnapshot.feedLimit)\n"), "the feed limit differs from sandbox_state.FEED_LIMIT")
        expect(python.contains("POLICY_CHIP_SECONDS = \(Int(SandboxSnapshot.policyChipSeconds))\n")
               && python.contains("MANAGED_EXPLAIN_RETRY_SECONDS = \(Int(SandboxManagedExplain.retrySeconds))\n"), "the managed timers differ")
        var snapshot = SandboxSnapshot()
        _ = snapshot.merge(events: (1...(SandboxSnapshot.feedLimit + 25)).map { SandboxActivity(seq: $0, kind: "egress.allowed", host: "h\($0).example") },
                           notify: false)
        expect(snapshot.activity.count == SandboxSnapshot.feedLimit && snapshot.activity.first?.seq == 26
               && snapshot.lastSeq == SandboxSnapshot.feedLimit + 25, "the oldest events leave the feed")
    }

    /// The tables and sentences the app repeats, held to the runtime's own
    /// source (sandbox_state.py, substrate_state.py, sandbox_backends.py).
    private static func theHarnessTableAndManagedTextsMatchTheRuntime() {
        let python = upstreamSource("cli/defenseclaw/tui/services/sandbox_state.py")
        guard !python.isEmpty else {
            expect(false, "sandbox_state.py was not found (set DEFENSECLAW_UPSTREAM_ROOT)")
            return
        }
        for spec in SandboxHarness.specs {
            expect(python.contains("(\"\(spec.name)\", \"\(spec.label)\", \"\(spec.command)\"),"), "SANDBOX_HARNESS_SPECS has no \(spec.name)")
        }
        if let start = python.range(of: "SANDBOX_HARNESS_SPECS: tuple[tuple[str, str, str], ...] = ("),
           let end = python.range(of: "\n)", range: start.upperBound..<python.endIndex) {
            let count = python[start.upperBound..<end.lowerBound].components(separatedBy: "\n").filter { $0.contains("(\"") }.count
            expect(count == SandboxHarness.specs.count, "the runtime has \(count) harnesses, the app \(SandboxHarness.specs.count)")
        } else {
            expect(false, "SANDBOX_HARNESS_SPECS was not found in sandbox_state.py")
        }
        expect(python.contains("DEFAULT_SANDBOX_HARNESSES: tuple[str, ...] = (\"claudecode\", \"codex\")")
               && SandboxHarness.defaultNames == ["claudecode", "codex"], "the default harnesses")
        expect(python.contains("ORGANIZATION_OFF_REASON = \"\(SandboxManagedText.organizationOffReason)\""), "ORGANIZATION_OFF_REASON")
        expect(python.contains("ACCOUNT_NOT_ALLOWED_REASON = \"\(SandboxManagedText.accountNotAllowedReason)\""), "ACCOUNT_NOT_ALLOWED_REASON")
        // SETUP_CHANGING_NOTICE is two adjacent literals.
        let notice = SandboxManagedText.setupChangingNotice
        if let split = notice.range(of: "; ") {
            expect(python.contains("\"\(notice[..<split.upperBound])\"") && python.contains("\"\(notice[split.upperBound...])\""),
                   "SETUP_CHANGING_NOTICE")
        }
        for (kind, text) in SandboxManagedExplain.matchText {
            expect(python.contains("\"\(kind)\": \"\(text)\","), "_MATCH_TEXT has no \(kind)")
        }
        expect(python.contains("\"cannot run on this managed computer: no allowed sandbox runtime is available here\"")
               || python.contains("cannot run on this managed computer: no allowed sandbox runtime is available here"), "the 1.0.12 Required line")
        expect(python.contains("ADMIN_MESSAGE = \"\(sandboxAdminMessage)\""), "ADMIN_MESSAGE")
        let substrate = upstreamSource("cli/defenseclaw/tui/services/substrate_state.py")
        expect(substrate.contains("SIGNED_OUT_NOTE = \"\(SubstrateAgents.signedOutNote)\"")
               && substrate.contains("SUBSTRATE_MAX_ROWS = \(SubstrateAgents.maxRows)\n")
               && substrate.contains("SUBSTRATE_EXIT_SIGNED_OUT = \(SubstrateAgents.exitSignedOut)\n")
               && substrate.contains("_NOTE_LIMIT = \(SubstrateAgents.noteLimit)\n"), "substrate_state constants")
        let backends = upstreamSource("cli/defenseclaw/sandbox_backends.py")
        expect(backends.contains("OPENSHELL = \"openshell\"") && backends.contains("BOX = \"box\"")
               && backends.contains("display_name=\"Strands Box\"") && SandboxBackend.table.map(\.name) == ["openshell", "box"], "the backend table")
        let panel = upstreamSource("cli/defenseclaw/tui/sandbox_panel.py")
        expect(panel.contains("argv = (\"substrate\", \"delete\", ref, \"--yes\")"), "the TUI's substrate delete argv")
        expect(panel.contains("(DEFENSECLAW_NO_SANDBOX=1 bypasses once).") && SandboxWrappers.subtitle.hasSuffix("(DEFENSECLAW_NO_SANDBOX=1 bypasses once)."),
               "the wrappers subtitle")
    }
}
