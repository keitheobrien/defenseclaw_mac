# Runtime 1.0.11: vault and skill inventory

Verified December 1, 2026 against runtime release `64d928b0b29c720fe0cd43ab3fb0157c58be7f85` (tag `1.0.11`) and the installed `/Users/kobrien/.defenseclaw/.venv/bin/defenseclaw` reporting `1.0.11`. The Mac change starts from merged main `ee24f7b0feab08e652e56c7d57d186d6d09d8541` (app 1.1.39); this is a development build, not a new published app release. Upstream main reported `51c387ac3f879427596744bd02ccfdd76b699500` during inspection; this integration targets the published tag.

## Delivered behavior

- Sandboxes includes a **Vault (Preview)** card even when sandbox execution is off, so credentials can be prepared before starting a sandbox. It reads `sandbox vault list --json`, displays names, host bindings, source/capture information, status, usage and reported storage protection. It supports add, replace, bind, rename, confirm and remove through the selected runtime's CLI and Activity.
- Vault editor values use `SecureField`, are cleared on submission/cancel/disappearance, and travel via stdin with `--value-stdin`. Neither values nor partial value hints appear in argv or Activity. All vault mutation output, including arbitrary failure output, is omitted from Activity; failures retain exit status and safe guidance. Captured credentials require explicit confirmation; removing one explains that running sandboxes retain their existing credential until stopped.
- Mutations honor managed read-only access, upgrade exclusion, installation generation and load/error state. Switching installation resets the vault view and closes pending sheets. Older runtimes report that the vault is unsupported. The palette includes `sandbox vault list` only on runtime 1.0.11+.
- **AI Discovery → Skills** projects `evidence[type=skill_entry].skill` from the authenticated AI usage endpoint into searchable rows and selected-row details. It retains SHA-256, content-read status, scope, home-relative location, unverified author/description/version, plugin identity/version/author/enablement, and manifest hash/size. Raw paths and manifest text are not retained. Project locations stay hidden. Observations for different products and sandboxes remain distinct even when their content hashes match.
- Discovery state describes the containing runtime signal, not a separate per-file change history. Partial inventory remains visibly incomplete. Missing rich metadata remains unknown; `unreadable`, `symlink` and `too_large` are not displayed as clean scans. Hashes do not imply trust. The existing Skills management catalog retains its own governance actions; discovery rows do not acquire mutation authority.
- Advanced runtime settings expose `ai_discovery.include_skill_content_hashes`, opt-in `ai_discovery.include_skill_manifests`, and `openshell.vault.auto_capture`. Help explains that manifest sharing sends SKILL.md text and these settings require 1.0.11. They use the existing reviewed runtime configuration writer.

The vault is adapted from the runtime tag's Mac implementation and TUI intents, with stronger output suppression, installation guards, storage reporting and availability before sandbox setup.

## Verification

| Operation | Result | Evidence / limits |
| --- | --- | --- |
| Fresh Debug application compile | PASS | `xcodebuild` with ad-hoc signing and isolated DerivedData; no Swift compiler warnings. Xcode's usual no-AppIntents metadata warning remains. |
| Vault logic | PASS | `script/test_sandbox_vault.sh`: 128 checks for validation, argv/stdin separation, metadata-only decoding, status, confirmation, unsupported runtime, managed failures and queued refresh. |
| Private Activity output | PASS | `script/test_cli_cancellation.sh`: real subprocess emits stdin; Activity remains free of that output while streaming and retains only the approved summary. Existing cancellation/upgrade exclusion tests pass. |
| Skill wire contract | PASS | `script/test_discovered_skill_inventory.sh`: full rich metadata, old/malformed records, partial/empty inventory, project privacy, hash validation, plugin enabled/unknown states, search projection and product/sandbox identity. |
| Runtime command/settings contracts | PASS | `script/test_runtime_contract_surfaces.sh`, `script/test_runtime_1010_features.sh`; generated registry contains all 282 upstream entries and vault version gating. |
| Repository test sweep | PASS with one skip | 50 shell scripts exercised: 49 pass after the two environment corrections below; `test_inspector_native_layout.sh` reports its existing opt-in skip. |
| Runtime 1.0.11 vault operations | PASS | Actual installed CLI against a disposable home/config with `DEFENSECLAW_VAULT_STORE=file`: add, list, show, replace, bind, rename, remove. Values entered through stdin; list/show omit values. Temporary directory removed. No live vault or Keychain mutations. |
| Live AI usage API | PASS | Selected installation's loopback endpoint returned HTTP 200, 163 signals and 116 skill entries; all 116 carried rich metadata. Output retained only counts and field names, never raw inventory or credentials. No scan triggered. |
| Native vault UI | PASS | Disposable native app using the production views: loaded metadata and storage, selected captured entry, opened confirmation and cancelled, opened masked Add form and cancelled. Mutations were refused by the fixture CLI. |
| Native skill UI | PASS | Disposable native app: opened Skills tab, selected row/details, observed partial/unreadable status, entered a no-match search using native key events, cleared it and restored selection. |
| macOS Keychain sealing, automatic prompt capture, real sandbox placeholder substitution | NOT TESTED | Runtime-owned behaviors; no real credential, provider request, sandbox session or Keychain changes used for verification. |
| Managed fleet and external manifest delivery | NOT TESTED | No MDM/remote telemetry integration exercised. |

The initial repository sweep used its scripts' default sibling source/runtime paths. `test_policy_catalog.sh` and `test_sandbox_models.sh` then passed when explicitly pointed at the selected installation and release tag:

```sh
DEFENSECLAW_RUNTIME_PYTHON=/Users/kobrien/.defenseclaw/.venv/bin/python ./script/test_policy_catalog.sh
DEFENSECLAW_UPSTREAM_ROOT=/private/tmp/defenseclaw-1.0.11-source ./script/test_sandbox_models.sh
```

The compatibility audit's historical source baseline is **not recertified**. It predates the standalone app's accumulated changes; the tag was inspected as a Git archive, so the audit itself labels its source revision `unknown` (the independently verified tag SHA is above). Source metadata also reports 1.0.0 while the packaged installed CLI reports 1.0.11; installed package dependencies and executable contracts passed. No baseline hashes were rewritten merely to make this audit green. This report establishes the scoped feature integration, not blanket mainline parity.

## Native screenshots

Synthetic data only, in a separately identified disposable app with startup/monitoring disabled. The before view is the unchanged mainline Sandboxes view; after views use this branch's production components.

![Before: Sandboxes without a vault](../images/runtime-1.0.11/sandboxes-before.png)

![After: vault metadata and controls](../images/runtime-1.0.11/vault-after.png)

![Add a credential with masked input](../images/runtime-1.0.11/vault-add.png)

![Skill inventory and selected metadata](../images/runtime-1.0.11/skills-after.png)
