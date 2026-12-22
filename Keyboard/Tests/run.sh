#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source Scripts/build-config.sh
quintbar_configure_build --min-macos 13.0
mkdir -p build
options=(Keyboard/Tests/*.swift)
binary=build/check-keyboard
if [[ "${1:-}" == "--ui" ]]; then
    options+=(-D QUINTBAR_KEYBOARD_UI_FIXTURE Keyboard/Tests/UI/*.swift)
    binary=build/check-keyboard-ui
fi
xcrun swiftc -j 8 -parse-as-library -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" Core/Compatibility/*.swift Core/DesignSystem/GlassAppearance.swift \
    Gestures/ShortcutChord.swift Gestures/ShortcutCaptureSession.swift Screenshots/SettingsDesign.swift \
    Keyboard/*.swift "${options[@]}" -o "$binary"
"$binary" "$@"
