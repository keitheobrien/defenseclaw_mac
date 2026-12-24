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
import Darwin

/// The gateway owns authentication and request routing. This is a read-only
/// view of the enrollment, never an endpoint or token for the Mac to use.
enum AIDefenseInspection: Equatable, Sendable {
    case apiKey, standalone, unknown, managedV1, managedV2

    var title: String {
        switch self {
        case .apiKey: "API key · Chat Inspect v1"
        case .standalone: "Managed standalone · v1"
        case .unknown: "Secure Client · Generation unavailable"
        case .managedV1: "Secure Client · v1 enrollment"
        case .managedV2: "Secure Client · Agent Inspect v2 enrollment"
        }
    }

    var explanation: String {
        switch self {
        case .apiKey:
            "The gateway uses the regional origin and your API key for cloud inspection. Agent Inspect v2 requires Secure Client enrollment."
        case .standalone:
            "Your administrator manages inspection. Agent Inspect v2 requires Secure Client enrollment."
        case .unknown:
            "The Mac app couldn’t verify the enrollment. The gateway may still be using its last accepted settings."
        case .managedV1:
            "Secure Client selects the inspection service. Your administrator manages the endpoint and credentials."
        case .managedV2:
            "On 1.0.14 or later, the gateway sends eligible Claude Code, Codex and Cursor steps to Agent Inspect. Unresolved products and unnamed tools use v1. Empty steps can be skipped."
        }
    }

    static func enrollment(from data: Data) -> Self {
        guard data.count <= 65_536,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["cisco_ai_defense_endpoint"] as? String,
              let url = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              host.hasSuffix(".cisco.com") || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.percentEncodedPath) else { return .unknown }
        // The runtime deliberately distinguishes the string "2" from JSON 2.
        let generation = (json["ai_defense_generation"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return generation == "2" ? .managedV2 : .managedV1
    }

    /// Use only the AVC-owned file for the selected Secure Client package.
    /// Inspect the same descriptor we read, with no symlink following.
    static func readEnrollment(at path: String) async -> Self {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return .unknown }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == 0, info.st_mode & 0o022 == 0,
              info.st_size <= 65_536, let data = try? file.read(upToCount: 65_537) else { return .unknown }
        return enrollment(from: data)
    }

    func health(_ details: [String: String]) -> String {
        // On standalone the local engine keeps answering during a cloud
        // outage. Its inspection_available must never stand in for AI Defense.
        let prefix = self == .standalone || self == .apiKey ? "ai_defense" : "inspection"
        switch details[prefix + "_available"] {
        case "0", "false": return "Unavailable"
        case "1", "true":
            switch details[prefix + "_verified"] {
            case "1", "true": return "Verified by gateway"
            default: return "Available · Verification pending"
            }
        default: return "No inspection status reported"
        }
    }

    static func traceLabel(_ name: String) -> String? {
        switch name {
        case "managed-ai-defense-ao-activity": "Splunk AO · Activity traces"
        case "managed-ai-defense-ao-control": "Splunk AO · Inspection traces"
        default: nil
        }
    }
}
