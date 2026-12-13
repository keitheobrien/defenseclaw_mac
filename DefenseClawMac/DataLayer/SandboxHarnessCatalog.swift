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

// The harnesses DefenseClaw runs in sandboxes: one table for the Sandbox
// setup form (a toggle per harness) and the config editor (sandbox.harnesses
// validation). Kept apart from both so each compiles without the other.

import Foundation

enum SandboxHarnessCatalog {
    /// tui/services/sandbox_state.SANDBOX_HARNESS_SPECS: (connector name,
    /// display name, command) of every harness the Go tree runs
    /// (harness.Names()).
    static let specs: [(name: String, label: String, command: String)] = [
        ("claudecode", "Claude Code", "claude"), ("codex", "Codex", "codex"), ("amp", "Amp", "amp"),
        ("antigravity", "Antigravity", "agy"), ("copilot", "GitHub Copilot CLI", "copilot"),
        ("cursor", "Cursor Agent", "cursor-agent"), ("devin", "Devin CLI", "devin"),
        ("hermes", "Hermes Agent", "hermes"), ("kiro", "Kiro CLI", "kiro-cli-chat"),
        ("opencode", "OpenCode", "opencode"),
    ]

    /// sandbox_state.DEFAULT_SANDBOX_HARNESSES (sandboxcli.defaultHarnesses):
    /// the harnesses when sandbox.harnesses is empty.
    static let defaults = ["claudecode", "codex"]

    static let names = specs.map(\.name)
}
