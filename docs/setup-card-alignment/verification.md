# Setup card alignment — 17 December 2026

The Setup grid vertically centered cards whose descriptions had different heights. The long Sandbox description produced a taller card, offsetting both edges from the other cards in its row. The Guardrail card also exceeded the minimum height in the Essentials row.

Cards now expand to their grid row's height and align their content to the top leading corner. Grid cells explicitly align to the top. Descriptions remain complete; the minimum card height, widths, spacing, colors, actions, and grouping are unchanged.

## Verification

- Based on current main `a81837990984fbae08cd729a254e341bfef22727` (release 1.1.43).
- Production Debug macOS build passed with ad-hoc signing.
- Existing Setup definition checks passed; all 75 generated wizard commands were accepted by the installed CLI parser.
- `git diff --check` passed.
- Launched a separate development preview of the production Setup view. Native snapshots at 1280 and 980 points confirm matching top/bottom edges within each row, top-aligned content, responsive column wrapping, and complete Sandbox text.
- The snapshots use the actual Setup view hosted in a temporary native renderer with a disposable config and mock CLI. Offline/unconfigured status messages are fixture data. The test host renders its own view backing store; it does not capture or drive the user's desktop.
- Desktop automation was unavailable because the tool sandbox rejects a configured symlinked writable root. Interactive desktop behavior was not tested. The cosmetic change does not alter controls or command execution.
- The installed app and live runtime configuration were not replaced. Changes are isolated on `kobrien/fix/setup-card-alignment`.

| Width | Before | After |
| --- | --- | --- |
| 1280 points (five columns) | [Before](setup-before-1280.png) | [After](setup-after-1280.png) |
| 980 points (three columns) | [Before](setup-before-980.png) | [After](setup-after-980.png) |
