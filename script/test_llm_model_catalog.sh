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
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-llm-catalog-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"


# The installed runtime's own answers, when one is available. Read-only.
RUNTIME_PYTHON="${DEFENSECLAW_RUNTIME_PYTHON:-$HOME/.defenseclaw/.venv/bin/python}"
if [[ -x "$RUNTIME_PYTHON" ]]; then
  if TABLE="$("$RUNTIME_PYTHON" - <<'PY' 2>/dev/null
import json, sys
from importlib.resources import files
from defenseclaw.commands import _llm_picker
from defenseclaw.tui.panels.setup import llm_catalog_models

path = str(files("defenseclaw").joinpath(_llm_picker._CATALOG_RESOURCE))
models = {str(p.get("name")): list(llm_catalog_models(str(p.get("name")))) for p in _llm_picker.catalog_providers()}
print(json.dumps({"path": path, "models": models, "venv": sys.prefix}))
PY
  )"; then
    export DEFENSECLAW_LLM_CATALOG_JSON="$TABLE"
  fi
fi

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/LLMModelCatalog.swift" \
  "$ROOT/Tests/LLMModelCatalogTests.swift" \
  -o "$BUILD_DIR/LLMModelCatalogTests"

"$BUILD_DIR/LLMModelCatalogTests"
