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

/// The uninstall chooser against the TUI's (tui/screens/uninstall.py). The
/// script exports the installed runtime's own argv per option when it can.
@main
enum UninstallPlanTests {
    static func main() {
        choicesRunTheTUIsCommands()
        optionsExtendTheCommandBeforeItsConfirmation()
        consequenceNamesWhatIsLost()
        rollbackVersionIsReadStrictly()
        agreesWithTheInstalledRuntime()
        print("UninstallPlanTests passed")
    }

    private static func choicesRunTheTUIsCommands() {
        expect(UninstallChoice.allCases.map(\.rawValue) == ["dry-run", "keep-data", "wipe-data", "wipe-all"], "four choices, preview first")
        expect(UninstallPlan.arguments(choice: .dryRun) == ["uninstall", "--dry-run"], "preview")
        expect(UninstallPlan.arguments(choice: .keepData) == ["uninstall", "--yes"], "keep data")
        expect(UninstallPlan.arguments(choice: .wipeData) == ["uninstall", "--all", "--yes"], "wipe data")
        expect(UninstallPlan.arguments(choice: .wipeAll) == ["uninstall", "--all", "--binaries", "--yes"], "everything")
        expect(!UninstallChoice.dryRun.changesSystem && UninstallChoice.keepData.changesSystem, "only the preview changes nothing")
        expect(!UninstallChoice.keepData.removesData && UninstallChoice.wipeData.removesData && UninstallChoice.wipeAll.removesBinaries,
               "what each choice removes")
        expect(UninstallChoice.dryRun.displayName == "uninstall dry-run" && UninstallChoice.wipeData.displayName == "uninstall --all --yes",
               "display names")
    }

    private static func optionsExtendTheCommandBeforeItsConfirmation() {
        var options = UninstallOptions()
        options.keepOpenClaw = true
        options.stopSandboxes = true
        expect(UninstallPlan.arguments(choice: .keepData, options: options)
               == ["uninstall", "--keep-openclaw", "--stop-sandboxes", "--yes"], "flags sit before --yes")
        expect(UninstallPlan.arguments(choice: .dryRun, options: options)
               == ["uninstall", "--dry-run", "--keep-openclaw", "--stop-sandboxes"], "a preview takes the same flags")
        options.skipSandboxTeardown = true
        expect(UninstallPlan.arguments(choice: .wipeAll, options: options)
               == ["uninstall", "--all", "--binaries", "--keep-openclaw", "--skip-sandbox-teardown", "--yes"],
               "a skipped teardown has no sandboxes to stop")
        expect(UninstallPlan.previewArguments(for: .wipeAll, options: options)
               == ["uninstall", "--all", "--binaries", "--keep-openclaw", "--skip-sandbox-teardown", "--dry-run"],
               "the preview of a choice never carries --yes")
        expect(UninstallPlan.previewArguments(for: .dryRun) == ["uninstall", "--dry-run"], "the preview previews itself")
    }

    private static func consequenceNamesWhatIsLost() {
        let keep = UninstallPlan.consequence(choice: .keepData, options: .init(), dataDirectory: "~/.defenseclaw")
        expect(keep.contains("keeps ~/.defenseclaw") && !keep.contains("cannot be undone"), "keep data says so")
        let wipe = UninstallPlan.consequence(choice: .wipeData, options: .init(), dataDirectory: "~/.defenseclaw")
        expect(wipe.contains("deletes ~/.defenseclaw") && wipe.contains("cannot be undone"), "wipe names the folder and that it is final")
        var options = UninstallOptions()
        options.stopSandboxes = true
        expect(UninstallPlan.consequence(choice: .wipeAll, options: options, dataDirectory: "~/.defenseclaw").contains("binaries")
               && UninstallPlan.consequence(choice: .wipeAll, options: options, dataDirectory: "~/.defenseclaw").contains("sandboxes are stopped"),
               "everything names the binaries and the sandboxes")
        expect(UninstallPlan.consequence(choice: .dryRun, options: options, dataDirectory: "x").contains("Nothing is changed"), "preview")
    }

    private static func rollbackVersionIsReadStrictly() {
        expect(UninstallPlan.rollbackVersion(fromVersionFile: "1.0.10\n") == "1.0.10", "a plain version")
        expect(UninstallPlan.rollbackVersion(fromVersionFile: "  1.0.12rc1  \nextra") == "1.0.12rc1", "first line, trimmed")
        expect(UninstallPlan.rollbackVersion(fromVersionFile: nil) == nil && UninstallPlan.rollbackVersion(fromVersionFile: "\n") == nil,
               "no file, no offer")
        expect(UninstallPlan.rollbackVersion(fromVersionFile: "v1.0.10") == nil
               && UninstallPlan.rollbackVersion(fromVersionFile: "1.0.10; rm -rf /") == nil
               && UninstallPlan.rollbackVersion(fromVersionFile: String(repeating: "1", count: 40)) == nil,
               "anything that is not a release version is not shown")
    }

    private static func agreesWithTheInstalledRuntime() {
        guard let raw = ProcessInfo.processInfo.environment["DEFENSECLAW_UNINSTALL_OPTIONS_JSON"],
              let data = raw.data(using: .utf8),
              let table = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]], !table.isEmpty else {
            print("  (installed-runtime comparison skipped: no table exported)")
            return
        }
        expect(Set(table.keys) == Set(UninstallChoice.allCases.map(\.rawValue)), "the runtime has the same four options")
        for choice in UninstallChoice.allCases {
            guard let row = table[choice.rawValue] else { continue }
            expect(choice.baseArguments == row["args"] as? [String], "argv of \(choice.rawValue)")
            expect(choice.displayName == row["display"] as? String, "display name of \(choice.rawValue)")
            expect(choice.label == row["label"] as? String, "label of \(choice.rawValue)")
        }
        print("  (compared \(table.count) uninstall options with the installed runtime)")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
