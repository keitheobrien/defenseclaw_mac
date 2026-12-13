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

// The coding agents the launcher started in an Agent Substrate cluster, as
// `defenseclaw substrate list --json` describes them: a port of
// cli/defenseclaw/tui/services/substrate_state.py (parse_substrate_list,
// SubstrateRow) and of the per-agent commands of tui/sandbox_panel.py
// (connect, pull, delete).
//
// Parsing never throws: a signed-out launcher, an unreachable cluster or an
// answer it cannot read becomes one note line, not an error. A name from the
// cluster reaches a command line only after it matched the launcher's own
// name rule, so it can never be read as a flag.

import Foundation

/// One agent as `substrate list --json` describes it (SubstrateRow).
struct SubstrateAgent: Sendable, Hashable, Identifiable {
    var atespace = ""
    var name = ""
    /// What the launcher is given to name the agent: the plain name unless
    /// another agent shares it (then `atespace/name`).
    var ref = ""
    var state = ""
    var profile = ""
    var connector = ""
    var template = ""
    var batchID = ""
    var unattended = false
    var createdAt: Date?

    var id: String { "\(atespace)/\(name)" }

    /// How long ago it started ("3h05m"), or "—" (SubstrateRow.age_text).
    func ageText(now: Date = Date()) -> String {
        guard let createdAt else { return "—" }
        return SandboxFormat.duration(Int(now.timeIntervalSince(createdAt)))
    }

    /// One line saying what the agent is and how it runs
    /// (SubstrateRow.detail_line).
    func detailLine(now: Date = Date()) -> String {
        [
            ref,
            connector.isEmpty ? "agent" : connector,
            state.isEmpty ? "unknown state" : state,
            profile.isEmpty ? "" : "profile \(profile)",
            createdAt == nil ? "" : "up \(ageText(now: now))",
            unattended ? "unattended" : "",
        ].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The result of one run of the list: the rows shown, how many more there
/// are, or why there are none (SubstrateList).
struct SubstrateAgentList: Sendable, Hashable {
    var rows: [SubstrateAgent] = []
    var more = 0
    /// The line that stands in for the rows ("" when the list was read).
    var note = ""
    /// The launcher said nobody is signed in (or no cluster is configured).
    var signedOut = false

    /// The panel's line: the reason there are no rows, or the "+N more" tail.
    var line: String {
        if !note.isEmpty { return note }
        if more > 0 { return "\(SubstrateAgents.notePrefix)+\(more) more (all of them: defenseclaw substrate list)" }
        return ""
    }
}

enum SubstrateAgents {
    /// The command the app runs.
    static let listArguments = ["substrate", "list", "--json"]
    /// The most agents the list shows; the rest read as "+N more".
    static let maxRows = 50
    /// The launcher's exit status for "not signed in" (also: no cluster
    /// configured).
    static let exitSignedOut = 4
    static let signedOutNote = "Agent Substrate: not signed in. Run: defenseclaw substrate login"
    static let notePrefix = "Agent Substrate: "
    static let noteLimit = 100

    /// A name the launcher accepts as an argument (substrate_state._NAME):
    /// DNS-label shaped, never something a command line could read as a flag.
    static func validName(_ name: String) -> Bool {
        name.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$", options: .regularExpression) != nil
    }

    /// An agent reference the list builds: a valid name, or
    /// `atespace/name` of two valid names.
    static func validRef(_ ref: String) -> Bool {
        let parts = ref.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return (1...2).contains(parts.count) && parts.allSatisfy(validName)
    }

    private static func note(_ reason: String) -> SubstrateAgentList {
        var text = SandboxText.safe(reason).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if text.count > noteLimit {
            text = String(text.prefix(noteLimit - 1)).trimmingCharacters(in: .whitespaces) + "…"
        }
        return SubstrateAgentList(note: notePrefix + text)
    }

    /// The launcher's own last line as the reason of a failed run
    /// (substrate_state._failure_reason). The app's runner merges stderr
    /// into the output, so the last line of that is the launcher's error.
    private static func failureReason(exitCode: Int32, output: String) -> String {
        let last = output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        return last ?? "the launcher exited \(exitCode)"
    }

    private static func created(_ value: Any?) -> Date? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
              !text.hasPrefix("0001-01-01") else { return nil }
        return DCDates.parse(text)
    }

    private static func cut(_ value: Any?, _ limit: Int) -> String {
        SandboxText.safe((value as? String) ?? "", limit: limit)
    }

    /// Turn one run of `substrate list --json` into rows or one note line
    /// (parse_substrate_list):
    /// * exit 4 (not signed in, or no cluster configured): the sign-in line;
    /// * another non-zero exit: the launcher's last line as the reason;
    /// * exit 0 with output that is not `{"actors": [...]}`: "unreadable";
    /// * exit 0 with no agents: no rows and no note;
    /// * more than `limit` agents: the first `limit`, and `more` for the rest.
    static func parse(exitCode: Int32, output: String, limit: Int = maxRows) -> SubstrateAgentList {
        if exitCode == exitSignedOut { return SubstrateAgentList(note: signedOutNote, signedOut: true) }
        if exitCode != 0 { return note(failureReason(exitCode: exitCode, output: output)) }
        let unreadable = "the list could not be read; update DefenseClaw and try again"
        guard let start = output.firstIndex(of: "{"),
              let data = String(output[start...]).data(using: .utf8),
              let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return note(unreadable)
        }
        let actors: [Any]
        if let listed = payload["actors"] as? [Any] {
            actors = listed
        } else if payload["actors"] == nil || payload["actors"] is NSNull {
            actors = []
        } else {
            return note(unreadable)
        }
        var seen: [String: Int] = [:]
        var decoded: [[String: Any]] = []
        for case let raw as [String: Any] in actors {
            if SandboxDecoding.truthy(raw["deleted"]) { continue }
            let name = (raw["name"] as? String) ?? ""
            let atespace = (raw["atespace"] as? String) ?? ""
            guard validName(name), atespace.isEmpty || validName(atespace) else { continue }
            decoded.append(raw)
            seen[name, default: 0] += 1
        }
        decoded.sort { lhs, rhs in
            let left = ((lhs["name"] as? String) ?? "", (lhs["atespace"] as? String) ?? "")
            let right = ((rhs["name"] as? String) ?? "", (rhs["atespace"] as? String) ?? "")
            return left < right
        }
        let rows = decoded.map { raw -> SubstrateAgent in
            let name = (raw["name"] as? String) ?? ""
            let atespace = (raw["atespace"] as? String) ?? ""
            return SubstrateAgent(
                atespace: atespace,
                name: name,
                ref: !atespace.isEmpty && (seen[name] ?? 0) > 1 ? "\(atespace)/\(name)" : name,
                state: cut(raw["state"], 24),
                profile: cut(raw["profile"], 40),
                connector: cut(raw["connector"], 24),
                template: cut(raw["template"], 60),
                batchID: cut(raw["batch_id"], 40),
                unattended: (raw["unattended"] as? Bool) == true,
                createdAt: created(raw["created_at"])
            )
        }
        if limit > 0, rows.count > limit {
            return SubstrateAgentList(rows: Array(rows.prefix(limit)), more: rows.count - limit)
        }
        return SubstrateAgentList(rows: rows)
    }

    // MARK: Commands on one agent

    /// `substrate connect REF` / `substrate pull REF`
    /// (sandbox_panel._substrate_terminal): both take the whole terminal, so
    /// the app offers the command to paste. nil for a reference that is not
    /// a valid name.
    static func terminalArguments(verb: String, ref: String) -> [String]? {
        guard ["connect", "pull"].contains(verb), validRef(ref) else { return nil }
        return ["substrate", verb, ref]
    }

    /// `substrate delete REF --yes` (sandbox_panel._substrate_delete): the
    /// confirmation shows this exact command, so nothing else asks. nil for
    /// a reference that is not a valid name.
    static func deleteArguments(ref: String) -> [String]? {
        guard validRef(ref) else { return nil }
        return ["substrate", "delete", ref, "--yes"]
    }

    /// The confirmation's title, summary and consequence
    /// (ConsequenceModalModel in _substrate_delete; "(P)" is the TUI's pull
    /// key, the Mac's "Copy pull command").
    static func deleteTitle(ref: String) -> String { "Delete \(ref)?" }
    static let deleteSummary = "This is a destructive action and cannot be undone."
    static func deleteConsequence(ref: String) -> String {
        "\(ref), its snapshots and the checkpoints saved inside it are removed from the cluster. "
            + "Changes you did not pull are lost."
    }
}
