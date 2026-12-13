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
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-uninstall-plan-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"


# The installed runtime's own chooser, when one is available. Read-only:
# imports and pure functions.
RUNTIME_PYTHON="${DEFENSECLAW_RUNTIME_PYTHON:-$HOME/.defenseclaw/.venv/bin/python}"
if [[ -x "$RUNTIME_PYTHON" ]]; then
  if TABLE="$("$RUNTIME_PYTHON" - <<'PY' 2>/dev/null
import json
from defenseclaw.tui.screens.uninstall import UninstallOption, build_uninstall_model, uninstall_command_for_option

labels = {action.action_id: action.label for action in build_uninstall_model().actions}
out = {}
for option in UninstallOption:
    spec = uninstall_command_for_option(option)
    out[option.value] = {"args": list(spec.args), "display": spec.display_name, "label": labels.get(option.value, "")}
print(json.dumps(out))
PY
  )"; then
    export DEFENSECLAW_UNINSTALL_OPTIONS_JSON="$TABLE"
  fi
fi

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/UninstallPlan.swift" \
  "$ROOT/Tests/UninstallPlanTests.swift" \
  -o "$BUILD_DIR/UninstallPlanTests"

"$BUILD_DIR/UninstallPlanTests"
