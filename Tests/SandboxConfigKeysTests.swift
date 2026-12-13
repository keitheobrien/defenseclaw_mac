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

/// The sandbox key table must agree with the runtime's sandbox_keys.py: the
/// script feeds every expectation below from the installed runtime when one
/// is available (see script/test_sandbox_config_keys.sh).
@main
enum SandboxConfigKeysTests {
    static func main() {
        v10PathsSpellTheirV9Form()
        v9PathsSpellTheirV10Form()
        runtimeNamespaceFollowsTheRelease()
        readsEitherDocumentShape()
        refusesTheBlockAVersionDoesNotRead()
        agreesWithTheInstalledRuntime()
        print("SandboxConfigKeysTests passed")
    }

    private static func v10PathsSpellTheirV9Form() {
        expect(SandboxConfigKeys.v9("sandbox.enabled") == "openshell.enabled", "shared key")
        expect(SandboxConfigKeys.v9("sandbox.egress.unblocked") == "openshell.egress.unblocked", "nested shared key")
        expect(SandboxConfigKeys.v9("sandbox.openshell.binary") == "openshell.binary", "OpenShell-only key")
        expect(SandboxConfigKeys.v9("sandbox.openshell.gateway.name") == "openshell.gateway.name", "nested OpenShell-only key")
        expect(SandboxConfigKeys.v9("enterprise.sandbox.openshell") == "enterprise.openshell", "managed block")
        expect(SandboxConfigKeys.v9("enterprise.sandbox.openshell.version") == "enterprise.openshell.version", "managed key")
        expect(SandboxConfigKeys.v9("sandbox.backend") == nil, "sandbox.backend has no config_version 9 form")
        expect(SandboxConfigKeys.v9("sandbox.box.binary") == nil, "the Box block has no config_version 9 form")
        expect(SandboxConfigKeys.v9("sandbox") == nil && SandboxConfigKeys.v9("sandbox.openshell") == nil, "whole blocks")
        expect(SandboxConfigKeys.v9("enterprise.sandbox.box") == nil, "enterprise.sandbox children other than openshell")
        expect(SandboxConfigKeys.v9("guardrail.mode") == "guardrail.mode", "other keys are unchanged")
        expect(SandboxConfigKeys.v9("sandboxes.note") == "sandboxes.note", "a prefix match needs the dot")
    }

    private static func v9PathsSpellTheirV10Form() {
        expect(SandboxConfigKeys.v10("openshell.enabled") == "sandbox.enabled", "shared key")
        expect(SandboxConfigKeys.v10("openshell.workdir.undo_ignored.max_mb") == "sandbox.workdir.undo_ignored.max_mb", "nested shared")
        expect(SandboxConfigKeys.v10("openshell.egress_port") == "sandbox.openshell.egress_port", "OpenShell-only key")
        expect(SandboxConfigKeys.v10("openshell.middleware.enabled") == "sandbox.openshell.middleware.enabled", "unknown children go to sandbox.openshell")
        expect(SandboxConfigKeys.v10("enterprise.openshell.version") == "enterprise.sandbox.openshell.version", "managed key")
        expect(SandboxConfigKeys.v10("openshell") == nil, "the whole block splits in two")
        expect(SandboxConfigKeys.v10("gateway.api_port") == "gateway.api_port", "other keys are unchanged")
        expect(SandboxConfigKeys.canonical("openshell.pack") == "sandbox.pack", "canonical v9")
        expect(SandboxConfigKeys.canonical("sandbox.pack") == "sandbox.pack", "canonical v10")
        expect(SandboxConfigKeys.isSandboxKey("openshell.ingress_port") && SandboxConfigKeys.isSandboxKey("sandbox.openshell.egress_port"), "either spelling is a sandbox key")
        expect(!SandboxConfigKeys.isSandboxKey("guardrail.port") && !SandboxConfigKeys.isSandboxKey("enterprise.openshell.version"), "others are not")
        for key in SandboxConfigKeys.sharedKeys {
            expect(SandboxConfigKeys.v9(SandboxConfigKeys.v10("openshell.\(key)")!) == "openshell.\(key)", "round trip \(key)")
        }
        for key in SandboxConfigKeys.openShellOnlyKeys {
            expect(SandboxConfigKeys.v10("openshell.\(key)") == "sandbox.openshell.\(key)", "OpenShell-only \(key)")
        }
    }

    private static func runtimeNamespaceFollowsTheRelease() {
        expect(!SandboxConfigKeys.runtimeUsesSandboxNamespace("1.0.11"), "1.0.11 names openshell.*")
        expect(!SandboxConfigKeys.runtimeUsesSandboxNamespace("0.8.10"), "0.8.x names openshell.*")
        expect(SandboxConfigKeys.runtimeUsesSandboxNamespace("1.0.12"), "1.0.12 names sandbox.*")
        expect(SandboxConfigKeys.runtimeUsesSandboxNamespace("1.0.13"), "1.0.13 names sandbox.*")
        expect(SandboxConfigKeys.runtimeUsesSandboxNamespace("1.1.0"), "later releases name sandbox.*")
        expect(SandboxConfigKeys.runtimeUsesSandboxNamespace("1.0.13rc1"), "a pre-release suffix is ignored")
        expect(SandboxConfigKeys.runtimeUsesSandboxNamespace(nil), "an unknown runtime is taken as current")
        expect(SandboxConfigKeys.runtimeKey("sandbox.openshell.egress_port", runtimeVersion: "1.0.11") == "openshell.egress_port", "old runtime key")
        expect(SandboxConfigKeys.runtimeKey("sandbox.openshell.egress_port", runtimeVersion: "1.0.13") == "sandbox.openshell.egress_port", "current runtime key")
        expect(SandboxConfigKeys.runtimeKey("sandbox.backend", runtimeVersion: "1.0.11") == nil, "a key the old runtime lacks")
        expect(SandboxConfigKeys.displayKey(configVersion: 9, "sandbox.egress.unblocked") == "openshell.egress.unblocked", "display key in a v9 file")
        expect(SandboxConfigKeys.displayKey(configVersion: 10, "sandbox.egress.unblocked") == "sandbox.egress.unblocked", "display key in a v10 file")
        expect(SandboxConfigKeys.displayKey(configVersion: 9, "sandbox.backend") == "sandbox.backend", "display falls back to the v10 key")
    }

    private static func readsEitherDocumentShape() {
        let v9 = MiniYAML.parse("""
            config_version: 9
            openshell:
              enabled: true
              binary: /opt/bin/openshell
              egress:
                unblocked:
                - example.com
              admin:
                allow_unblock: false
            enterprise:
              openshell:
                version: 0.1.9
            """)
        expect(SandboxConfigKeys.documentConfigVersion(v9) == 9, "v9 version")
        expect(v9.sandboxValue("sandbox.enabled")?.bool == true, "v9 shared key")
        expect(v9.sandboxValue("sandbox.openshell.binary")?.string == "/opt/bin/openshell", "v9 OpenShell-only key")
        expect(v9.sandboxValue("sandbox.egress.unblocked")?.sequence?.compactMap(\.string) == ["example.com"], "v9 list")
        expect(v9.sandboxValue("sandbox.admin")?.mapping?["allow_unblock"]?.bool == false, "v9 admin mapping")
        expect(v9.sandboxValue("enterprise.sandbox.openshell.version")?.string == "0.1.9", "v9 managed key")
        expect(v9.sandboxValue("sandbox.backend") == nil, "a v10-only key is unset in a v9 file")

        let v10 = MiniYAML.parse("""
            config_version: 10
            sandbox:
              enabled: true
              backend: openshell
              openshell:
                binary: /opt/bin/openshell
              egress:
                unblocked:
                - example.com
            enterprise:
              sandbox:
                openshell:
                  version: 0.1.9
            """)
        expect(SandboxConfigKeys.documentConfigVersion(v10) == 10, "v10 version")
        expect(v10.sandboxValue("sandbox.enabled")?.bool == true, "v10 shared key")
        expect(v10.sandboxValue("sandbox.backend")?.string == "openshell", "v10-only key")
        expect(v10.sandboxValue("sandbox.openshell.binary")?.string == "/opt/bin/openshell", "v10 OpenShell-only key")
        expect(v10.sandboxValue("sandbox.egress.unblocked")?.sequence?.count == 1, "v10 list")
        expect(v10.sandboxValue("enterprise.sandbox.openshell.version")?.string == "0.1.9", "v10 managed key")

        let unversioned = MiniYAML.parse("openshell:\n  enabled: true\n")
        expect(SandboxConfigKeys.documentConfigVersion(unversioned) == 0, "no version reads as 0")
        expect(unversioned.sandboxValue("sandbox.enabled")?.bool == true, "an unversioned file reads the old block")
    }

    private static func refusesTheBlockAVersionDoesNotRead() {
        let newInOld = MiniYAML.parse("config_version: 9\nsandbox:\n  enabled: true\n")
        expect(SandboxConfigKeys.versionShapeError(newInOld)?.contains("keep the sandbox settings under `openshell:`") == true,
               "sandbox: in a config_version 9 file is refused")
        expect(newInOld.sandboxValue("sandbox.enabled") == nil, "and nothing is read from it")
        let oldInNew = MiniYAML.parse("config_version: 10\nopenshell:\n  enabled: true\n")
        expect(SandboxConfigKeys.versionShapeError(oldInNew)?.hasPrefix("a retired configuration key is not accepted in config_version 10") == true,
               "openshell: in a config_version 10 file is refused")
        expect(oldInNew.sandboxValue("sandbox.enabled") == nil, "and nothing is read from it")
        let enterpriseOld = MiniYAML.parse("config_version: 10\nenterprise:\n  openshell:\n    version: 1\n")
        expect(SandboxConfigKeys.versionShapeError(enterpriseOld)?.hasSuffix("use enterprise.sandbox.openshell") == true, "enterprise.openshell in v10")
        let enterpriseNew = MiniYAML.parse("config_version: 9\nenterprise:\n  sandbox:\n    openshell:\n      version: 1\n")
        expect(SandboxConfigKeys.versionShapeError(enterpriseNew)?.contains("`enterprise.openshell:`, not `enterprise.sandbox:`") == true, "enterprise.sandbox in v9")
        expect(SandboxConfigKeys.versionShapeError(MiniYAML.parse("config_version: 9\nopenshell:\n  enabled: true\n")) == nil, "a well-shaped v9 file")
        expect(SandboxConfigKeys.versionShapeError(MiniYAML.parse("sandbox:\n  enabled: true\n")) == nil, "an unversioned file is not judged")
    }

    /// When the script exports the runtime's own table (JSON on
    /// DEFENSECLAW_SANDBOX_KEYS_JSON), every pair must agree with this port.
    private static func agreesWithTheInstalledRuntime() {
        guard let raw = ProcessInfo.processInfo.environment["DEFENSECLAW_SANDBOX_KEYS_JSON"],
              let data = raw.data(using: .utf8),
              let table = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            print("  (installed-runtime comparison skipped: no runtime table exported)")
            return
        }
        expect(Set((table["shared"] as? [String]) ?? []) == SandboxConfigKeys.sharedKeys, "SANDBOX_SHARED_KEYS matches the runtime")
        expect(((table["openshell_only"] as? [String]) ?? []) == SandboxConfigKeys.openShellOnlyKeys, "SANDBOX_OPENSHELL_ONLY_KEYS matches the runtime")
        for (path, expected) in (table["v9"] as? [String: Any]) ?? [:] {
            expect(SandboxConfigKeys.v9(path) == (expected as? String), "runtime sandbox_key_v9(\(path))")
        }
        for (path, expected) in (table["v10"] as? [String: Any]) ?? [:] {
            expect(SandboxConfigKeys.v10(path) == (expected as? String), "runtime sandbox_key_v10(\(path))")
        }
        print("  (compared with the installed runtime's sandbox_keys table)")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
