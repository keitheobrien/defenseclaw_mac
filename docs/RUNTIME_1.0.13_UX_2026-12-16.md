# Runtime 1.0.13 and Mac UX review · 16 December 2026

This follow-up to the [12 December comparison](RUNTIME_1.0.13_TUI_AUDIT_2026-12-12.md) checks the released TUI against the standalone Mac app. The most important change is how the app describes an empty Runtime table. Users can now tell when the gateway saw no reportable events and when it could only observe part of the system.

## Targets and evidence

| Target | Checked |
| --- | --- |
| Mac base | [v1.1.42](https://github.com/keitheobrien/defenseclaw_mac/releases/tag/v1.1.42), main at `7b2edb7ac64b345af64f388b7377bcde6903179b`. The installed app reported 1.1.42. |
| Released runtime | [1.0.13](https://github.com/cisco-ai-defense/defenseclaw/releases/tag/1.0.13), commit `e25ca82175a943b4969121d194819a6ab0cff551`. The installed CLI at `~/.local/bin/defenseclaw` resolved into `~/.defenseclaw/.venv/bin` and reported 1.0.13. |
| Upstream main | [f5c8716](https://github.com/cisco-ai-defense/defenseclaw/commit/f5c8716427f199c6547bd06aa94b8e12ff22f240). Both revisions have the identical `cli/defenseclaw/tui` tree `6d94fd94c529d48c77ece858ee26288a2a4caf05`. |
| Read-only local checks | Default user installation, no app config override, schema 9, loopback gateway on port 18970. The release supports schema 10. A bounded SQLite read and the runtime status, identity, key metadata and observability listing probes succeeded. No live changes were submitted. |
| Native checks | Debug build and disposable gateway, CLI and audit fixtures. The fixture selects the 1.0.13 UI capabilities. Its data is synthetic. The comparison with the Python TUI uses released source and command contracts. |

## What changed

| Decision | Mac behavior and verification |
| --- | --- |
| Can I trust zero findings? | Overview reads the gateway snapshot while visible. Runtime explains selected, partial, idle and blind monitors. Missing coverage and stale results cannot get the healthy empty-state shield. Refresh reads the snapshot. Poll now requests another check. [Coverage](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/#coverage-is-reported-never-implied) and [inventory matching](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/runtime/#correlation-with-the-inventory) have inline links. Tested health, absent planes, sockets and unobserved inventory. |
| Are all agents shown? | Agents shows sessions, last seen, workspace and user. A continuation cursor adds a plus sign even if the total is absent. Duplicate claimed roots alone do not. Fixture and parser tests cover partial lists. [Inventory guide](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#aibom-ai-bill-of-materials). |
| Is Cowork enabled? | The inspector reports app, deployment, engine, Cowork state, VM and plugins when the detector supplies facts. Missing or numeric flags stay unknown. [Claude Desktop and Cowork](https://cisco-ai-defense.github.io/defenseclaw/docs/ai-discovery/inventory/#claude-desktop-and-cowork). |
| What needs attention before I configure an integration? | Setup shows missing credentials, live failing exports, required empty registries and a pending restart. Expand the metadata rows to review key status and destination redaction. No credential values are retained in the table. The config editor uses the runtime's read-only observability plan. Its live catalog returned 28 sections and two destination headers with all password values blank. [Keys](https://cisco-ai-defense.github.io/defenseclaw/docs/reference/keys/) and [destinations](https://cisco-ai-defense.github.io/defenseclaw/docs/observability/destinations/). |
| Will my settings take effect? | Gateway menu and Overview actions ask before starting, restarting or stopping. A pending config restart survives navigation, dismissal, an unrelated command, a failed restart and a later save. A successful in-app restart clears the matching reminder. It is local to this app session and installation. Unit tests cover the success and failure cases. |
| Which MCP configuration changes? | Unset describes the expected connector file and links to [MCP configuration](https://cisco-ai-defense.github.io/defenseclaw/docs/scanning/mcp-scanner/#where-defenseclaw-finds-your-servers). The [runtime writer](https://github.com/cisco-ai-defense/defenseclaw/blob/1.0.13/cli/defenseclaw/connector_paths.py#L5579-L5694) refuses Amp, Kiro and ZeptoClaw. Their inspectors supply instructions instead. Tested menu behavior and connector-specific descriptions. |
| Is my project edited directly? | The launch sheet explains copy versus live editing and links to the [session guide](https://cisco-ai-defense.github.io/defenseclaw/docs/sandboxes/first-session/). A live mount collision offers a copy, a reconnect command for Terminal or a separate deletion confirmation. No automatic deletion or relaunch. The sidebar counts pending requests and distinct actionable sandbox/host pairs. Tested duplicate ports, host normalization, and a fixture conflict. |

## Native screen review

The pairs show representative states from the initial and updated SwiftUI builds. The Runtime fixture originally shrank around its empty view and clipped its explanation. The updated harness supplies a normal window size. The fixture also supplies paginated identities and readiness failures to exercise the new states. Setup tiles can grow with their content. The updated [Claude Desktop detail](runtime-1.0.13/ux/aiDiscovery-detail-after.png) shows how an unknown Cowork state appears. All captures are from disposable development builds.

| Screen | Before | After |
| --- | --- | --- |
| Overview | [Before](runtime-1.0.13/ux/overview-before.png) | [After](runtime-1.0.13/ux/overview-after.png) |
| Runtime | [Before](runtime-1.0.13/ux/aiRuntime-before.png) | [After](runtime-1.0.13/ux/aiRuntime-after.png) |
| Agents | [Before](runtime-1.0.13/ux/inventory-identities-before.png) | [After](runtime-1.0.13/ux/inventory-identities-after.png) |
| Setup | [Before](runtime-1.0.13/ux/setup-before.png) | [After](runtime-1.0.13/ux/setup-after.png) |

## Reproduction and limits

Use the release checkout for `DEFENSECLAW_UPSTREAM_ROOT`, the selected virtual environment for `DEFENSECLAW_TEST_VENV`, and its Python executable for `DEFENSECLAW_RUNTIME_PYTHON`. The policy test otherwise defaults to an adjacent checkout, which produced three mismatched expectations locally. The selected 1.0.13 interpreter passed all nine policy checks.

- All 58 `script/test_*.sh` invocations exited successfully. The opt-in inspector script skips by default. Rerunning `bash script/test_inspector_native_layout.sh --run-gui` passed native input at 980 points and accessibility input at 1180 points. The Setup tests passed 75 generated argument lists through the installed CLI parser.
- `DEFENSECLAW_DOCS_LIVE=1 bash script/test_docs_links.sh` checked 175 links across 68 pages against the release docs source and published headings. Registry coverage includes 18 panels, 23 wizards, 12 connectors and 28 config sections.
- `python3 script/test_panel_native_smoke.py --run-gui` exercised 52 fixture views including all 18 panels, 23 setup forms, four Settings tabs and the sandbox conflict. The harness fell back to view bitmaps when macOS window capture was unavailable. The palette Run button was unavailable to the harness. AppKit logged a table delegate reentrancy warning during fixture selection. Rendering alone does not verify every control.
- The Debug Xcode build with ad hoc signing and `git diff --check` passed. No live restart, removal, export, managed deployment, install, signing for distribution or notarization was tested.
- The repository audit script returned **12 passes and two baseline failures** for each source revision. All 282 command definitions matched. The October baseline pins `00ef714b8a47f3ba90dad69b91dc8aa40c735057` and reports 80 unreviewed source differences against the bundled Mac tree. It remains unchanged pending review. Source metadata reports 1.0.0, so the audit skipped resolver override comparison. Installed dependencies passed. This is a scoped runtime check.
- Remaining UI differences include the full Cowork summary on Overview, separate notices for routing, elevated sidecar and history loading, some category-specific inventory columns, and rendering the policy body for a non-OpenShell sandbox. The existing [deliberate differences](RUNTIME_1.0.13_TUI_AUDIT_2026-12-12.md#deliberate-differences-from-the-tui) still apply.
