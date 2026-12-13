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

/// MiniYAML must read back both shapes the runtime writes: the Go writer and
/// the Python comment-preserving patcher (indented block sequences), and the
/// Python whole-document fallback, `yaml.safe_dump(default_flow_style=False)`
/// (config_writer.render_document) — indentless block sequences, folded plain
/// scalars, multi-line quoted scalars, escaped non-ASCII, and `null`.
@main
enum MiniYAMLParserTests {
    static func main() {
        indentlessSequencesKeepTheirSiblings()
        indentlessSequencesInsideSequenceItems()
        topLevelIndentlessSequence()
        indentedSequencesStillParse()
        foldedPlainScalarsAreRejoined()
        multiLineSingleQuotedScalar()
        doubleQuotedEscapesAreDecoded()
        nullIsUnsetButQuotedNullIsText()
        flowCollectionsAndCommentsStillParse()
        print("MiniYAMLParserTests passed")
    }

    private static func indentlessSequencesKeepTheirSiblings() {
        let root = MiniYAML.parse("""
            asset_policy:
              skill:
                denied:
                - name: evil
                  reason: operator
                allowed:
                - name: good
                registry_required: true
              mcp:
                denied: []
            gateway:
              api_port: 18970
            """)
        let denied = root["asset_policy.skill.denied"]?.sequence ?? []
        expect(denied.count == 1 && denied.first?.mapping?["name"]?.string == "evil", "indentless list of mappings is the key's list")
        expect(denied.first?.mapping?["reason"]?.string == "operator", "item keys after the first survive")
        expect(root["asset_policy.skill.allowed"]?.sequence?.first?.mapping?["name"]?.string == "good", "sibling list after the first survives")
        expect(root["asset_policy.skill.registry_required"]?.bool == true, "scalar sibling after the lists survives")
        expect(root["asset_policy.mcp.denied"]?.sequence?.isEmpty == true, "next mapping survives")
        expect(root["gateway.api_port"]?.int == 18970, "following top-level mapping survives")
    }

    private static func indentlessSequencesInsideSequenceItems() {
        let root = MiniYAML.parse("""
            registries:
              sources:
              - id: corp-skills
                kind: http_yaml
                tags:
                - a
                - b
                enabled: true
              - id: second
                enabled: false
            openshell:
              harnesses:
              - claudecode
              - codex
              egress:
                unblocked:
                - example.com
                allow: []
              pack: balanced
            """)
        let sources = root["registries.sources"]?.sequence ?? []
        expect(sources.count == 2, "two registry sources")
        expect(sources.first?.mapping?["tags"]?.sequence?.compactMap(\.string) == ["a", "b"], "nested indentless list inside an item")
        expect(sources.first?.mapping?["enabled"]?.bool == true, "key after the nested list survives")
        expect(sources.last?.mapping?["enabled"]?.bool == false, "second item parsed")
        expect(root["openshell.harnesses"]?.sequence?.compactMap(\.string) == ["claudecode", "codex"], "scalar list")
        expect(root["openshell.egress.unblocked"]?.sequence?.compactMap(\.string) == ["example.com"], "nested scalar list")
        expect(root["openshell.egress.allow"]?.sequence?.isEmpty == true, "empty flow list after an indentless list")
        expect(root["openshell.pack"]?.string == "balanced", "sibling after a nested mapping survives")
    }

    private static func topLevelIndentlessSequence() {
        let root = MiniYAML.parse("""
            webhooks:
            - name: slack-sec
              url: https://hooks.example.test/x
            - name: pager
              url: https://events.example.test/y
            guardrail:
              mode: action
            """)
        expect(root["webhooks"]?.sequence?.count == 2, "top-level indentless sequence")
        expect(root["guardrail.mode"]?.string == "action", "top-level key after the sequence survives")
    }

    private static func indentedSequencesStillParse() {
        let root = MiniYAML.parse("""
            ai_discovery:
              scan_roots:
                - '~'
                - /opt/models
              max_files_per_scan: 1000
            asset_policy:
              skill:
                denied:
                  - name: evil
                    reason: operator
                registry_required: true
            """)
        expect(root["ai_discovery.scan_roots"]?.sequence?.compactMap(\.string) == ["~", "/opt/models"], "Go-writer list")
        expect(root["ai_discovery.max_files_per_scan"]?.int == 1000, "sibling after an indented list")
        expect(root["asset_policy.skill.denied"]?.sequence?.first?.mapping?["reason"]?.string == "operator", "indented list of mappings")
        expect(root["asset_policy.skill.registry_required"]?.bool == true, "sibling after an indented list of mappings")
    }

    private static func foldedPlainScalarsAreRejoined() {
        let root = MiniYAML.parse("""
            guardrail:
              block_message: This request was blocked by DefenseClaw guardrail policy because
                it matched a corporate rule
              mode: observe
            """)
        expect(root["guardrail.block_message"]?.string
               == "This request was blocked by DefenseClaw guardrail policy because it matched a corporate rule",
               "PyYAML-folded plain scalar is rejoined")
        expect(root["guardrail.mode"]?.string == "observe", "key after the folded scalar survives")
    }

    private static func multiLineSingleQuotedScalar() {
        let root = MiniYAML.parse("""
            guardrail:
              block_message: 'line one

                line two, it''s quoted'
              mode: observe
            """)
        expect(root["guardrail.block_message"]?.string == "line one line two, it's quoted",
               "multi-line quoted scalar is folded and '' is one quote")
        expect(root["guardrail.mode"]?.string == "observe", "key after the quoted scalar survives")
    }

    private static func doubleQuotedEscapesAreDecoded() {
        let root = MiniYAML.parse("""
            llm:
              model: "caf\\xE9 \\u2014 \\U0001F600"
              path: "C:\\\\tmp"
              odd: "keep \\q as written"
            """)
        expect(root["llm.model"]?.string == "café — 😀", "\\x, \\u and \\U escapes are decoded")
        expect(root["llm.path"]?.string == "C:\\tmp", "an escaped backslash is one backslash")
        expect(root["llm.odd"]?.string == "keep \\q as written", "an undefined escape stays as written")
    }

    private static func nullIsUnsetButQuotedNullIsText() {
        let root = MiniYAML.parse("""
            openshell:
              yolo: null
              profile: ~
              pack: 'null'
            """)
        expect(root["openshell.yolo"]?.string == nil, "null reads as unset")
        expect(root["openshell.profile"]?.string == nil, "~ reads as unset")
        expect(root["openshell.pack"]?.string == "null", "quoted 'null' stays text")
    }

    private static func flowCollectionsAndCommentsStillParse() {
        let root = MiniYAML.parse("""
            observability: {}
            gateway:
              token_env: DEFENSECLAW_GATEWAY_TOKEN # resolved first
              host: 'prod # not a comment'
            list: [a, b]
            """)
        expect(root["observability"]?.mapping?.isEmpty == true, "empty flow mapping")
        expect(root["gateway.token_env"]?.string == "DEFENSECLAW_GATEWAY_TOKEN", "inline comment stripped")
        expect(root["gateway.host"]?.string == "prod # not a comment", "quoted hash kept")
        expect(root["list"]?.sequence?.compactMap(\.string) == ["a", "b"], "flow sequence")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
