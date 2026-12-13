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
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-docs-links-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"


# The docs site's source: DEFENSECLAW_DOCS_ROOT, else the docs-site folder of
# the runtime checkout the other parity tests use.
DOCS_ROOT="${DEFENSECLAW_DOCS_ROOT:-${DEFENSECLAW_UPSTREAM_ROOT:+$DEFENSECLAW_UPSTREAM_ROOT/docs-site}}"
if [[ -n "$DOCS_ROOT" && -d "$DOCS_ROOT/content/docs" ]]; then
  LIVE_ARGS=()
  if [[ "${DEFENSECLAW_DOCS_LIVE:-0}" == "1" ]]; then
    # Opt-in: also read the published pages' heading ids (network).
    PAGES="$(sed -n 's/^ *"\([a-z0-9/-]*\)": "[^"]*",$/"\1"/p' "$ROOT/DefenseClawMac/DataLayer/DocsLinks.swift" | paste -sd, -)"
    LIVE_ARGS=(--live --pages "[$PAGES]")
  fi
  export DEFENSECLAW_DOCS_INDEX_JSON="$(python3 "$ROOT/script/docs_anchors.py" "$DOCS_ROOT/content/docs" "${LIVE_ARGS[@]+"${LIVE_ARGS[@]}"}")"
fi

# The app's own lists, read from its sources, and the installed runtime's
# config sections when a runtime is available (read-only import).
RUNTIME_PYTHON="${DEFENSECLAW_RUNTIME_PYTHON:-$HOME/.defenseclaw/.venv/bin/python}"
SECTIONS="[]"
if [[ -x "$RUNTIME_PYTHON" ]]; then
  SECTIONS="$("$RUNTIME_PYTHON" - <<'PY' 2>/dev/null || echo "[]"
import json
from defenseclaw import config as dc_config
from defenseclaw.tui.panels.setup import build_setup_sections
print(json.dumps([section.name for section in build_setup_sections(dc_config.load())]))
PY
  )"
fi
export DEFENSECLAW_APP_SURFACES_JSON="$(python3 - "$ROOT" "$SECTIONS" <<'PY'
import json, re, sys
root, sections = sys.argv[1], json.loads(sys.argv[2])
app_state = open(f"{root}/DefenseClawMac/App/AppState.swift", encoding="utf-8").read()
enum = re.search(r"enum PanelID: String[^{]*\{(.*?)\n    var ", app_state, re.S).group(1)
panels = [name for line in re.findall(r"^\s*case ([^\n]+)$", enum, re.M) for name in re.split(r",\s*", line.strip())]
definitions = open(f"{root}/DefenseClawMac/Features/SetupDefinitions.swift", encoding="utf-8").read()
wizards = re.findall(r'WizardDefinition\(\s*id: "([^"]+)"', definitions)
connectors = re.findall(r'"([a-z]+)"', re.search(r"static let connectors = \[(.*?)\]", definitions, re.S).group(1))
catalog = open(f"{root}/DefenseClawMac/DataLayer/PolicyCatalog.swift", encoding="utf-8").read()
policy_views = re.findall(r'"([a-z_]+)"', re.search(r"static let identifiers = \[(.*?)\]", catalog).group(1))
print(json.dumps({"panels": panels, "wizards": wizards, "connectors": connectors,
                  "policy_views": policy_views, "config_sections": sections}))
PY
)"

# Every link the views open goes through a named registry entry, so this
# test checks it: no view builds its own page link.
if grep -rn "DocsLinks\.page(" "$ROOT/DefenseClawMac" --include='*.swift' | grep -v "/DataLayer/DocsLinks.swift:"; then
  echo "FAIL: views must use a DocsLinks topic, panel, wizard or section, not DocsLinks.page(...)" >&2
  exit 1
fi

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/DocsLinks.swift" \
  "$ROOT/Tests/DocsLinksTests.swift" \
  -o "$BUILD_DIR/DocsLinksTests"

"$BUILD_DIR/DocsLinksTests"
