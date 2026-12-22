#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source Scripts/build-config.sh
quintbar_configure_build --min-macos 13.0
out="$PWD/build/quick-tools"
mkdir -p "$out"
if [[ "${1:-}" == "--ui" ]]; then
    xcrun swiftc -parse-as-library Scripts/MakeIcon.swift -o "$out/MakeIcon"
    "$out/MakeIcon" "$out/AppIcon.iconset" App/Assets/QuintBarIcon.png
    "$out/MakeIcon" --pack-icns "$out/AppIcon.iconset" "$out/AppIcon.icns"
fi
xcrun swiftc -j 8 -parse-as-library -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" Core/Compatibility/*.swift Core/DesignSystem/{GlassAppearance,Brand}.swift \
    Gestures/ShortcutChord.swift Gestures/ShortcutCaptureSession.swift Gestures/GestureBindings.swift \
    Screenshots/SettingsDesign.swift Shortcuts/*.swift QuickTools/*.swift QuickTools/Tests/*.swift \
    -o "$out/check-quick-tools"
"$out/check-quick-tools" "$@"
