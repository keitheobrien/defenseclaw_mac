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
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-setup-parity-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/ConnectorOnboarding.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxConfigKeys.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxConfigDocument.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxHarnessCatalog.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SetupTaskStatus.swift" \
  "$ROOT/DefenseClawMac/Features/SetupDefinitions.swift" \
  "$ROOT/Tests/SetupDefinitionsParityTests.swift" \
  "$ROOT/Tests/SetupWizardRuntime1013Tests.swift" \
  -o "$BUILD_DIR/SetupDefinitionsParityTests"

# With a runtime at hand, every argv the wizard tests built is handed to the
# installed CLI's own parser with --help appended: click (and the Go sandbox
# command) then parse the words and print help without running the command,
# so an option the installed runtime does not have fails here. Read-only.
DEFENSECLAW_CLI="${DEFENSECLAW_CLI:-$HOME/.local/bin/defenseclaw}"
if [[ -x "$DEFENSECLAW_CLI" && "${DEFENSECLAW_SKIP_ARGV_PROBE:-0}" != "1" ]]; then
  export DEFENSECLAW_ARGV_DUMP="$BUILD_DIR/argv.json"
fi

"$BUILD_DIR/SetupDefinitionsParityTests"

if [[ -n "${DEFENSECLAW_ARGV_DUMP:-}" && -s "$DEFENSECLAW_ARGV_DUMP" ]]; then
  /usr/bin/python3 - "$DEFENSECLAW_ARGV_DUMP" "$DEFENSECLAW_CLI" <<'PY'
import json, subprocess, sys

argvs = json.load(open(sys.argv[1]))
cli = sys.argv[2]
failed = []
for argv in argvs:
    # The words must be the parser's to judge: nothing here runs a command.
    assert "--help" not in argv
    done = subprocess.run([cli, *argv, "--help"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
    if done.returncode != 0:
        failed.append((argv, (done.stderr or done.stdout).strip().splitlines()[-1:] ))
for argv, why in failed:
    print("installed CLI rejects:", " ".join(argv), "->", " ".join(why), file=sys.stderr)
if failed:
    sys.exit(1)
print(f"  ({len(argvs)} wizard argv accepted by the installed CLI's parser)")
PY
fi

for required in DEFENSECLAW_SETUP_SPLUNK_ACCESS_TOKEN DEFENSECLAW_SETUP_SPLUNK_HEC_TOKEN \
  SPLUNK_ACCESS_TOKEN DEFENSECLAW_SPLUNK_HEC_TOKEN \
  DEFENSECLAW_SETUP_OBSERVABILITY_TOKEN SFX_AUTH_TOKEN; do
  if ! grep -Fq "$required" "$ROOT/DefenseClawMac/Features/SetupDefinitions.swift"; then
    echo "setup secret is missing its runtime-defined child environment: $required" >&2
    exit 1
  fi
done
