#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source Scripts/build-config.sh
quintbar_configure_build --min-macos 13.0
mkdir -p build
files=(
    Core/Compatibility/*.swift
    CrossScreen/CrossScreenTypes.swift
    CrossScreen/CrossScreenIdentity.swift
    CrossScreen/CrossScreenWire.swift
    CrossScreen/CrossScreenTransport.swift
    CrossScreen/CrossScreenTelemetry.swift
    CrossScreen/CrossScreenSession.swift
    CrossScreen/CrossScreenEnvironment.swift
    CrossScreen/CrossScreenBLEService.swift
    CrossScreen/CrossScreenSettingsStore.swift
    CrossScreen/CrossScreenLinkController.swift
    CrossScreen/Tests/main.swift
)
xcrun swiftc -j 8 -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" "${files[@]}" -o build/check-crossscreen
build/check-crossscreen
