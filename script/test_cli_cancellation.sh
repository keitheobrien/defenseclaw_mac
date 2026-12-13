#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-cancellation-tests.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT
MODULE_CACHE="$BUILD_DIR/ModuleCache"
mkdir -p "$MODULE_CACHE"

CLANG_MODULE_CACHE_PATH="$MODULE_CACHE" xcrun swiftc \
  -module-cache-path "$MODULE_CACHE" \
  "$ROOT/DefenseClawMac/DataLayer/InstallationContext.swift" \
  "$ROOT/DefenseClawMac/DataLayer/ConfigStore.swift" \
  "$ROOT/DefenseClawMac/DataLayer/CLIRunner.swift" \
  "$ROOT/DefenseClawMac/DataLayer/RuntimeUpgradeAgents.swift" \
  "$ROOT/DefenseClawMac/DataLayer/GatewayAdminProtocol.swift" \
  "$ROOT/DefenseClawMac/DataLayer/GatewayAdministratorClient.swift" \
  "$ROOT/DefenseClawMac/DataLayer/AlertDispositionCommand.swift" \
  "$ROOT/DefenseClawMac/DataLayer/CommandRegistry.swift" \
  "$ROOT/DefenseClawMac/DataLayer/CommandLineModel.swift" \
  "$ROOT/DefenseClawMac/DataLayer/CommandActivityStore.swift" \
  "$ROOT/DefenseClawMac/DataLayer/DocsLinks.swift" \
  "$ROOT/Tests/CLICancellationTests.swift" \
  -o "$BUILD_DIR/CLICancellationTests"

"$BUILD_DIR/CLICancellationTests"
