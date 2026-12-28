#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
source Scripts/build-config.sh
quintbar_configure_build --min-macos 13.0
mkdir -p build
files=(
    Core/Compatibility/*.swift
    Core/DesignSystem/GlassAppearance.swift
    Screenshots/SettingsDesign.swift
    Gestures/ShortcutChord.swift
    Gestures/ShortcutCaptureSession.swift
    CrossScreen/*.swift
    CrossScreen/Tests/UI/main.swift
)
xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" "${files[@]}" -o build/check-crossscreen-ui
build/check-crossscreen-ui
