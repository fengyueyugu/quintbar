#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/quintbar-compat-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

# 1. Verify Scripts/build-config.sh matrix logic & auto-degradation
bash -c '
set -euo pipefail
source Scripts/build-config.sh

# Simulated SDK 13 + clamping of < 13.0 min-macos
QUINTBAR_SIMULATE_SDK_MAJOR=13 quintbar_configure_build --min-macos 12.0 2>/dev/null
[[ "$QUINTBAR_MIN_MACOS" == "13.0" ]]
[[ "$QUINTBAR_SDK_MAJOR" == "13" ]]
[[ " ${QUINTBAR_SWIFT_COMPAT_FLAGS[*]} " == *" QUINTBAR_SDK_EXPLICIT "* ]]
[[ " ${QUINTBAR_SWIFT_COMPAT_FLAGS[*]} " != *" QUINTBAR_SDK_MACOS_14 "* ]]

# Simulated SDK 14 clamping when min-macos > SDK
QUINTBAR_SIMULATE_SDK_MAJOR=14 quintbar_configure_build --min-macos 15.0 2>/dev/null
[[ "$QUINTBAR_MIN_MACOS" == "14.0" ]]
[[ " ${QUINTBAR_SWIFT_COMPAT_FLAGS[*]} " == *" QUINTBAR_SDK_MACOS_14 "* ]]
[[ " ${QUINTBAR_SWIFT_COMPAT_FLAGS[*]} " != *" QUINTBAR_SDK_MACOS_15 "* ]]

# Explicit feature pruning
quintbar_configure_build --min-macos 13.0 --without-gestures --without-fans --without-finder
[[ "$QUINTBAR_ENABLE_GESTURES" == "0" && "$QUINTBAR_ENABLE_FANS" == "0" && "$QUINTBAR_ENABLE_FINDER" == "0" ]]
[[ " ${QUINTBAR_SWIFT_COMPAT_FLAGS[*]} " == *" QUINTBAR_DISABLE_GESTURES "* ]]
[[ " ${QUINTBAR_SWIFT_COMPAT_FLAGS[*]} " == *" QUINTBAR_DISABLE_FANS "* ]]
[[ " ${QUINTBAR_SWIFT_COMPAT_FLAGS[*]} " == *" QUINTBAR_DISABLE_FINDER "* ]]

# Missing Rust auto-degrades in default mode, fails in --strict mode
CARGO=/nonexistent/cargo quintbar_configure_build --min-macos 13.0
[[ "$QUINTBAR_ENABLE_GESTURES" == "0" ]]
if CARGO=/nonexistent/cargo quintbar_configure_build --min-macos 13.0 --strict 2>/dev/null; then
    echo "FAIL: --strict must reject missing Rust" >&2
    exit 1
fi
echo "PASS: build-config.sh SDK detection, clamping, pruning, and Rust auto-degradation"
'

# 2. Compile and run Swift compatibility checks under simulated SDK 13 (degraded) and default SDK
source Scripts/build-config.sh
QUINTBAR_SIMULATE_SDK_MAJOR=13 quintbar_configure_build --min-macos 13.0 --without-gestures --without-fans --without-finder
xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" Core/Compatibility/*.swift Core/Tests/Compatibility/main.swift \
    -o "$scratch/compat-sdk13-pruned"
"$scratch/compat-sdk13-pruned"

quintbar_configure_build --min-macos 13.0
xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" Core/Compatibility/*.swift Core/Tests/Compatibility/main.swift \
    -o "$scratch/compat-default"
"$scratch/compat-default"
