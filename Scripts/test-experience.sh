#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/build-config.sh
source Scripts/sources.sh
quintbar_configure_build --min-macos 13.0
mkdir -p build/experience
quintbar_collect_all_sources --no-main
xcrun swiftc -whole-module-optimization -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors -parse-as-library \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" "${QUINTBAR_SOURCES[@]}" Scripts/ExperienceTests/*.swift -o build/experience/check
build/experience/check "$@"
