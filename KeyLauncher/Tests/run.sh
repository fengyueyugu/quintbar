#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source Scripts/build-config.sh
quintbar_configure_build --min-macos 13.0
mkdir -p build
xcrun swiftc -parse-as-library -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" \
    Core/Compatibility/*.swift \
    Core/DesignSystem/{GlassAppearance,Brand}.swift \
    Gestures/ShortcutChord.swift \
    Gestures/ShortcutCaptureSession.swift \
    Screenshots/SettingsDesign.swift \
    KeyLauncher/*.swift \
    KeyLauncher/Tests/main.swift \
    -o build/check-key-launcher
build/check-key-launcher
