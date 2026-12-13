#!/bin/bash
# Copyright 2026 Cisco Systems, Inc. and its affiliates
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# SPDX-License-Identifier: Apache-2.0

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-sandbox-config-keys-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"

# Compare with the installed runtime's own table when it has one (1.0.12+).
# Read-only: an import and pure functions, no config access.
RUNTIME_PYTHON="${DEFENSECLAW_RUNTIME_PYTHON:-$HOME/.defenseclaw/.venv/bin/python}"
if [[ -x "$RUNTIME_PYTHON" ]]; then
  if TABLE="$("$RUNTIME_PYTHON" - <<'PY' 2>/dev/null
import json
from defenseclaw import sandbox_keys as k

v10_paths = [
    "sandbox", "sandbox.openshell", "sandbox.enabled", "sandbox.backend", "sandbox.box.binary",
    "sandbox.egress.unblocked", "sandbox.openshell.binary", "sandbox.openshell.gateway.name",
    "sandbox.workdir.undo_ignored.max_mb", "sandbox.admin.allow_unblock", "sandbox.vault.auto_capture",
    "enterprise.sandbox", "enterprise.sandbox.openshell", "enterprise.sandbox.openshell.version",
    "enterprise.sandbox.box", "guardrail.mode", "sandboxes.note",
]
v9_paths = [
    "openshell", "openshell.enabled", "openshell.binary", "openshell.egress_port", "openshell.ingress_port",
    "openshell.middleware.enabled", "openshell.egress.unblocked", "openshell.vault.auto_capture",
    "enterprise.openshell", "enterprise.openshell.version", "gateway.api_port",
]

def spell(fn, path):
    value, ok = fn(path)
    return value if ok else None

print(json.dumps({
    "shared": sorted(k.SANDBOX_SHARED_KEYS),
    "openshell_only": list(k.SANDBOX_OPENSHELL_ONLY_KEYS),
    "v9": {p: spell(k.sandbox_key_v9, p) for p in v10_paths},
    "v10": {p: spell(k.sandbox_key_v10, p) for p in v9_paths},
}))
PY
  )"; then
    export DEFENSECLAW_SANDBOX_KEYS_JSON="$TABLE"
  fi
fi

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/Models.swift" \
  "$ROOT/DefenseClawMac/DataLayer/InstallationContext.swift" \
  "$ROOT/DefenseClawMac/DataLayer/ConfigStore.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxConfigKeys.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxConfigDocument.swift" \
  "$ROOT/Tests/SandboxConfigKeysTests.swift" \
  -o "$BUILD_DIR/SandboxConfigKeysTests"

"$BUILD_DIR/SandboxConfigKeysTests"
