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
import Observation

enum CommandActivityStatus: String, Sendable {
    case running
    case cancelling
    case finishing
    case succeeded
    case failed
    case cancelled

    var isActive: Bool {
        switch self {
        case .running, .cancelling, .finishing: true
        case .succeeded, .failed, .cancelled: false
        }
    }
}

struct CommandActivityEntry: Identifiable, Sendable {
    let id: UUID
    var title: String
    var command: String
    var category: String
    var origin: String
    var startedAt: Date
    var finishedAt: Date?
    var exitCode: Int32?
    var status: CommandActivityStatus
    var output: String
    var sideEffects: [String]
    var suggestedNextAction: String
    /// What "Run Again" repeats (the TUI Activity panel's `!`), or nil when
    /// the run cannot be repeated from here.
    var rerun: Rerun? = nil
    /// The command's page in the DefenseClaw documentation, chosen from its
    /// command words only (DocsLinks.command); nil for a command with none.
    var docs: DocsLink? = nil

    /// The exact binary and argv of a finished run that carried nothing
    /// secret. The TUI's rerun keeps the run's stdin and environment; the
    /// Mac keeps neither, so a run that took a value on stdin, in the child
    /// environment or in a secret-looking argument is simply not offered.
    struct Rerun: Sendable, Equatable {
        var binary: String
        var arguments: [String]
        var mutation: Bool

        /// nil unless every part of the run is safe to keep in memory and
        /// repeat as it was. Upgrade and rollback have their own guarded
        /// flows in Settings and are never repeated from Activity.
        static func plan(
            binary: String, arguments: [String], mutation: Bool,
            hasStandardInput: Bool, hasEnvironment: Bool, summarizedOutput: Bool
        ) -> Rerun? {
            guard !hasStandardInput, !hasEnvironment, !summarizedOutput, !arguments.isEmpty,
                  !["upgrade", "rollback"].contains(arguments[0]),
                  !(mutation && arguments[0] == "emergency-stop"),
                  !CommandLineModel.carriesSecret([binary] + arguments),
                  // Anything the Activity line itself had to redact.
                  CommandLineModel.maskedArguments([binary] + arguments) == [binary] + arguments else { return nil }
            return Rerun(binary: binary, arguments: arguments, mutation: mutation)
        }
    }

    var duration: TimeInterval {
        (finishedAt ?? Date()).timeIntervalSince(startedAt)
    }

    var statusLabel: String {
        switch status {
        case .running: "Running"
        case .cancelling: "Cancelling..."
        case .finishing: "Finishing..."
        case .succeeded: "Exit 0"
        case .failed: "Exit \(exitCode ?? -1)"
        case .cancelled: "Cancelled"
        }
    }
}

@Observable
@MainActor
final class CommandActivityStore {
    private static let maximumOutputCharacters = 300_000
    private static let maximumEntries = 500
    private static let omittedPrefix = "[Earlier output omitted]\n"

    @ObservationIgnored private let runner: CLIRunner
    var entries: [CommandActivityEntry] = []
    var selectedID: UUID?

    init(runner: CLIRunner) {
        self.runner = runner
    }

    @discardableResult
    func run(
        id: UUID = UUID(),
        title: String,
        binary: String = "defenseclaw",
        arguments: [String],
        stopOpenCodeForUpgrade: Bool = false,
        standardInput: String? = nil,
        environment: [String: String] = [:],
        mutation: Bool = true,
        category: String = "other",
        origin: String,
        successEffects: [String] = [],
        suggestedNextAction: String = "",
        outputSummary: ((CLIResult) -> String)? = nil
    ) async -> CLIResult {
        guard await runner.reserve(runID: id) else {
            return CLIResult(
                exitCode: 125,
                output: "A command with this run identifier is already active.\n"
            )
        }
        let usesAdministrator = GatewayAdministratorClient.selectedAction(
            binary: binary, arguments: arguments,
            enabled: UserDefaults.standard.bool(forKey: GatewayAdministratorClient.preferenceKey)
        ) != nil
        entries.insert(
            CommandActivityEntry(
                id: id,
                title: usesAdministrator && !title.localizedCaseInsensitiveContains("administrator") ? title + " as administrator" : title,
                command: Self.displayCommand(
                    binary: binary,
                    arguments: arguments,
                    maskedEnvironmentKeys: environment.keys.sorted()
                ),
                category: category,
                origin: origin,
                startedAt: Date(),
                status: .running,
                output: "",
                sideEffects: [],
                suggestedNextAction: "",
                rerun: CommandActivityEntry.Rerun.plan(
                    binary: binary, arguments: arguments, mutation: mutation,
                    hasStandardInput: standardInput != nil, hasEnvironment: !environment.isEmpty,
                    summarizedOutput: outputSummary != nil
                ),
                docs: DocsLinks.command(binary: binary, arguments: arguments)
            ),
            at: 0
        )
        selectedID = id
        while entries.count > Self.maximumEntries,
              let removable = entries.lastIndex(where: { $0.status != .running }) {
            entries.remove(at: removable)
        }

        let keepOutput = outputSummary == nil
        let result = await runner.run(
            binary: binary,
            arguments: arguments,
            stopOpenCodeForUpgrade: stopOpenCodeForUpgrade,
            standardInput: standardInput,
            environment: environment,
            mutation: mutation,
            runID: id
        ) { [weak self] line in
            guard keepOutput else { return }
            await self?.append(line: line, to: id)
        }

        guard let index = entries.firstIndex(where: { $0.id == id }) else { return result }
        if let outputSummary {
            entries[index].output = outputSummary(result)
        } else if entries[index].output.isEmpty {
            entries[index].output = result.output
        }
        entries[index].finishedAt = Date()
        entries[index].exitCode = result.exitCode
        entries[index].status = result.cancelled ? .cancelled : (result.succeeded ? .succeeded : .failed)
        if result.succeeded {
            entries[index].sideEffects = successEffects.isEmpty
                ? (mutation ? Self.inferredEffects(binary: binary, arguments: arguments, category: category) : [])
                : successEffects
        }
        if usesAdministrator && result.exitCode == 78 {
            entries[index].suggestedNextAction = "Open Settings → Connection for background-service approval, then retry the action."
        } else {
            entries[index].suggestedNextAction = result.succeeded ? suggestedNextAction : "Review the output, then run DefenseClaw Doctor."
        }
        return result
    }

    func cancel(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].status == .running else { return }
        entries[index].status = .cancelling
        Task {
            let disposition = await runner.cancel(runID: id)
            guard let index = entries.firstIndex(where: { $0.id == id }),
                  entries[index].status == .cancelling else { return }
            switch disposition {
            case .requested, .alreadyRequested:
                break
            case .finishing:
                entries[index].status = .finishing
            case .notFound:
                entries[index].finishedAt = Date()
                entries[index].status = .cancelled
                if entries[index].output.isEmpty {
                    entries[index].output = "Cancellation requested after the command process was no longer active.\n"
                }
                entries[index].suggestedNextAction = "Refresh the affected view to verify its final state."
            }
        }
    }

    func clearCompleted() {
        entries.removeAll { !$0.status.isActive }
        if let selectedID, !entries.contains(where: { $0.id == selectedID }) {
            self.selectedID = entries.first?.id
        }
    }

    private func append(line: String, to id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].output += line + "\n"
        if entries[index].output.count > Self.maximumOutputCharacters {
            let available = Self.maximumOutputCharacters - Self.omittedPrefix.count
            entries[index].output = Self.omittedPrefix + entries[index].output.suffix(max(available, 0))
        }
    }

    private static func displayCommand(
        binary: String,
        arguments: [String],
        maskedEnvironmentKeys: [String] = []
    ) -> String {
        let environment = maskedEnvironmentKeys.map { "\($0)=••••••" }
        // command_preview.mask_argv: a secret typed as a flag value (the
        // palette's command line accepts any argv) is recorded redacted.
        let visible = CommandLineModel.maskedArguments([binary] + arguments)
        return (environment + visible).map(ShellQuoting.quote).joined(separator: " ")
    }

    private static func inferredEffects(binary: String, arguments: [String], category: String) -> [String] {
        guard let command = arguments.first else { return [] }
        if binary == "defenseclaw-gateway" {
            if command == "restart" { return ["Gateway restarted"] }
            if command == "start" { return ["Gateway started"] }
            if command == "stop" { return ["Gateway stopped"] }
        }
        if command == "init" { return ["Configuration initialized"] }
        if command == "setup" || command == "config" { return ["Configuration updated"] }
        if command == "doctor" { return ["Diagnostic results refreshed"] }
        if command == "aibom" || category == "scan" { return ["Inventory or scan data refreshed"] }
        if command == "alerts" { return ["Alert state updated"] }
        if ["skill", "mcp", "plugin", "registry", "registries", "tool"].contains(command), category != "info" {
            return ["\(command.capitalized) state updated"]
        }
        return category == "info" ? [] : ["DefenseClaw state updated"]
    }
}
