# DefenseClaw 1.0.14 on macOS

Verified December 23, 2026 on Apple silicon with macOS 27.3. This report covers the changes in this checkout. The installed app and live policy were left in place.

## What changed

**Emergency Stop** is available in Overview when the selected CLI advertises it and the deployment supports it. Choose **Manage** to review the stop mode, scope and expiry. A new form starts at Deny for 30 minutes. A stop survives a restart. Use the command palette for multiple connectors, account filters, offline status, audit history, recovery or issuer resync. Turning off inspection in Guardrail setup has a different effect and does not block agents.

**Cisco AI Defense** now identifies the inspection contract in Setup. For Secure Client, Overview also shows the enrollment, gateway verification and reported Splunk AO destinations. The app reads the generation and validates the endpoint from a root-owned machine enrollment. It can report an unknown generation if file permissions drift even while the privileged gateway continues serving the last accepted enrollment. Unreadable or untrusted enrollment is shown as unavailable. The gateway owns credentials, policy selection, request construction and fallback.

- A per-user installation with an API key uses Chat Inspect v1. Supply a regional HTTPS origin without an API path. The wizard preserves the configured region, environment variable name, timeout and supported cloud scanner mode. Credentials use hidden input.
- The [runtime gate](https://github.com/cisco-ai-defense/defenseclaw/blob/1.0.14/internal/config/config.go#L1821-L1829) requires Secure Client and the string `"2"` in `ai_defense_generation`. There is no per-user v2 switch. The [gateway](https://github.com/cisco-ai-defense/defenseclaw/blob/1.0.14/internal/gateway/cisco_inspect_agent.go#L28-L114) routes eligible Claude Code, Codex and Cursor steps to `/api/v2/inspect/agent`. Unresolved products and unnamed tools can use the v1 fallback. Empty steps may be skipped. A generation label alone cannot establish which request ran.
- Secure Client hooks fail open on inspection errors. Emergency Stop is unavailable under this integration. Standalone managed machines keep the app’s read-only access model. Signed inbox ingestion and administrative recovery belong to the privileged runtime.

## Scope and identities

| Component | Evidence |
| --- | --- |
| Published runtime | [1.0.14](https://github.com/cisco-ai-defense/defenseclaw/releases/tag/1.0.14) and upstream main resolved to `0d8c1779a222183f370631e59a7991eb044f2ea4`. No 1.1.14 runtime tag was found. Compared with [1.0.13](https://github.com/cisco-ai-defense/defenseclaw/compare/1.0.13...1.0.14) at `e25ca82175a943b4969121d194819a6ab0cff551`. |
| Selected installation | `~/.local/bin/defenseclaw` resolves to `~/.defenseclaw/.venv/bin/defenseclaw`. CLI and gateway both reported 1.0.14. Per-user home, no path override, loopback port 18970, configuration version 9. Runtime supports schema 10. |
| Mac app | `/Applications/DefenseClawMac.app` reports 1.1.45 build 1. Fresh Debug build from `kobrien/runtime-1.0.14-verification` based on Mac main `951ecf78b2f7fc5f4d18f5848ec99596834c3422` with the local changes described here. These checks preceded the version bump for 1.1.46. |
| Workspace | Started from a clean worktree. A separate worktree preserved unrelated changes in the development checkout. |

## Evidence by feature

| Feature | Result | What was checked |
| --- | --- | --- |
| Emergency Stop state | PASS | Read-only CLI `status --verbose --json`, `list --json` and `events --limit 1 --json` succeeded. Authenticated `GET /api/v1/emergency-stop` returned 200. [Swift tests](../Tests/Runtime1014Tests.swift) cover active, inactive, invalid, missing and malformed states, restricted scopes and expiry. The UI distinguishes missing status from inactive. |
| Emergency Stop actions | PASS in isolation | Deny, halt, contain and terminate choices, optional sandbox stop, exact-ID release, destructive confirmation with Cancel selected, installation checks and Activity routing. All six CLI verbs are capability-gated. Tests cover deceptive option values and stale command selection. The installed CLI persisted both values of enabled, sandbox and process settings in a disposable home. |
| Enforcement and recovery | PASS in runtime fixtures | 29 Python tests and eight selected Go CLI/gateway tests cover command handling, offline state, store lifecycle, resync, privilege gates and hook/API blocking. No live agent was stopped. Linux kernel enforcement does not apply to macOS. Host firewall control is unavailable in this release. |
| AI Defense v2 | PASS in fixtures | [Generation detection and health](../DefenseClawMac/DataLayer/AIDefenseInspection.swift), regional origin validation, managed UI, availability versus verification, v1 fallback and routing. Fifty focused Go tests across config, gateway and observability passed with a clean process environment. They exercise product identities, headers, token renewal, blank messages, unnamed tools, string and numeric verdicts, unknown actions and trace behavior. |
| Audit, Logs and Alerts | PASS in tests | Emergency Stop event filter and markers, normalized actions and raw `ACTION_*` spellings, redaction mapped to alert, separate enforcement counts, product and resolution, aggregate profile results. The product summary omits the device identifier. [Projection tests](../Tests/MonitorAuditProjectionTests.swift) and bounded reads of audit, alert acknowledgement, action and scan tables passed. |
| Splunk AO | PASS in fixtures | Activity and inspection destinations use gateway health rows. Runtime tests cover trace identity and parent spans. A synthetic inherited `OTEL_RESOURCE_ATTRIBUTES` reproduced a trace registration failure. [CLIRunner](../DefenseClawMac/DataLayer/CLIRunner.swift) removes that inherited variable for app launches and retains explicit overrides. The app cannot change the environment of an already running service. |
| Setup, guardrails and rollback | PASS in tests | All 76 wizard argument sets passed the installed parser. Setup describes disabling inspection accurately. Rollback warns about setting aside Emergency Stop configuration on downgrade below 1.0.14. Bundles with `emergency_stop` require `--min-product-version 1.0.14`. No bundle was signed or rolled back. |
| Runtime, inventory, discovery and sandbox | PASS for reads and fixtures | HTTP 200 for `/health`, `/api/v1/ai-usage`, `/api/v1/ai-usage/runtime` and `/api/v1/sandbox/status`. Synthetic cases exercise inventory, model separation, sandbox mount conflicts, offline state and disabled stale actions. No live scans or provisioning. |
| Navigation, settings and help | PASS for coverage checks | 18 panels, 23 wizards, 12 connectors and 28 config sections. Checked 176 documentation links against 69 pages in the release source. Compared 344 command cases against the installed command-line model. |
| Other runtime fixes | SOURCE REVIEW | Secure Client fail-open behavior, Windows-only provider verification, Unicode folding and bounded large-input processing belong to the runtime. Kernel control digest was unchanged. No new Mac configuration was required for those fixes. |

## Build and audit

- **PASS** Fresh macOS Debug build with isolated DerivedData and ad hoc signing. No Swift compiler errors or warnings. Xcode reported unrelated simulator support and optional App Intents metadata warnings.
- **PASS** All 59 shell test scripts exited successfully. The one opt-in layout script skipped its GUI work by default and passed separately with `--run-gui` at widths 980 and 1180.
- **PASS in a disposable app harness** 54 native renders. The first keyboard test selected `version` but opened a confirmation for `doctor`. Binding the detail to the command ID and resolving the current selection at invocation fixed the mismatch. The test now checks the successful Activity entry for `version`. The harness simulates 1.0.14 capabilities and returns 1.0.0 as its fixed version payload. It uses synthetic data, a fixture listener and a temporary home. Programmatic table selection in the native test emitted an AppKit reentrancy warning before and after the change. The Return shortcut was verified. The AX button press remains untested.
- **PASS for 12 compatibility checks** All 282 generated TUI entries still match. The new six commands supplement the table when supported. Help, catalog, release layout and installed distribution dependencies passed. Source metadata retains the release workflow's 1.0.0 placeholder. The audit skipped the cross-version resolver comparison, so the upstream dependency check was also run directly against the installed environment and returned no differences.
- **FAIL for two baseline checks** The stored upstream revision is `00ef714b8a47f3ba90dad69b91dc8aa40c735057`. The audit reported 80 differences on unmodified Mac main and 84 with this patch, including four new Swift files. The upstream bundled Mac source had no changes between 1.0.13 and 1.0.14. The old baseline remains intact pending review of the accumulated differences. These failures prevent a clean baseline certification.
- **NOT TESTED** Production Secure Client enrollment, actual AI Defense tenant traffic, Splunk ingestion, live stop or release, process freezing, privileged signed inbox operation, live upgrades, installer signing and publication. The native harness exercises the changed code separately from the installed binary. It does not exercise every filter, page or external service.

Before release, review the outstanding baseline differences and verify an enrolled test Mac against a test tenant. Check a resolved product and a v1 fallback, then correlate the gateway result with the audit event and both AO destinations. Use a disposable standalone machine for end-to-end stop, expiry and release testing.

## Native evidence

All screenshots use synthetic fixture data.

| Screen | Before | Updated |
| --- | --- | --- |
| Overview | [Before](runtime-1.0.14/overview-before.png) | [After](runtime-1.0.14/overview-after.png) |
| AI Defense setup | [Before](runtime-1.0.14/wizard-2-before.png) | [After](runtime-1.0.14/wizard-2-after.png) |
| Audit | [Before](runtime-1.0.14/audit-before.png) | [After](runtime-1.0.14/audit-after.png) |
| Command Palette keyboard selection | [Mismatched confirmation](runtime-1.0.14/palette-before.png) | [Version completed](runtime-1.0.14/palette-after.png) |
| Secure Client v2 | New | [Enrollment and AO](runtime-1.0.14/agent-inspect-v2.png) |
| Emergency Stop | New | [Stop details](runtime-1.0.14/emergency-stop.png) |

## Reproduction

From the Mac project root, point `DEFENSECLAW_UPSTREAM_ROOT` at the exact release checkout. The two GUI tests require a desktop session. The compatibility audit returns a nonzero status for the two baseline checks described above.

```bash
export DEFENSECLAW_UPSTREAM_ROOT="$PWD/build/verification/runtime"
export DEFENSECLAW_TEST_VENV="$HOME/.defenseclaw/.venv"
export DEFENSECLAW_RUNTIME_PYTHON="$DEFENSECLAW_TEST_VENV/bin/python"
export PYTHONDONTWRITEBYTECODE=1
for check in script/test_*.sh; do bash "$check" || exit 1; done
xcodebuild -project DefenseClawMac.xcodeproj -scheme DefenseClawMac \
  -configuration Debug -destination 'generic/platform=macOS' \
  -derivedDataPath "$PWD/build/verification/DerivedData" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
bash script/test_inspector_native_layout.sh --run-gui
python3 script/test_panel_native_smoke.py --run-gui
python3 .codex/skills/defenseclaw-runtime-compat/scripts/audit_compatibility.py \
  --mac-root "$PWD" --upstream "$DEFENSECLAW_UPSTREAM_ROOT" \
  --runtime-bin "$HOME/.local/bin/defenseclaw" --report build/verification/review.md
```

For the runtime tests use a temporary home, a Python test environment with the release CLI on `PYTHONPATH` and a clean Go process environment. Preserve the Go toolchain, module cache and build cache. Run from the runtime root.

```bash
PYTHONPATH="$PWD/cli" python -m pytest -q cli/tests/test_cmd_emergency_stop.py
go test -mod=readonly -count=1 ./internal/cli ./internal/gateway \
  -run '^TestEmergencyStop(CLIOss|CLIOSS|CLISecure|StatusStandardUser|ManagedEvents|EngageRejects|HookGate|InspectEvaluate|ZeroGoroutines)'
go test -mod=readonly -count=1 ./internal/config ./internal/gateway \
  ./internal/observability/destinations/managedaid ./internal/observability/destinations/otlp \
  -run 'Test(AgentInspect|NormalizeAgentInspect|InspectTraceV8|AIDefense(2|Generation)|LoadEnvConfigReadsTheAIDefenseGeneration|.*ManagedAO|AO|.*AOTrace)'
```
