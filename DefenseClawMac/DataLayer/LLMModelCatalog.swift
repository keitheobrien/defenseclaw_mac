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

// The LLM wizard's model suggestions (tui/panels/setup.py
// llm_catalog_models, commands/_llm_picker.py). The runtime ships its curated
// per-provider model ids as a JSON resource inside the wheel; reading that
// file from the installed runtime keeps the suggestions in step with the
// runtime the Mac is actually running. Suggestions only: any model id can
// still be typed.

import Foundation

struct LLMModelCatalog: Equatable, Sendable {
    struct Provider: Equatable, Sendable {
        var name: String
        var label: String
        var models: [String]
        var regions: [String]
    }

    /// A custom provider instance (config.yaml `llm_providers`, or the
    /// derived custom-providers.json overlay).
    struct CustomInstance: Equatable, Sendable {
        var name: String
        var models: [String]
    }

    var providers: [Provider] = []

    /// _llm_picker._CATALOG_RESOURCE, relative to the defenseclaw package.
    static let resourcePath = "_data/llm/model_catalog.json"

    /// A catalog larger than this is not the runtime's (it ships a few KB).
    static let maximumBytes = 1 << 20

    /// _llm_picker.load_catalog: a missing or malformed file is an empty
    /// catalog, and the picker falls back to free text.
    static func parse(_ data: Data) -> LLMModelCatalog {
        guard data.count <= maximumBytes,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["providers"] as? [Any] else { return LLMModelCatalog() }
        let providers: [Provider] = rows.compactMap { row in
            guard let entry = row as? [String: Any],
                  let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            return Provider(
                name: name,
                label: (entry["label"] as? String) ?? name,
                models: strings(entry["models"]),
                regions: strings(entry["regions"])
            )
        }
        return LLMModelCatalog(providers: providers)
    }

    /// _llm_picker.catalog_entry: by canonical name, case-insensitive.
    func entry(_ provider: String) -> Provider? {
        let target = provider.trimmingCharacters(in: .whitespaces).lowercased()
        guard !target.isEmpty else { return nil }
        return providers.first { $0.name.lowercased() == target }
    }

    /// llm_catalog_models: a custom instance's own models when it lists any,
    /// else the provider's curated ids.
    func models(provider: String, instance: String = "", customInstances: [CustomInstance] = []) -> [String] {
        let wanted = instance.trimmingCharacters(in: .whitespaces).lowercased()
        if !wanted.isEmpty,
           let custom = customInstances.first(where: { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == wanted }),
           !custom.models.isEmpty {
            return custom.models
        }
        return entry(provider)?.models ?? []
    }

    /// _llm_catalog_regions.
    func regions(provider: String) -> [String] { entry(provider)?.regions ?? [] }

    /// Where the installed runtime keeps the catalog: the defenseclaw
    /// package inside the venv's site-packages. `libraryEntries` is the
    /// listing of <venv>/lib, so the lookup itself stays a pure function.
    static func catalogURL(venv: URL, libraryEntries: [String]) -> URL? {
        let pythons = libraryEntries
            .filter { $0.range(of: #"^python3\.[0-9]{1,2}$"#, options: .regularExpression) != nil }
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        guard let python = pythons.first else { return nil }
        return venv.appendingPathComponent("lib/\(python)/site-packages/defenseclaw/\(resourcePath)", isDirectory: false)
    }

    /// Read-only load from the installed runtime; empty when there is none.
    static func load(venv: URL) -> LLMModelCatalog {
        let library = venv.appendingPathComponent("lib", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
        guard let url = catalogURL(venv: venv, libraryEntries: entries),
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size <= maximumBytes, let data = try? Data(contentsOf: url) else { return LLMModelCatalog() }
        return parse(data)
    }

    private static func strings(_ value: Any?) -> [String] {
        ((value as? [Any]) ?? []).compactMap { item in
            guard let text = item as? String else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            // A model id is shown and offered as a value: keep it printable.
            guard !trimmed.isEmpty, trimmed.count <= 200,
                  trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { return nil }
            return trimmed
        }
    }
}
