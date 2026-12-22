#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
source Scripts/build-config.sh
quintbar_configure_build --min-macos 13.0
mkdir -p build
xcrun swiftc -j 6 -parse-as-library -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" Core/Compatibility/*.swift Core/DesignSystem/{GlassAppearance,Brand}.swift \
    Gestures/ShortcutChord.swift Gestures/ShortcutCaptureSession.swift Gestures/GestureBindings.swift \
    Screenshots/SettingsDesign.swift Shortcuts/*.swift QuickTools/*.swift Power/*.swift Fans/*.swift \
    App/MenuBar/MenuBar*.swift App/MenuBar/{SystemMenuBarOverflow,StatusOverflowTab,StatusItemController}.swift \
    App/Monitor/*.swift App/Tests/MonitorPanel/Check.swift -o build/check-monitor-panel
build/check-monitor-panel
