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

// The TUI's guarded uninstall chooser (tui/screens/uninstall.py), as a pure
// plan: which argv each choice runs and what it removes. The Mac app holds no
// TUI lock, so the two data-removing rows the TUI can only name as terminal
// commands run here, behind their own confirmation.

import Foundation

enum UninstallChoice: String, CaseIterable, Identifiable, Sendable {
    /// uninstall.py UninstallOption values.
    case dryRun = "dry-run"
    case keepData = "keep-data"
    case wipeData = "wipe-data"
    case wipeAll = "wipe-all"

    var id: String { rawValue }

    /// uninstall.py build_uninstall_model action labels.
    var label: String {
        switch self {
        case .dryRun: "Preview plan"
        case .keepData: "Uninstall, keep data"
        case .wipeData: "Uninstall and wipe data"
        case .wipeAll: "Uninstall everything"
        }
    }

    func detail(dataDirectory: String) -> String {
        switch self {
        case .dryRun:
            "Runs uninstall --dry-run and changes nothing."
        case .keepData:
            "Reverts the hooks and plugin integration and keeps \(dataDirectory)."
        case .wipeData:
            "Also deletes \(dataDirectory): the audit log, config, secrets, and the skills and plugins it quarantined."
        case .wipeAll:
            "Deletes \(dataDirectory) and removes the DefenseClaw CLI, gateway and helper binaries from ~/.local/bin."
        }
    }

    /// uninstall_command_for_option.
    var baseArguments: [String] {
        switch self {
        case .dryRun: ["uninstall", "--dry-run"]
        case .keepData: ["uninstall", "--yes"]
        case .wipeData: ["uninstall", "--all", "--yes"]
        case .wipeAll: ["uninstall", "--all", "--binaries", "--yes"]
        }
    }

    /// uninstall_command_for_option display_name.
    var displayName: String {
        self == .dryRun ? "uninstall dry-run" : baseArguments.joined(separator: " ")
    }

    var changesSystem: Bool { self != .dryRun }
    var removesData: Bool { self == .wipeData || self == .wipeAll }
    var removesBinaries: Bool { self == .wipeAll }
}

/// `defenseclaw uninstall` flags the chooser does not set on its own.
struct UninstallOptions: Equatable, Sendable {
    /// --keep-openclaw: leave OpenClaw's config and plugin as they are.
    var keepOpenClaw = false
    /// --stop-sandboxes: stop and delete running sandboxes with the teardown.
    /// Without it a running sandbox stops the run before any change.
    var stopSandboxes = false
    /// --skip-sandbox-teardown: leave sandboxes, images and the gateway
    /// change in place (for a host whose Docker or OpenShell is gone).
    var skipSandboxTeardown = false
}

enum UninstallPlan {
    /// The argv after `defenseclaw`. A dry run takes the same flags, so its
    /// plan is the plan of the run it previews.
    static func arguments(choice: UninstallChoice, options: UninstallOptions = .init()) -> [String] {
        var arguments = choice.baseArguments
        let confirmation = arguments.last == "--yes" ? arguments.removeLast() : nil
        if options.keepOpenClaw { arguments.append("--keep-openclaw") }
        if options.skipSandboxTeardown {
            arguments.append("--skip-sandbox-teardown")
        } else if options.stopSandboxes {
            // With the teardown skipped there is nothing to stop.
            arguments.append("--stop-sandboxes")
        }
        if let confirmation { arguments.append(confirmation) }
        return arguments
    }

    /// The dry run that previews `choice` with the same flags.
    static func previewArguments(for choice: UninstallChoice, options: UninstallOptions = .init()) -> [String] {
        arguments(choice: choice, options: options).filter { $0 != "--yes" } + (choice == .dryRun ? [] : ["--dry-run"])
    }

    /// uninstall.py build_uninstall_model consequence, per choice.
    static func consequence(choice: UninstallChoice, options: UninstallOptions, dataDirectory: String) -> String {
        var sentences: [String] = []
        switch choice {
        case .dryRun:
            return "Shows what an uninstall would do. Nothing is changed."
        case .keepData:
            sentences.append("Removes the DefenseClaw hooks and plugin integration from your agents and keeps \(dataDirectory).")
        case .wipeData:
            sentences.append("Removes the DefenseClaw hooks and plugin integration and deletes \(dataDirectory), including the audit log, config and stored secrets. This cannot be undone.")
        case .wipeAll:
            sentences.append("Removes the DefenseClaw hooks and plugin integration, deletes \(dataDirectory) and removes the CLI, gateway and helper binaries. This cannot be undone.")
        }
        if options.keepOpenClaw { sentences.append("OpenClaw's config and plugin are left as they are.") }
        if options.skipSandboxTeardown {
            sentences.append("Sandboxes, images and the gateway change stay in place.")
        } else if options.stopSandboxes {
            sentences.append("Running sandboxes are stopped and deleted; work a copy-mode sandbox never pulled back is lost.")
        }
        sentences.append("Agent sessions still open keep running without DefenseClaw's hooks.")
        return sentences.joined(separator: " ")
    }

    /// The version `defenseclaw rollback` would restore, from
    /// <home>/previous/VERSION, or nil when there is nothing to roll back to
    /// or the file does not hold a plain release version.
    static func rollbackVersion(fromVersionFile text: String?) -> String? {
        guard let line = text?.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces), !line.isEmpty, line.count <= 32 else { return nil }
        let allowed = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyz.-+")
        guard line.first?.isNumber == true, line.lowercased().unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return line
    }
}
