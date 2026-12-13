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

/// The LLM wizard's model suggestions against the installed runtime's own
/// catalog (commands/_llm_picker.py, tui/panels/setup.py llm_catalog_models).
@main
enum LLMModelCatalogTests {
    static func main() {
        parsesTheCatalogShape()
        lookupIsCaseInsensitiveAndPrefersTheInstance()
        malformedInputIsAnEmptyCatalog()
        findsTheCatalogInsideTheVenv()
        agreesWithTheInstalledRuntime()
        print("LLMModelCatalogTests passed")
    }

    private static let sample = """
    {"schema_version": 1, "providers": [
      {"name": "anthropic", "label": "Anthropic (Claude)", "kind": "cloud", "models": ["claude-opus-4-8", "claude-sonnet-4-6"]},
      {"name": "bedrock", "label": "AWS Bedrock", "regions": ["us-east-1", "eu-central-1"], "models": ["us.anthropic.claude-opus-4-8"]},
      {"name": "ollama", "label": "Ollama"},
      {"label": "no name"},
      {"name": "odd", "models": ["ok", 7, "", "bad\\u0007bell", "  spaced  "]}
    ]}
    """

    private static func parsesTheCatalogShape() {
        let catalog = LLMModelCatalog.parse(Data(sample.utf8))
        expect(catalog.providers.map(\.name) == ["anthropic", "bedrock", "ollama", "odd"], "a row without a name is skipped")
        expect(catalog.entry("anthropic")?.label == "Anthropic (Claude)", "label")
        expect(catalog.models(provider: "anthropic") == ["claude-opus-4-8", "claude-sonnet-4-6"], "models keep the runtime's order")
        expect(catalog.regions(provider: "bedrock") == ["us-east-1", "eu-central-1"], "regions")
        expect(catalog.models(provider: "ollama").isEmpty, "a local provider lists no models: free text")
        expect(catalog.models(provider: "odd") == ["ok", "spaced"], "non-strings, blanks and control characters are dropped")
    }

    private static func lookupIsCaseInsensitiveAndPrefersTheInstance() {
        let catalog = LLMModelCatalog.parse(Data(sample.utf8))
        expect(catalog.models(provider: " Anthropic ") == ["claude-opus-4-8", "claude-sonnet-4-6"], "catalog_entry lowercases and trims")
        expect(catalog.models(provider: "nope").isEmpty && catalog.models(provider: "").isEmpty, "unknown provider")
        let custom = [LLMModelCatalog.CustomInstance(name: "Corp-Gateway", models: ["corp-large", "corp-small"]),
                      LLMModelCatalog.CustomInstance(name: "empty", models: [])]
        expect(catalog.models(provider: "anthropic", instance: "corp-gateway", customInstances: custom) == ["corp-large", "corp-small"],
               "a custom instance's models win")
        expect(catalog.models(provider: "anthropic", instance: "empty", customInstances: custom) == ["claude-opus-4-8", "claude-sonnet-4-6"],
               "an instance with no models falls back to the provider")
        expect(catalog.models(provider: "anthropic", instance: "missing", customInstances: custom).count == 2, "unknown instance")
    }

    private static func malformedInputIsAnEmptyCatalog() {
        expect(LLMModelCatalog.parse(Data("not json".utf8)).providers.isEmpty, "not JSON")
        expect(LLMModelCatalog.parse(Data("[1,2]".utf8)).providers.isEmpty, "not an object")
        expect(LLMModelCatalog.parse(Data(#"{"providers": {"a": 1}}"#.utf8)).providers.isEmpty, "providers is not a list")
        expect(LLMModelCatalog.parse(Data(count: LLMModelCatalog.maximumBytes + 1)).providers.isEmpty, "oversized")
    }

    private static func findsTheCatalogInsideTheVenv() {
        let venv = URL(fileURLWithPath: "/tmp/home/.defenseclaw/.venv")
        expect(LLMModelCatalog.catalogURL(venv: venv, libraryEntries: ["python3.12"])?.path
               == "/tmp/home/.defenseclaw/.venv/lib/python3.12/site-packages/defenseclaw/_data/llm/model_catalog.json", "the wheel's resource")
        expect(LLMModelCatalog.catalogURL(venv: venv, libraryEntries: ["python3.9", "python3.12", "python3", "../x", "python3.12/../../etc"])?
               .path.contains("/lib/python3.12/") == true, "the newest interpreter directory; nothing that is not one")
        expect(LLMModelCatalog.catalogURL(venv: venv, libraryEntries: []) == nil, "no interpreter, no catalog")
    }

    /// DEFENSECLAW_LLM_CATALOG_JSON: {"path": ..., "models": {provider: [...]}}
    /// from the installed runtime's llm_catalog_models.
    private static func agreesWithTheInstalledRuntime() {
        guard let raw = ProcessInfo.processInfo.environment["DEFENSECLAW_LLM_CATALOG_JSON"],
              let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = root["path"] as? String, let expected = root["models"] as? [String: [String]], !expected.isEmpty,
              let file = FileManager.default.contents(atPath: path) else {
            print("  (installed-runtime comparison skipped: no catalog exported)")
            return
        }
        let catalog = LLMModelCatalog.parse(file)
        expect(Set(catalog.providers.map(\.name)) == Set(expected.keys), "the same providers as the runtime")
        for (provider, models) in expected {
            expect(catalog.models(provider: provider) == models, "models of \(provider)")
        }
        if let venv = root["venv"] as? String {
            expect(LLMModelCatalog.load(venv: URL(fileURLWithPath: venv)) == catalog, "load(venv:) finds the same file")
        }
        print("  (compared \(expected.count) providers with the installed runtime's model catalog)")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
