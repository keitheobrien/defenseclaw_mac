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

@main
enum Runtime1014Tests {
    static func main() throws {
        precondition(CommandLineModel.upgradeSummary(arguments: ["rollback"], installedVersion: "1.0.14")
            .contains("Emergency Stop"))
        let legacy = CommandRegistry.paletteCommands(supportedSetupCommands: nil, runtimeVersion: "1.0.13")
        precondition(!legacy.contains { $0.arguments.first == "emergency-stop" })
        let commands = CommandRegistry.paletteCommands(supportedSetupCommands: nil, rootCommands: ["emergency-stop"])
        let extra = commands.filter { $0.arguments.first == "emergency-stop" }
        precondition(extra.map(\.arguments).map { $0[1] } == ["status", "list", "events", "engage", "release", "resync"])
        for command in extra {
            let reads = ["status", "list", "events"].contains(command.arguments[1])
            let args = command.arguments + (reads ? ["--json"] : ["--issuer", "status", "--reason", "--help"])
            precondition(command.changesState != reads)
            precondition(CommandLineModel.readsOnly(binary: command.binary, arguments: args, registry: commands) == reads)
            let risk = CommandLineModel.risk(category: command.category, arguments: args)
            precondition(risk == (reads ? .readOnly : .destructive))
            precondition(CommandLineModel.cancelByDefault(binary: command.binary, arguments: args, risk: risk) != reads)
        }
        let typed = try CommandLineModel.parse("emergency-stop engage --reason status",
                                               rootCommands: ["emergency-stop"], registry: commands)
        precondition(typed.risk == .destructive)
        let scoped = EmergencyStopRequest(mode: .halt, connector: "codex", duration: "15m", stopSandboxes: true)
        precondition(scoped.arguments == ["emergency-stop", "engage", "--mode", "halt",
                                          "--connector=codex", "--ttl", "15m", "--stop-sandboxes"])
        precondition(EmergencyStopRequest(mode: .terminate, duration: "").arguments
                     == ["emergency-stop", "engage", "--mode", "terminate"])
        precondition(EmergencyStopRequest.release(id: "--all") == ["emergency-stop", "release", "--id=--all"])

        func state(_ text: String) throws -> EmergencyStopStatus { try .decode(Data(text.utf8)) }
        let invalid = try state(#"{"invalid":true,"active":false,"epoch":2}"#)
        precondition(invalid.summary.contains("Fail-closed"))
        let inactive = try state(#"{"invalid":false,"active":false,"active_directives":null,"epoch":1}"#)
        precondition(inactive.summary == "Inactive")
        let active = try state(#"{"epoch":5,"invalid":false,"active":true,"enabled":false,"signed_inbox":true,"strictest_mode":"contain","active_directives":[{"directive":{"id":"a","mode":"contain","scope":{"users":[{"uid":501}],"connectors":["codex"]}},"expires_at_unix":2000000000}]}"#)
        precondition(active.summary == "Active · Contain" && active.signedInbox == true)
        precondition(active.activeDirectives?.first?.directive.scope.description == "codex · Account restricted")
        precondition(active.activeDirectives?.first?.expiresAtUnix == 2_000_000_000)
        precondition((try? state("{}")) == nil)
        precondition((try? state(#"{"invalid":false,"active":"false","epoch":0}"#)) == nil)

        func enrollment(_ generation: Any, endpoint: String = "https://us.api.inspect.aidefense.security.cisco.com") -> AIDefenseInspection {
            let object = ["ai_defense_generation": generation, "cisco_ai_defense_endpoint": endpoint]
            return .enrollment(from: try! JSONSerialization.data(withJSONObject: object))
        }
        precondition(enrollment(" 2 ") == .managedV2)
        for other: Any in [2, NSNull(), "3", "1"] as [Any] { precondition(enrollment(other) == .managedV1) }
        for bad in ["http://example.cisco.com", "https://example.cisco.com/api/v2/inspect/agent",
                    "https://example.cisco.com.invalid", "https://example.cisco.com/?x"] {
            precondition(enrollment("2", endpoint: bad) == .unknown)
        }
        let details = ["inspection_available": "1", "inspection_verified": "1", "ai_defense_available": "0"]
        precondition(AIDefenseInspection.standalone.health(details) == "Unavailable")
        precondition(AIDefenseInspection.managedV2.health(details) == "Verified by gateway")
        precondition(AIDefenseInspection.managedV2.health(["inspection_available": "true"]).contains("pending"))
        precondition(AIDefenseInspection.traceLabel("managed-ai-defense-ao-control")?.contains("Inspection") == true)
        precondition(AIDefenseInspection.traceLabel("managed-ai-defense-ao-activity")?.contains("Activity") == true)
        print("PASS Runtime1014Tests")
    }
}
