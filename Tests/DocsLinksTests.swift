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

/// The documentation links against the docs site's own source and the app's
/// own lists. script/test_docs_links.sh exports:
/// - DEFENSECLAW_DOCS_INDEX_JSON: every page's title and anchors
///   (script/docs_anchors.py over docs-site/content/docs), and with
///   DEFENSECLAW_DOCS_LIVE=1 the published pages' heading ids as well;
/// - DEFENSECLAW_APP_SURFACES_JSON: PanelID cases, wizard ids, connector ids
///   read from the app's sources, and the installed runtime's config
///   section names.
@main
enum DocsLinksTests {
    static func main() {
        urlsAreTheSitesOwn()
        commandsLinkToTheirReference()
        onlyDocsURLsBecomeLinks()
        runtimeVersionGate()
        everyLinkExistsOnTheDocsSite()
        everySurfaceHasATopic()
        print("DocsLinksTests passed")
    }

    private static func urlsAreTheSitesOwn() {
        expect(DocsLinks.home.url.absoluteString == "https://cisco-ai-defense.github.io/defenseclaw/docs/", "home page")
        expect(DocsLinks.topic(.gatewayDown).url.absoluteString
               == "https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/setup-problems/#gateway-down", "a section")
        expect(DocsLinks.panel("sandboxes").url.absoluteString.hasSuffix("/docs/sandboxes/"), "panels")
        expect(DocsLinks.panel("no-such-panel") == DocsLinks.home, "an unknown panel opens the home page")
        expect(DocsLinks.wizard("connector", values: ["connector": "codex"]).path == "connectors/codex/",
               "the Connector wizard follows the chosen connector")
        expect(DocsLinks.wizard("connector", values: ["connector": "../evil"]).path == "connectors/switching-connectors/",
               "a name outside the connector list is never part of a URL")
        expect(DocsLinks.connector(" ClaudeCode ")?.path == "connectors/claudecode/", "connector ids are matched loosely")
        expect(DocsLinks.connector("windsurf") == nil, "a connector with no page has no link")
        expect(DocsLinks.configSection("Firewall").path == "reference/configuration/", "unknown sections fall back")
        expect(DocsLinks.configSection("Inspect LLM (legacy - read-only)").path == "get-started/unified-llm-key/", "legacy section")
        expect(DocsLinks.settingsPane("monitoring") == DocsLinks.home, "a pane with no page opens the home page")
        expect(DocsLinks.registered.allSatisfy { $0.anchor.map { !$0.hasPrefix("scenario-") } ?? true },
               "no React-generated anchor is ever linked")
        expect(DocsLinks.registered.allSatisfy { $0.path.isEmpty || $0.path.hasSuffix("/") },
               "paths keep the site's trailing slash")
    }

    private static func commandsLinkToTheirReference() {
        func link(_ binary: String, _ arguments: String...) -> String? {
            DocsLinks.command(binary: binary, arguments: arguments).map { $0.path + ($0.anchor.map { "#" + $0 } ?? "") }
        }
        expect(link("defenseclaw", "setup", "guardrail", "--mode", "action") == "reference/setup-guardrail/", "setup guardrail")
        expect(link("defenseclaw", "setup", "splunk", "--enterprise") == "reference/setup-commands/", "other setup")
        expect(link("/Users/x/.local/bin/defenseclaw", "doctor") == "reference/cli/#doctor", "a full binary path")
        expect(link("defenseclaw", "sandbox", "policy", "show", "--sandbox", "box") == "reference/sandbox-cli/#sandbox-policy-show",
               "the deepest documented sandbox subcommand")
        expect(link("defenseclaw", "sandbox", "run", "claude") == "reference/sandbox-cli/#sandbox-run",
               "an argument value is never read as a subcommand")
        expect(link("defenseclaw", "sandbox", "frobnicate") == "reference/sandbox-cli/", "an unknown sandbox subcommand")
        expect(link("defenseclaw", "agent", "discovery", "runtime", "enable", "--yes") == "ai-discovery/runtime/", "runtime planes")
        expect(link("defenseclaw", "agent", "discovery", "enable") == "ai-discovery/", "discovery")
        expect(link("defenseclaw", "rollback", "--yes") == "get-started/upgrade/#rollback", "rollback")
        expect(link("defenseclaw", "--help") == nil && link("defenseclaw", "status") == nil, "no topic, no link")
        expect(link("defenseclaw-gateway", "restart") == "reference/cli/#gateway-daemon", "gateway")
        expect(link("/bin/ln", "-s", "a", "b") == nil, "file operations have no reference")
    }

    private static func onlyDocsURLsBecomeLinks() {
        func links(_ text: String) -> [String] { DocsLinks.linkRanges(in: text).map { String(text[$0.range]) } }
        let notice = "Windsurf is now Devin (https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/upgrade/#renamed-and-removed-connectors)."
        expect(links(notice) == ["https://cisco-ai-defense.github.io/defenseclaw/docs/get-started/upgrade/#renamed-and-removed-connectors"],
               "a runtime notice's link, without the closing parenthesis")
        expect(links("See https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/tool-results/#local-semantic-detector.")
               == ["https://cisco-ai-defense.github.io/defenseclaw/docs/guardrail/tool-results/#local-semantic-detector"],
               "trailing punctuation is not part of the link")
        expect(links("a https://cisco-ai-defense.github.io/defenseclaw/docs/ b https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/").count == 2,
               "several links")
        for hostile in [
            "https://evil.example/defenseclaw/docs/",
            "https://cisco-ai-defense.github.io.evil.example/defenseclaw/docs/",
            "https://cisco-ai-defense.github.io@evil.example/defenseclaw/docs/",
            "http://cisco-ai-defense.github.io/defenseclaw/docs/",
            "https://cisco-ai-defense.github.io/other-project/",
            "https://cisco-ai-defense.github.io/defenseclaw/../other/",
        ] {
            expect(links("x \(hostile) y").isEmpty, "never a link: \(hostile)")
        }
        expect(DocsLinks.linkableURL("https://cisco-ai-defense.github.io:8443/defenseclaw/docs/") == nil, "a port")
        expect(DocsLinks.linkableURL("https://cisco-ai-defense.github.io/defenseclaw/docs/?next=https://evil.example") == nil, "a query")
        expect(DocsLinks.linkableURL("https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/#vault") != nil, "a docs URL")
        expect(links("no links here").isEmpty, "plain text")
    }

    private static func runtimeVersionGate() {
        expect(DocsLinks.applies(toRuntimeVersion: "1.0.13") && DocsLinks.applies(toRuntimeVersion: "2.1.0"), "1.x and later")
        expect(!DocsLinks.applies(toRuntimeVersion: "0.8.10"), "0.x runtimes work differently from the documented release")
        expect(DocsLinks.applies(toRuntimeVersion: nil), "no runtime yet: first-run help still shows")
    }

    /// Every page, anchor and title the app links, in the docs site's source
    /// (and, with DEFENSECLAW_DOCS_LIVE=1, on the published site).
    private static func everyLinkExistsOnTheDocsSite() {
        guard let index = environmentJSON("DEFENSECLAW_DOCS_INDEX_JSON"),
              let pages = index["pages"] as? [String: [String: Any]], !pages.isEmpty else {
            print("  (docs-site comparison skipped: no docs source exported)")
            return
        }
        let live = index["live"] as? [String: [String]]
        for link in DocsLinks.registered {
            let label = link.path + (link.anchor.map { "#" + $0 } ?? "")
            guard let page = pages[link.path] else {
                expect(false, "docs page \(label) exists")
                continue
            }
            if let anchor = link.anchor {
                expect((page["anchors"] as? [String] ?? []).contains(anchor), "section \(label) exists")
                if let live, let ids = live[link.path] {
                    expect(ids.contains(anchor), "section \(label) exists on the published site")
                }
            }
            expect(link.title == page["title"] as? String,
                   "title of \(link.path): app \"\(link.title)\", docs \"\(page["title"] ?? "?")\"")
        }
        let distinct = Set(DocsLinks.registered.map(\.path)).count
        print("  (checked \(DocsLinks.registered.count) links on \(distinct) pages against the docs source"
              + (live == nil ? ")" : " and the published site)"))
    }

    /// Every panel, wizard and connector the app has, and every config
    /// section the installed runtime has, gets a topic of its own.
    private static func everySurfaceHasATopic() {
        guard let surfaces = environmentJSON("DEFENSECLAW_APP_SURFACES_JSON") else {
            print("  (surface coverage skipped: no surfaces exported)")
            return
        }
        let panels = surfaces["panels"] as? [String] ?? []
        let wizards = surfaces["wizards"] as? [String] ?? []
        let connectors = surfaces["connectors"] as? [String] ?? []
        expect(!panels.isEmpty && !wizards.isEmpty && !connectors.isEmpty, "the app's lists were read")
        for panel in panels { expect(DocsLinks.panels[panel] != nil, "panel .\(panel) has a help topic") }
        for wizard in wizards { expect(DocsLinks.wizards[wizard] != nil, "wizard \(wizard) has a help topic") }
        for connector in connectors { expect(DocsLinks.connector(connector) != nil, "connector \(connector) has a page") }
        for view in surfaces["policy_views"] as? [String] ?? [] {
            expect(DocsLinks.policyViews[view] != nil, "Policies view \(view) has a help topic")
        }
        // Sections the docs do not cover keep the configuration reference.
        let uncovered: Set<String> = ["Firewall"]
        let sections = surfaces["config_sections"] as? [String] ?? []
        for section in sections where !section.hasPrefix("Inspect LLM") && !uncovered.contains(section) {
            expect(DocsLinks.configSections[section] != nil, "config section \"\(section)\" has a help topic")
        }
        print("  (\(panels.count) panels, \(wizards.count) wizards, \(connectors.count) connectors, "
              + (sections.isEmpty ? "no runtime config sections)" : "\(sections.count) runtime config sections)"))
    }

    private static func environmentJSON(_ name: String) -> [String: Any]? {
        guard let raw = ProcessInfo.processInfo.environment[name], let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
