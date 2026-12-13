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

# Config editor contracts: restart-required keys, draft rebase across disk
# generations, and the invalid-config banner.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-config-editor-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"

# Compare ConfigRestartPolicy with the installed runtime's own list when one
# is available. Read-only: an import and a constant.
RUNTIME_PYTHON="${DEFENSECLAW_RUNTIME_PYTHON:-$HOME/.defenseclaw/.venv/bin/python}"
if [[ -x "$RUNTIME_PYTHON" ]]; then
  if KEYS="$("$RUNTIME_PYTHON" -c 'import json; from defenseclaw import config_writer; print(json.dumps(list(config_writer.RESTART_KEYS)))' 2>/dev/null)"; then
    export DEFENSECLAW_RESTART_KEYS_JSON="$KEYS"
  fi
fi

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/Models.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxModels.swift" \
  "$ROOT/DefenseClawMac/DataLayer/CommandRegistry.swift" \
  "$ROOT/DefenseClawMac/DataLayer/InstallationContext.swift" \
  "$ROOT/DefenseClawMac/DataLayer/ConfigStore.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxConfigKeys.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxConfigDocument.swift" \
  "$ROOT/DefenseClawMac/DataLayer/SandboxHarnessCatalog.swift" \
  "$ROOT/DefenseClawMac/DataLayer/ScannerProbe.swift" \
  "$ROOT/DefenseClawMac/DataLayer/RuntimeOverviewSummary.swift" \
  "$ROOT/DefenseClawMac/Features/ConfigEditorDefinitions.swift" \
  "$ROOT/Tests/ConfigEditorContractTests.swift" \
  -o "$BUILD_DIR/ConfigEditorContractTests"

"$BUILD_DIR/ConfigEditorContractTests"

# The save script against the installed runtime. Read-only: config.load() is
# replaced by an in-memory default Config whose save() is a stub, and the
# audit hand-off is a stub, so nothing reads or writes the live install.
if [[ -x "$RUNTIME_PYTHON" ]] && "$RUNTIME_PYTHON" -c 'import defenseclaw.tui.services.setup_state' 2>/dev/null; then
  "$BUILD_DIR/ConfigEditorContractTests" --print-save-script > "$BUILD_DIR/save_script.py"
  "$RUNTIME_PYTHON" - "$BUILD_DIR/save_script.py" <<'PY'
import contextlib, io, json, sys

SCRIPT = open(sys.argv[1]).read()
from defenseclaw import config as dc_config
from defenseclaw.tui.services import config_audit, setup_state

SANDBOX_NAMESPACE = "sandbox" in {f.name for f in __import__("dataclasses").fields(dc_config.Config)}
GOOD_SANDBOX_KEY = "sandbox.enabled" if SANDBOX_NAMESPACE else "openshell.enabled"
WRONG_SANDBOX_KEY = "openshell.enabled" if SANDBOX_NAMESPACE else "sandbox.enabled"


class Result:
    restart_required = ["gateway.api_port"]


def run(changes, *, legacy_save=False, unparseable=False):
    """Run the save script on an in-memory Config; returns (exit code, output, calls, cfg)."""
    calls = {}
    cfg = dc_config.Config()

    def save(*, actor=None, reason=""):
        calls["save"] = {"actor": actor, "reason": reason}
        return Result()

    def bare_save():
        calls["save"] = {}

    def check_saveable():
        calls["check"] = True
        if unparseable:
            raise ValueError("config.yaml does not parse (line 3)")

    def record(cfg_, entries, **_):
        calls["audit"] = [(e.key, e.before, e.after, e.secret) for e in entries]
        return True

    cfg.save = bare_save if legacy_save else save
    cfg.check_saveable = check_saveable
    saved = (dc_config.load, config_audit.record_config_save, sys.stdin)
    dc_config.load = lambda *a, **k: cfg
    config_audit.record_config_save = record
    sys.stdin = io.StringIO(json.dumps(changes))
    out = io.StringIO()
    code = 0
    try:
        with contextlib.redirect_stdout(out):
            exec(compile(SCRIPT, "save_script.py", "exec"), {"__name__": "__main__"})
    except SystemExit as exc:
        code = exc.code or 0
    finally:
        dc_config.load, config_audit.record_config_save, sys.stdin = saved
    return code, out.getvalue(), calls, cfg


def outcome(output):
    line = [l for l in output.splitlines() if l.startswith("DCCONFIGSAVE:")][-1]
    return json.loads(line[len("DCCONFIGSAVE:"):])


secret = "sk-live-0123456789abcdef"
code, output, calls, cfg = run({"gateway.api_port": "19000", "llm.api_key": secret, GOOD_SANDBOX_KEY: "true"})
assert code == 0, output
assert calls["check"] is True, "check_saveable runs before the save"
assert calls["save"]["reason"] == "config saved in the Mac app", calls
assert str(calls["save"]["actor"]).startswith("tui:"), calls
assert cfg.gateway.api_port == 19000 and cfg.llm.api_key == secret, "apply_config_field coerced and applied the changes"
assert outcome(output) == {"applied": 3, "restart_required": ["gateway.api_port"], "audit_recorded": True}, output
audit = {key: (before, after, masked) for key, before, after, masked in calls["audit"]}
assert set(audit) == {"gateway.api_port", "llm.api_key", GOOD_SANDBOX_KEY}, audit
assert audit["gateway.api_port"][1] == "19000" and audit["llm.api_key"][2] is True, audit
assert secret not in json.dumps(calls["audit"]) and secret not in output, "the audit event and the output carry masked secrets only"

code, output, calls, cfg = run({WRONG_SANDBOX_KEY: "true", "gateway.api_port": "19000"})
assert code == 3 and "save" not in calls, (code, calls)
assert output.strip() == "not saved: runtime does not model " + WRONG_SANDBOX_KEY, output
assert cfg.gateway.api_port != 19000, "nothing is applied when a key is refused"

code, output, calls, cfg = run({"gateway.api_port": "19000"}, unparseable=True)
assert code == 4 and "save" not in calls and output.startswith("not saved: "), (code, output)

code, output, calls, cfg = run({"gateway.api_port": "19000"}, legacy_save=True)
assert code == 0 and calls["save"] == {}, "a runtime whose save() takes no actor gets a bare save()"
assert outcome(output)["restart_required"] is None, output
print("  (save script verified against the installed runtime, load/save stubbed)")
PY
fi
