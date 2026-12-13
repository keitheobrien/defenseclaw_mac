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

// A new sandboxed run and the "sandboxed by default" shell wrappers, as the
// TUI's Sandboxes panel offers them: ports of
// cli/defenseclaw/tui/screens/sandbox_launch.py (SandboxLaunchValues.build,
// launch_folder_problem, harness_choices), of the harness table in
// tui/services/sandbox_state.py (SANDBOX_HARNESS_SPECS, resolve_harness,
// harness_command) and of sandbox_panel._sandbox_wrappers_menu.
//
// A harness session needs a terminal, so the app never starts a run: the
// launch here is the exact `defenseclaw sandbox run …` command line for the
// user to paste. Every word that could come from the daemon's JSON or from
// config.yaml (harness, backend, profile) passes a static table first.

import Foundation

/// One harness the Go tree runs (harness.Names()): its connector name, its
/// display name and the command a user types.
struct SandboxHarness: Sendable, Hashable, Identifiable {
    var name: String
    var label: String
    var command: String

    var id: String { name }

    /// sandbox_state.SANDBOX_HARNESS_SPECS: Claude Code and Codex, setup's
    /// defaults, first. One table for the launcher, the Sandbox wizard and
    /// the config editor (SandboxHarnessCatalog).
    static let specs: [SandboxHarness] = SandboxHarnessCatalog.specs.map {
        SandboxHarness(name: $0.name, label: $0.label, command: $0.command)
    }

    /// sandboxcli.defaultHarnesses: the harnesses when `sandbox.harnesses`
    /// is empty.
    static let defaultNames = SandboxHarnessCatalog.defaults

    static func named(_ name: String) -> SandboxHarness? {
        specs.first { $0.name == name }
    }

    /// sandbox_state.resolve_harness: the harness a name means, as
    /// sandboxcli.ResolveHarness reads it — its name (`claude-code`
    /// normalized), its command or its display name, in any case — or nil.
    static func resolve(_ name: String) -> SandboxHarness? {
        let text = name.trimmingCharacters(in: .whitespaces).lowercased()
        let canonical = ["claude-code": "claudecode", "claude_code": "claudecode"][text] ?? text
        if let known = named(canonical) { return known }
        return specs.first { spec in
            let display = spec.label.lowercased()
            return [spec.command, display, display.replacingOccurrences(of: " ", with: "")].contains(text)
        }
    }

    /// sandbox_state.harness_command: the command a harness runs as
    /// (`claudecode` → `claude`); a name the table does not know as is.
    static func command(_ name: String) -> String {
        named(name)?.command ?? name
    }

    /// sandbox_launch.harness_choices: the harnesses to offer — the
    /// configured ones (`sandbox.harnesses`) first, then the rest, filtered
    /// by the organization's allowlist (`sandbox.admin.allowed_harnesses`).
    /// Empty when the organization allows none of them.
    static func choices(configured: [String], allowed: [String] = []) -> [SandboxHarness] {
        var names = configured.filter { named($0) != nil }
        if names.isEmpty { names = specs.map(\.name) }
        for spec in specs where !names.contains(spec.name) { names.append(spec.name) }
        if !allowed.isEmpty { names = names.filter(allowed.contains) }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }.compactMap(named)
    }
}

/// A validated run: the argv after `defenseclaw`, and its working folder.
struct SandboxLaunch: Sendable, Hashable {
    var arguments: [String]
    var folder: String
    var display: String

    /// The command line to paste in a terminal: `cd FOLDER && PROGRAM …`,
    /// every word shell-quoted. `program` is the words that start the CLI
    /// (`defenseclaw`, or `env DEFENSECLAW_HOME=… /path/to/defenseclaw` for
    /// an installation that is not the shell's default). The text is for
    /// the clipboard only; the app never executes it.
    func terminalCommand(program: [String] = ["defenseclaw"], quote: (String) -> String) -> String {
        "cd " + quote(folder) + " && " + (program + arguments).map(quote).joined(separator: " ")
    }
}

/// Why the launch form cannot build a run (sandbox_launch.SandboxLaunchError).
struct SandboxLaunchError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }

    /// The message as the form shows it: capitalized, with a full stop
    /// (SandboxLaunchScreen.action_submit).
    var sentence: String { message.prefix(1).uppercased() + message.dropFirst() + "." }
}

/// What the launch form holds (sandbox_launch.SandboxLaunchValues).
struct SandboxLaunchValues: Sendable, Hashable {
    static let profiles = ["open", "balanced", "strict"]
    /// The profile picker's first entry: no --profile.
    static let packDefault = "(pack default)"

    var harness = "claudecode"
    var folder = ""
    var name = ""
    var copy = false
    var safe = false
    var profile = ""
    /// The backend picked on the form; empty keeps the configured one (the
    /// argv then has no --backend).
    var backend = ""

    /// SandboxLaunchValues.build: `sandbox run COMMAND [--name N] [--copy]
    /// [--safe] [--profile P] [--backend B]`, to run in the project folder.
    /// The TUI trusts its own pickers; the Mac checks each picked word
    /// against the static tables again, because harness and backend names
    /// reach the form from config.yaml and the daemon's JSON.
    func build() throws -> SandboxLaunch {
        let harnessName = harness.trimmingCharacters(in: .whitespaces)
        guard !harnessName.isEmpty else { throw SandboxLaunchError(message: "choose a harness") }
        guard let spec = SandboxHarness.named(harnessName) else {
            throw SandboxLaunchError(message: "unknown harness '\(SandboxText.safe(harnessName, limit: 64))'")
        }
        let typed = folder.trimmingCharacters(in: .whitespaces)
        let problem = SandboxLaunchFolder.problem(typed)
        guard problem.isEmpty else { throw SandboxLaunchError(message: problem) }
        let path = SandboxLaunchFolder.absolutePath(typed)
        var arguments = ["sandbox", "run", spec.command]
        let runName = name.trimmingCharacters(in: .whitespaces)
        if !runName.isEmpty {
            if let problem = Self.nameProblem(runName) { throw SandboxLaunchError(message: problem) }
            arguments += ["--name", runName]
        }
        if copy { arguments.append("--copy") }
        if safe { arguments.append("--safe") }
        let picked = profile.trimmingCharacters(in: .whitespaces)
        if !picked.isEmpty, picked != Self.packDefault {
            guard Self.profiles.contains(picked) else {
                throw SandboxLaunchError(message: "unknown profile '\(SandboxText.safe(picked, limit: 64))'")
            }
            arguments += ["--profile", picked]
        }
        let pickedBackend = backend.trimmingCharacters(in: .whitespaces)
        if !pickedBackend.isEmpty {
            guard SandboxBackend.lookup(pickedBackend) != nil else {
                throw SandboxLaunchError(message: "unknown sandbox backend '\(SandboxText.safe(pickedBackend, limit: 64))'")
            }
            arguments += ["--backend", pickedBackend]
        }
        return SandboxLaunch(arguments: arguments, folder: path, display: "sandbox run \(spec.command) in \(path)")
    }

    /// Why `--name` would be refused, or nil: `sandbox run --name` takes a
    /// name of "at most 19 lowercase letters, digits and '-'"
    /// (openshell.ValidNewSandboxName: sandboxname.Valid, and OpenShell's
    /// 19-character limit). Checked here so the name cannot be read as a
    /// flag either.
    static func nameProblem(_ name: String) -> String? {
        guard SandboxCommands.validName(name), name.count <= 19 else {
            return "a sandbox name has at most 19 lowercase letters, digits and '-', and starts and ends with a letter or digit"
        }
        return nil
    }

    /// The backend the form's picker chose, as the argv wants it: "" when
    /// it is the configured one, the first (SandboxLaunchScreen._picked_backend).
    static func pickedBackend(_ picked: String, choices: [String]) -> String {
        guard let first = choices.first, picked != first, choices.contains(picked) else { return "" }
        return picked
    }

    /// The backends the picker offers: sandbox_state.launch_backends,
    /// limited to the backends this build has a name for. The list comes
    /// from the daemon's status, and a picked name becomes `--backend NAME`.
    /// The picker shows only with more than one (SandboxLaunchScreen).
    static func backendChoices(_ status: SandboxStatus) -> [String] {
        let known = SandboxBackend.launchChoices(status).filter { SandboxBackend.lookup($0) != nil }
        return known.count > 1 ? known : []
    }
}

/// The launch form's project folder (sandbox_launch.launch_folder_problem).
enum SandboxLaunchFolder {
    /// os.path.abspath(os.path.expanduser(folder)) for a typed folder. The
    /// app has no working folder of its own, so a relative path stays as
    /// typed (and `problem` refuses it).
    static func absolutePath(_ folder: String) -> String {
        let expanded = (folder as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return expanded }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    /// Why a run would refuse `folder`, in Go's words
    /// (workspace.ValidateSource), or "". The daemon checks again (and more:
    /// system and credential folders); this keeps the common mistakes in
    /// the form. `home` is the user's home folder (injected for tests).
    static func problem(_ folder: String, home: String = NSHomeDirectory()) -> String {
        let typed = folder.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty { return "choose a project folder" }
        let path = absolutePath(typed)
        guard path.hasPrefix("/") else { return "\(typed) is not a full path (start it with / or ~)" }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return "\(path) is not a folder"
        }
        let real = SandboxFormat.realPath(path)
        let refusing = "refusing to share \(real) with a sandbox: "
        if real == "/" || real.filter({ $0 == "/" }).count < 2 {
            return refusing + "it is a top-level system directory"
        }
        let realHome = home.isEmpty ? "" : SandboxFormat.realPath(home)
        if !realHome.isEmpty, real == realHome {
            return refusing + "it is your home directory (launch from a project folder inside it)"
        }
        if !realHome.isEmpty, within(realHome, real) {
            return refusing + "it contains your home directory"
        }
        return ""
    }

    /// sandbox_launch._within: `path` is `root` or inside it.
    static func within(_ path: String, _ root: String) -> Bool {
        var base = root
        while base.count > 1, base.hasSuffix("/") { base.removeLast() }
        return path == base || path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }
}

/// "Sandboxed by default": the shell wrapper that makes a harness command
/// run in a sandbox (a marked block in the shell rc), per harness
/// (sandbox_panel._sandbox_wrappers_menu and the header's
/// "sandboxed by default: claude on · codex off" line).
enum SandboxWrappers {
    struct Item: Sendable, Hashable, Identifiable {
        /// The harness as config.yaml names it.
        var name: String
        /// The command the wrapper covers; "" for a name no harness has.
        var command: String
        var on: Bool
        var id: String { name }
    }

    /// The menu's subtitle (ActionMenuScreen subtitle).
    static let subtitle = "A marked block in your shell rc makes the command run sandboxed "
        + "(DEFENSECLAW_NO_SANDBOX=1 bypasses once)."

    /// One item per configured harness (`sandbox.harnesses`, else setup's
    /// defaults), on when `sandbox.wrappers` lists it.
    static func items(harnesses: [String], wrappers: [String]) -> [Item] {
        let names = harnesses.isEmpty ? SandboxHarness.defaultNames : harnesses
        let wrapped = Set(wrappers.map { SandboxHarness.resolve($0)?.name ?? $0 })
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }.map { name in
            let spec = SandboxHarness.resolve(name)
            return Item(name: name, command: spec?.command ?? "", on: wrapped.contains(spec?.name ?? name))
        }
    }

    /// The header's line, or "" when config.yaml names neither harnesses
    /// nor wrappers (the TUI shows it only then).
    static func summary(harnesses: [String], wrappers: [String]) -> String {
        guard !harnesses.isEmpty || !wrappers.isEmpty else { return "" }
        let words = items(harnesses: harnesses, wrappers: wrappers).map { item in
            "\(item.command.isEmpty ? SandboxText.safe(item.name, limit: 64) : item.command) \(item.on ? "on" : "off")"
        }
        return "Sandboxed by default: " + words.joined(separator: " · ")
    }

    /// Why a wrapper cannot be turned on now, or "": a wrapper runs
    /// `sandbox run`, so while sandboxes cannot run the plain command would
    /// fail in every new shell, and `sandbox enable` refuses. Turning one
    /// off is always allowed.
    static func enableBlocked(state: String, offHint: String) -> String {
        switch state {
        case "off": return offHint
        case "unavailable": return "Sandboxes are unavailable; see: defenseclaw sandbox doctor"
        // Before the first snapshot the state is unknown; offering "Turn
        // on" then ran an enable the command refused (GAP-1371).
        case "waiting": return "Sandbox status is still loading; try again in a moment"
        case "unreachable": return "The DefenseClaw daemon is not answering; check: defenseclaw sandbox doctor"
        default: return ""
        }
    }

    /// `defenseclaw sandbox enable|disable COMMAND` for an item, or nil
    /// when its name is no harness this build knows: the word comes from
    /// config.yaml, so only a command of the static table reaches the argv.
    static func arguments(for item: Item, enable: Bool) -> [String]? {
        guard let spec = SandboxHarness.resolve(item.name), spec.command == item.command else { return nil }
        return ["sandbox", enable ? "enable" : "disable", spec.command]
    }

    /// The menu item's hint ("Turn on: defenseclaw sandbox enable claude").
    static func hint(for item: Item, blocked: String) -> String {
        guard !item.command.isEmpty else { return "\(SandboxText.safe(item.name, limit: 64)) is not a harness this DefenseClaw runs" }
        if !blocked.isEmpty, !item.on { return blocked }
        return "Turn \(item.on ? "off" : "on"): defenseclaw sandbox \(item.on ? "disable" : "enable") \(item.command)"
    }
}
