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

// The config.yaml side of SandboxConfigKeys: reading a sandbox setting out of
// a parsed document (YAMLNode) of either config_version. Kept apart from the
// pure key table so model harnesses compile without the config parser.

import Foundation

extension SandboxConfigKeys {
    /// document_config_version: the config_version a parsed document
    /// declares, or 0 when it declares none an integer can hold.
    static func documentConfigVersion(_ document: YAMLNode?) -> Int {
        guard let text = document?["config_version"]?.string else { return 0 }
        return Int(text.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    /// sandbox_version_shape_error: the sandbox block the document's
    /// config_version does not read, as the runtime's refusal text, or nil.
    /// A config_version 8/9 file reads `openshell:`; a config_version 10
    /// file reads `sandbox:`. The loaders refuse the other block, so no
    /// reader should use a value from it.
    static func versionShapeError(_ document: YAMLNode?) -> String? {
        guard let document, let top = document.mapping,
              let versionText = document["config_version"]?.string,
              let version = Int(versionText), version >= 8 else { return nil }
        let enterprise = document["enterprise"]?.mapping ?? [:]
        if version < configVersionV10 {
            if top[sandboxKey] != nil { return blockBeforeV10Message(version: version, enterprise: false) }
            if enterprise[sandboxKey] != nil { return blockBeforeV10Message(version: version, enterprise: true) }
            return nil
        }
        let retired = "a retired configuration key is not accepted in config_version 10"
        if top[legacySandboxKey] != nil {
            return retired + "; move its keys under sandbox (the OpenShell-only keys under sandbox.openshell); "
                + "`defenseclaw config migrate` does this for a config_version 9 file"
        }
        if enterprise[legacySandboxKey] != nil {
            return retired + "; use " + enterpriseSandboxOpenShellKey
        }
        return nil
    }
}

extension YAMLNode {
    /// The node of the sandbox setting `path`, named in its config_version
    /// 10 spelling (`sandbox.enabled`, `sandbox.openshell.binary`,
    /// `enterprise.sandbox.openshell…`), read from wherever this document's
    /// config_version keeps it. nil when the key is unset, when the
    /// document's version has no place for it, or when the document holds
    /// the block its version does not read (the runtime refuses that file).
    func sandboxValue(_ path: String) -> YAMLNode? {
        guard SandboxConfigKeys.versionShapeError(self) == nil,
              let key = SandboxConfigKeys.key(
                  forConfigVersion: SandboxConfigKeys.documentConfigVersion(self), path
              )
        else { return nil }
        return self[key]
    }
}

extension YAMLNode {
    /// The node of a config-editor catalog key, whichever runtime named it:
    /// a sandbox key (`openshell.*` from a 1.0.11 catalog, `sandbox.*` from
    /// 1.0.12+) is read from the block this document's config_version keeps
    /// it in; any other key is a plain path.
    func catalogValue(_ key: String) -> YAMLNode? {
        let canonical = SandboxConfigKeys.canonical(key)
        let sandbox = canonical.hasPrefix(SandboxConfigKeys.sandboxKey + ".")
            || canonical.hasPrefix("enterprise." + SandboxConfigKeys.sandboxKey + ".")
        return sandbox ? sandboxValue(canonical) : self[key]
    }
}
