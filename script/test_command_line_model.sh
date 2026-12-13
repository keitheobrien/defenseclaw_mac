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
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-command-line-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"

# Compute the expected answers with the installed runtime's own command-line
# model when one is available. Read-only: imports and pure functions.
RUNTIME_PYTHON="${DEFENSECLAW_RUNTIME_PYTHON:-$HOME/.defenseclaw/.venv/bin/python}"
if [[ -x "$RUNTIME_PYTHON" ]]; then
  if CASES="$("$RUNTIME_PYTHON" - <<'PY' 2>/dev/null
import json
from defenseclaw.tui.command_line import ParsedCommand, infer_command_risk, _category_for_args
from defenseclaw.tui.screens.command_preview import build_command_preview, mask_argv
from defenseclaw.tui.panels.setup import wizard_secrets_to_env
from defenseclaw.tui.registry import build_registry

samples = [
    ("defenseclaw", "other", ["rollback", "--yes"]),
    ("defenseclaw", "other", ["upgrade", "--yes"]),
    ("defenseclaw", "other", ["upgrade", "--yes", "--version", "1.0.13"]),
    ("defenseclaw", "setup", ["uninstall", "--yes"]),
    ("defenseclaw", "setup", ["uninstall", "--dry-run"]),
    ("defenseclaw", "setup", ["uninstall", "--all", "--binaries"]),
    ("defenseclaw", "setup", ["reset", "--yes"]),
    ("defenseclaw", "setup", ["config", "migrate"]),
    ("defenseclaw", "setup", ["config", "set", "guardrail.mode", "action"]),
    ("defenseclaw", "setup", ["setup"]),
    ("defenseclaw", "setup", ["setup", "guardrail", "--mode", "observe"]),
    ("defenseclaw", "setup", ["setup", "guardrail", "--mode", "observe", "--no-restart"]),
    ("defenseclaw", "setup", ["setup", "observability", "list"]),
    ("defenseclaw", "setup", ["setup", "observability", "add", "otlp", "--token", "s3cr3t", "--name", "x"]),
    ("defenseclaw", "setup", ["setup", "llm", "--api-key", "sk-abc", "--provider", "openai"]),
    ("defenseclaw", "setup", ["setup", "llm", "--api-key=sk-abc"]),
    ("defenseclaw", "setup", ["setup", "llm", "--api-key-env", "OPENAI_API_KEY"]),
    ("defenseclaw", "setup", ["setup", "llm", "--api-key-env", "sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"]),
    ("defenseclaw", "setup", ["setup", "gateway", "--token", "abc", "--host", "127.0.0.1"]),
    ("defenseclaw", "setup", ["setup", "splunk", "--hec-token=abc", "--enterprise"]),
    ("defenseclaw", "setup", ["setup", "splunk", "dashboards", "apply", "--o11y-api-token", "abc", "--yes"]),
    ("defenseclaw", "setup", ["setup", "rotate-token", "--yes"]),
    ("defenseclaw", "setup", ["setup", "webhook", "add", "slack", "--url", "https://hooks.example/x"]),
    ("defenseclaw", "setup", ["keys", "list"]),
    ("defenseclaw", "setup", ["keys", "check"]),
    ("defenseclaw", "setup", ["keys", "remove", "OPENAI_API_KEY", "--yes"]),
    ("defenseclaw", "setup", ["keys", "fill-missing", "--yes"]),
    ("defenseclaw", "info", ["status"]),
    ("defenseclaw", "info", ["doctor"]),
    ("defenseclaw", "info", ["doctor", "--fix"]),
    ("defenseclaw", "info", ["alerts", "acknowledge", "--id", "abc"]),
    ("defenseclaw", "info", ["alerts", "dismiss", "--id", "abc", "--yes"]),
    ("defenseclaw", "info", ["agent", "discovery", "status", "--json"]),
    ("defenseclaw", "setup", ["agent", "discovery", "enable", "--yes"]),
    ("defenseclaw", "setup", ["agent", "discovery", "enable", "--yes", "--no-restart"]),
    ("defenseclaw", "setup", ["agent", "discovery", "runtime", "enable", "--enable-runtime-visibility", "--yes"]),
    ("defenseclaw", "scan", ["aibom", "scan", "--json"]),
    ("defenseclaw", "mutation", ["skill", "block", "evil"]),
    ("defenseclaw", "mutation", ["skill", "list", "--json"]),
    ("defenseclaw", "mutation", ["skill", "quarantine", "evil"]),
    ("defenseclaw", "mutation", ["mcp", "unset", "srv"]),
    ("defenseclaw", "mutation", ["registry", "require", "--type", "skill", "--enabled"]),
    ("defenseclaw", "mutation", ["registry", "sync", "corp"]),
    ("defenseclaw", "mutation", ["registry", "sync", "corp", "--no-promote"]),
    ("defenseclaw", "mutation", ["registry", "approve", "corp", "x", "--type", "skill"]),
    ("defenseclaw", "mutation", ["registry", "remove", "corp"]),
    ("defenseclaw", "sandbox", ["sandbox", "backends", "--json"]),
    ("defenseclaw", "sandbox", ["sandbox", "status"]),
    ("defenseclaw", "sandbox", ["sandbox", "stage-images", "--from", "/tmp/images"]),
    ("defenseclaw", "sandbox", ["sandbox", "stop", "box", "--yes"]),
    ("defenseclaw", "sandbox", ["sandbox", "delete", "box", "--yes"]),
    ("defenseclaw", "sandbox", ["sandbox", "run", "--env", "TOKEN=abc", "claude"]),
    ("defenseclaw", "other", ["guardrail", "semantic", "start"]),
    ("defenseclaw", "other", ["guardrail", "list-packs"]),
    ("defenseclaw", "other", ["guardrail", "disable", "--yes"]),
    ("defenseclaw", "other", ["routing", "status"]),
    ("defenseclaw", "other", ["substrate", "delete", "box", "--yes"]),
    ("defenseclaw-gateway", "daemon", ["status"]),
    ("defenseclaw-gateway", "daemon", ["start"]),
    ("defenseclaw-gateway", "daemon", ["stop"]),
    ("defenseclaw-gateway", "daemon", ["restart"]),
    ("defenseclaw-gateway", "daemon", ["watchdog", "status"]),
]
# Every registry entry as it stands, too.
for entry in build_registry():
    samples.append((entry.cli_binary, entry.category, list(entry.cli_args)))

out = []
for binary, category, args in samples:
    args = tuple(args)
    risk = infer_command_risk(category, args)
    preview = build_command_preview(ParsedCommand(
        binary=binary, args=args, display_name=" ".join((binary, *args)), category=category, risk=risk, needs_preview=True,
    ))
    env_args, env = wizard_secrets_to_env(args)
    row = {
        "binary": binary, "category": category, "args": list(args), "risk": risk,
        "masked": list(mask_argv((binary, *args))), "restart": preview.restart,
        "cancel": bool(preview.cancel_by_default), "env_args": list(env_args), "env": dict(env),
    }
    if binary == "defenseclaw":
        row["raw_category"] = _category_for_args(args)
    out.append(row)
print(json.dumps(out))
PY
  )"; then
    export DEFENSECLAW_COMMAND_LINE_CASES_JSON="$CASES"
  fi
fi

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/CommandRegistry.swift" \
  "$ROOT/DefenseClawMac/DataLayer/CommandLineModel.swift" \
  "$ROOT/Tests/CommandLineModelTests.swift" \
  -o "$BUILD_DIR/CommandLineModelTests"

"$BUILD_DIR/CommandLineModelTests"
