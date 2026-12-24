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

/// Read the 1.0.14 gateway response, ignoring free-form reasons, user names,
/// receipts and other fields that should not appear on the dashboard.
struct EmergencyStopStatus: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        struct Directive: Decodable, Sendable {
            struct Scope: Decodable, Sendable {
                struct Account: Decodable, Sendable {}
                let all: Bool?
                let connectors: [String]?
                let users: [Account]?

                var description: String {
                    if all == true { return "All agents" }
                    var parts = connectors ?? []
                    if let users, !users.isEmpty { parts.append("Account restricted") }
                    return parts.isEmpty ? "Restricted scope" : parts.joined(separator: " · ")
                }
            }
            let id: String
            let mode: String
            let scope: Scope
        }
        let directive: Directive
        let expiresAtUnix: Int64?
    }

    let active: Bool
    let invalid: Bool
    let enabled: Bool?
    let signedInbox: Bool?
    let layers: [String: String]?
    let strictestMode: String?
    let activeDirectives: [Entry]?
    let epoch: UInt64

    var summary: String {
        if invalid { return "Invalid state · Fail-closed" }
        if active {
            return "Active · \(strictestMode?.capitalized ?? "Mode unknown")"
        }
        return enabled == false ? "Inactive · New stops disabled" : "Inactive"
    }

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(Self.self, from: data)
        guard result.invalid || result.active || (result.activeDirectives ?? []).isEmpty else {
            throw CocoaError(.coderReadCorrupt)
        }
        return result
    }
}

enum EmergencyStopMode: String, CaseIterable, Sendable {
    case deny, halt, contain, terminate

    var impact: String {
        switch self {
        case .deny: "Blocks tool calls, model requests and ACP requests."
        case .halt: "Also ends supported turns, refuses new sessions and suspends sandbox network access."
        case .contain: "Also stops matching sandboxes and freezes enrolled agent processes."
        case .terminate: "Also terminates matching agent processes. Unsaved work can be lost."
        }
    }
}

/// The form uses fixed durations and connector choices. Additional scope
/// flags, explicit issuers, resync and store recovery are in the palette.
struct EmergencyStopRequest: Sendable {
    var mode = EmergencyStopMode.deny
    var connector = ""
    var duration = "30m"
    var stopSandboxes = false

    static let durations = ["5m", "15m", "30m", "1h", "2h", "8h", ""]

    var arguments: [String] {
        var args = ["emergency-stop", "engage", "--mode", mode.rawValue]
        if !connector.isEmpty { args.append("--connector=\(connector)") }
        if !duration.isEmpty { args += ["--ttl", duration] }
        if stopSandboxes && (mode == .deny || mode == .halt) { args.append("--stop-sandboxes") }
        return args
    }

    var review: String {
        let scope = connector.isEmpty ? "All agents" : "Connector \(connector)"
        let time = duration.isEmpty ? "until explicitly released" : "for \(duration)"
        let stop = arguments.contains("--stop-sandboxes") ? " Stops running sandboxes." : ""
        return "\(scope) · \(mode.rawValue.capitalized) \(time). \(mode.impact)\(stop) A restart does not clear a stop."
    }

    static func release(id: String) -> [String] {
        ["emergency-stop", "release", "--id=\(id)"]
    }
}
