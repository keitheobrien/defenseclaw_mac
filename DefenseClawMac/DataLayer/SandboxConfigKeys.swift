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

// The sandbox key table: a port of cli/defenseclaw/sandbox_keys.py (itself a
// mirror of internal/config/sandbox_keys.go).
//
// Runtime 1.0.12 moved the sandbox settings from the `openshell:` block to one
// `sandbox:` model for every backend. The runtime's in-memory model, its
// setup catalog, `apply_config_field` and `config set` all name keys in the
// config_version 10 shape (`sandbox.*`, with the OpenShell-only keys under
// `sandbox.openshell.*`). A config_version 9 file (what `init` and upgrades
// still write) keeps them under `openshell:`, so every reader of config.yaml
// maps a key through this table instead of spelling a block by hand.

import Foundation

enum SandboxConfigKeys {
    static let configVersionV10 = 10

    static let sandboxKey = "sandbox"
    /// The keys only the OpenShell backend reads.
    static let sandboxOpenShellKey = "sandbox.openshell"
    /// The managed OpenShell provisioning block (config_version 10).
    static let enterpriseSandboxOpenShellKey = "enterprise.sandbox.openshell"
    /// The block config_version 9 and older kept the sandbox keys in.
    static let legacySandboxKey = "openshell"
    /// `enterprise.sandbox.openshell` before config_version 10.
    static let legacyEnterpriseOpenShellKey = "enterprise.openshell"

    /// The children of a config_version 9 `openshell:` block that
    /// config_version 10 keeps directly under `sandbox:` because every
    /// backend reads them (sandbox_keys.SANDBOX_SHARED_KEYS). Every other
    /// child moves to `sandbox.openshell`.
    static let sharedKeys: Set<String> = [
        "enabled", "ingress_port", "pack", "pack_dir", "profile", "yolo", "llm",
        "workdir", "egress", "approvals", "vault", "resources", "harnesses",
        "wrappers", "mcp", "admin",
    ]

    /// The config_version 10 `sandbox.openshell` children
    /// (sandbox_keys.SANDBOX_OPENSHELL_ONLY_KEYS).
    static let openShellOnlyKeys = [
        "binary", "gateway", "egress_port", "keep_headless", "image",
        "token_delivery", "trusted_ca_bundle", "upstream_telemetry",
    ]

    /// sandbox_key_v9: the config_version 9 spelling of a config_version 10
    /// key path. A path outside the sandbox blocks is returned unchanged; nil
    /// for a path config_version 9 cannot hold (`sandbox.backend`, a whole
    /// `sandbox` or `sandbox.openshell` block, `enterprise.sandbox`).
    static func v9(_ path: String) -> String? {
        if [sandboxKey, sandboxOpenShellKey, "enterprise.sandbox"].contains(path) { return nil }
        if path.hasPrefix(sandboxOpenShellKey + ".") {
            return legacySandboxKey + path.dropFirst(sandboxOpenShellKey.count)
        }
        if path.hasPrefix(sandboxKey + ".") {
            let rest = String(path.dropFirst(sandboxKey.count + 1))
            let head = rest.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            guard sharedKeys.contains(head) else { return nil }
            return legacySandboxKey + "." + rest
        }
        if path == enterpriseSandboxOpenShellKey || path.hasPrefix(enterpriseSandboxOpenShellKey + ".") {
            return legacyEnterpriseOpenShellKey + path.dropFirst(enterpriseSandboxOpenShellKey.count)
        }
        if path.hasPrefix("enterprise.sandbox.") { return nil }
        return path
    }

    /// sandbox_key_v10: the config_version 10 spelling of a config_version 9
    /// key path. A path outside the old blocks is returned unchanged; nil for
    /// the whole `openshell` block, whose children split between `sandbox`
    /// and `sandbox.openshell`.
    static func v10(_ path: String) -> String? {
        if path == legacySandboxKey { return nil }
        if path.hasPrefix(legacySandboxKey + ".") {
            let rest = String(path.dropFirst(legacySandboxKey.count + 1))
            let head = rest.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return (sharedKeys.contains(head) ? sandboxKey : sandboxOpenShellKey) + "." + rest
        }
        if path == legacyEnterpriseOpenShellKey || path.hasPrefix(legacyEnterpriseOpenShellKey + ".") {
            return enterpriseSandboxOpenShellKey + path.dropFirst(legacyEnterpriseOpenShellKey.count)
        }
        return path
    }

    /// sandbox_key_for: the spelling of the config_version 10 `path` in a
    /// document of `configVersion`, or nil when that version has no place
    /// for it.
    static func key(forConfigVersion configVersion: Int, _ path: String) -> String? {
        configVersion >= configVersionV10 ? path : v9(path)
    }

    /// sandbox_display_key: the key as the user's file of that version
    /// spells it, or the config_version 10 key when the older version has no
    /// spelling for it.
    static func displayKey(configVersion: Int, _ path: String) -> String {
        key(forConfigVersion: configVersion, path) ?? path
    }

    /// Whether the installed runtime names sandbox keys in the
    /// config_version 10 shape (setup catalog keys, `apply_config_field`,
    /// `config set`). The move landed in 1.0.12; an unknown version is taken
    /// as current, because the app tracks the latest runtime.
    static func runtimeUsesSandboxNamespace(_ runtimeVersion: String?) -> Bool {
        guard let runtimeVersion else { return true }
        let components = runtimeVersion.split(separator: ".", omittingEmptySubsequences: false)
        let parts = components.prefix(3).map { Int($0.prefix { $0.isNumber }) ?? 0 }
        guard parts.count == 3 else { return true }
        return !parts.lexicographicallyPrecedes([1, 0, 12])
    }

    /// The name to hand the installed runtime's own tooling for the
    /// config_version 10 `path`: unchanged from 1.0.12, the `openshell.*`
    /// spelling before it (nil when that runtime has no such key).
    static func runtimeKey(_ path: String, runtimeVersion: String?) -> String? {
        runtimeUsesSandboxNamespace(runtimeVersion) ? path : v9(path)
    }

    /// `path` (either spelling) in the config_version 10 shape, so one rule
    /// covers a catalog key from any runtime.
    static func canonical(_ path: String) -> String {
        v10(path) ?? path
    }

    /// Whether `path` (either spelling) is a sandbox setting.
    static func isSandboxKey(_ path: String) -> Bool {
        let key = canonical(path)
        return key == sandboxKey || key.hasPrefix(sandboxKey + ".")
    }

    /// sandbox_block_before_v10_message.
    static func blockBeforeV10Message(version: Int, enterprise: Bool) -> String {
        let block = enterprise ? "enterprise." + sandboxKey : sandboxKey
        let legacy = enterprise ? legacyEnterpriseOpenShellKey : legacySandboxKey
        return "config_version \(version) files keep the sandbox settings under `\(legacy):`, not `\(block):`; "
            + "move them there, or run `defenseclaw config migrate` to move config.yaml to config_version "
            + "\(configVersionV10), which reads `\(block):`"
    }
}
