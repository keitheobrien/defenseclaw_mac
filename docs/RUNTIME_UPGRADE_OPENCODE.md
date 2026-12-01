# OpenCode runtime upgrade preparation

OpenCode V2 keeps a background server and its loaded DefenseClaw plugin after its window closes. The DefenseClaw 1.0.10 release installer rejects runtime replacement while OpenCode or Amp still holds the old plugin. DefenseClawMac previously reached that check only after downloading and staging the release, then summarized the installer's `✗` failure as a generic exit code.

The app now checks for recognized native OpenCode and Amp processes before downloads, administrator gateway stop, ownership repair, or runtime replacement. Only this account's processes whose kernel executable path matches an installed launcher are recognized. Paths are canonicalized consistently across macOS aliases. Interpreted wrappers and processes started after this check remain covered by the release installer's final guard; its original error is now visible in Settings and the update banner.

When only OpenCode remains, Settings and the banner offer **Stop OpenCode and Upgrade…**. Save work and close OpenCode windows. Confirming the action can interrupt active OpenCode work. The confirmation applies to the selected installation, CLI, and release, including an already-confirmed source-to-release switch.

A terminal client can outlive `opencode service stop` and start the service again. The confirmed retry closes verified OpenCode terminal processes for the current account first, then runs `service stop` through the verified V2 executable. Before sending a graceful termination signal to a terminal process, the app rechecks its installed executable path, account, and process start time. A process that survives or restarts is listed by PID and the upgrade pauses. Amp and unsupported background processes need to be closed manually. The stop and upgrade are recorded in one cancellable Activity operation.

Reopen OpenCode after the upgrade so it loads the updated plugin.

## Verification

On December 1, 2026, an OpenCode **2.3.2** terminal client was still running and had started a replacement background service. Closing that client before stopping the service let the installed Mac app upgrade the live runtime from **1.0.10** to **1.0.11**. The CLI reported 1.0.11 and gateway health returned HTTP 200 afterward. Native UI tests use a disposable runtime (1.0.0 → 1.0.1), fake V2 service, and synthetic data; they do not reinstall or downgrade the live runtime.

```sh
./script/test_runtime_upgrade_agents.sh
./script/test_cli_cancellation.sh
./script/test_gateway_administrator.sh
./script/test_runtime_ui_compatibility.sh
python3 script/test_panel_native_smoke.py --run-upgrade-gui
# Focused native UI rerun:
python3 script/test_panel_native_smoke.py --run-opencode-upgrade-gui
xcodebuild -project DefenseClawMac.xcodeproj -scheme DefenseClawMac \
  -configuration Debug -destination 'generic/platform=macOS' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
git diff --check
```

The focused suite covers native process detection, account/path isolation, V2 version validation, the reported installer error, missing consent, successful stop, Amp, V1, version/stop failure, respawn, cancellation, process-scan failure, and installation reselection. It also checks a real process with a controlling terminal, stale process identity, and the order in which the client and server are stopped. The native fixture exercises the recovery screen, the real confirmation dialog and Cancel action, stale-release consent, Activity output, and a successful confirmed retry.

## Screenshots

All screenshots use synthetic data. The before image reproduces the previous generic error in the native Settings view.

![Before: generic installer failure](../images/runtime-upgrade-opencode/before.png)

![After: explanation and recovery action](../images/runtime-upgrade-opencode/after.png)

[Previous service-only confirmation](../images/runtime-upgrade-opencode/confirmation.png) · [Updated blocker with process ID](../images/runtime-upgrade-opencode/terminal-retry.png)

![Updated confirmation before closing OpenCode terminal sessions](../images/runtime-upgrade-opencode/terminal-confirmation.png)

## Release 1.1.37 compatibility scope

Release 1.1.37 targets DefenseClaw runtime **1.0.10**. The current upstream comparison was taken at `217eec59579c3c25e788ee291f720b2e8486dd63` on 2026-11-23; upstream source metadata still reports 1.0.0, while the installed wheel and published runtime report 1.0.10. Runtime help, packaged dependencies, setup catalog, config version 9, and flat-release packaging contracts passed the read-only audit. Upgrade preparation, flat-runtime packaging, compatibility-audit, and gateway-signing regression suites passed.

The broader compatibility audit is not fully green: the existing Mac command palette contains 249 of the runtime's 281 registry entries. Every existing command has matching arguments; the 32 missing entries cover routing, substrate, and Cowork setup. The palette is unchanged by this release. The saved source-comparison baseline also predates current upstream and standalone-app changes; it has not been rewritten to hide that drift. These are pre-existing feature-parity limitations, not a full-app compatibility certification. Native UI coverage for this release is the upgrade workflow described above; unrelated live integrations and clean-machine installation are not certified by these tests.
