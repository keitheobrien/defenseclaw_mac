#!/bin/bash
# Copyright 2026 Cisco Systems, Inc. and its affiliates
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/defenseclaw-runtime-1014.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT

xcrun swiftc -module-cache-path "$BUILD_DIR/ModuleCache" \
    "$ROOT/DefenseClawMac/DataLayer/AIDefenseInspection.swift" \
    "$ROOT/DefenseClawMac/DataLayer/EmergencyStop.swift" \
    "$ROOT/DefenseClawMac/DataLayer/CommandRegistry.swift" \
    "$ROOT/DefenseClawMac/DataLayer/CommandLineModel.swift" \
    "$ROOT/Tests/Runtime1014Tests.swift" -o "$BUILD_DIR/Runtime1014Tests"
"$BUILD_DIR/Runtime1014Tests"
