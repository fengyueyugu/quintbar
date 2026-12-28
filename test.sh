#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Scripts/build-config.sh
source Scripts/sources.sh
quintbar_configure_build --min-macos 13.0
export CARGO_TARGET_DIR="$PWD/build/gesture-core-macos-${QUINTBAR_MIN_MACOS}"
mkdir -p build
jobs="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

if [[ "$QUINTBAR_ENABLE_GESTURES" == "1" && "$QUINTBAR_RUST_OK" == "1" ]]; then
    "${CARGO:-cargo}" fmt --manifest-path Gestures/Core/Cargo.toml -- --check
    "${CARGO:-cargo}" test --locked --manifest-path Gestures/Core/Cargo.toml
    "${CARGO:-cargo}" clippy --all-targets --locked --manifest-path Gestures/Core/Cargo.toml -- -D warnings
else
    printf '跳过 Rust 手势核心检查：%s\n' "${QUINTBAR_GESTURES_REASON:-未检测到可用 Rust/Cargo 工具链（当前仅使用预编译缓存）}"
fi

# 1. Compatibility matrix typecheck across simulated macOS 13–27 SDKs + feature toggles.
quintbar_collect_all_sources
for sim_sdk in 13 14 15 26 27; do
    QUINTBAR_SIMULATE_SDK_MAJOR="$sim_sdk" quintbar_configure_build --min-macos 13.0
    xcrun swiftc -j "$jobs" -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors -typecheck \
        "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" "${QUINTBAR_SOURCES[@]}"
done

# Verify disabled-feature compilation combinations cleanly typecheck.
quintbar_configure_build --min-macos 13.0 --without-gestures --without-fans --without-finder
xcrun swiftc -j "$jobs" -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors -typecheck \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" "${QUINTBAR_SOURCES[@]}"

# Restore default config for unit tests.
quintbar_configure_build --min-macos 13.0

bash Core/Tests/Compatibility/run.sh

xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" \
    Core/Compatibility/*.swift Core/DesignSystem/GlassAppearance.swift \
    App/MenuBar/MenuBar*.swift App/MenuBar/SystemMenuBarOverflow.swift App/MenuBar/StatusOverflowTab.swift \
    App/Tests/MenuBarExpansion/main.swift -o build/check-menu-bar-expansion
build/check-menu-bar-expansion

xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" \
    WindowGather/WindowGatherModel.swift WindowGather/WindowGatherGroups.swift WindowGather/Tests/main.swift -o build/check-window-gather
build/check-window-gather

xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" \
    Finder/Shared/*.swift Finder/Tests/main.swift -o build/check-finder
build/check-finder

xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" \
    Finder/Shared/*.swift Finder/Extension/FinderSync.swift Finder/Tests/Menu/main.swift -o build/check-finder-menu
build/check-finder-menu

bash Finder/Tests/bridge-smoke.sh

xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" \
    Core/Compatibility/*.swift Core/DesignSystem/GlassAppearance.swift Screenshots/SettingsDesign.swift \
    Finder/Shared/*.swift Finder/Host/*.swift Finder/Tests/Destinations/main.swift -o build/check-finder-destinations
build/check-finder-destinations

if [[ "$QUINTBAR_ENABLE_GESTURES" == "1" && "$QUINTBAR_RUST_OK" == "1" ]]; then
    bash Gestures/Tests/run.sh
fi
bash Selection/Tests/run.sh

xcrun swiftc -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" \
    Core/Compatibility/*.swift Gestures/ShortcutChord.swift Gestures/ShortcutCaptureSession.swift \
    Screenshots/*.swift Screenshots/Tests/main.swift -o build/check-capture
build/check-capture

bash Scripts/test-version.sh
bash Keyboard/Tests/run.sh
bash QuickTools/Tests/run.sh
bash Shortcuts/Tests/run.sh
bash App/Tests/SystemMonitor/run.sh
bash Fans/Tests/run.sh
bash Display/Tests/run.sh
bash KeyLauncher/Tests/run.sh
bash Power/Tests/run.sh
bash CrossScreen/Tests/run.sh
bash Clipboard/Tests/run.sh
bash ImageTools/Tests/run.sh
bash ImageTranslation/Tests/run.sh
bash PDFTools/Tests/run.sh
bash AppUninstaller/Tests/run.sh
bash Scripts/test-recent.sh
bash Selection/Tests/WebFixtures/run.sh
python3 Scripts/ResourceScenarios/test-thresholds.py
