#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/quintbar-plugin-workbench.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
mkdir -p build/plugin-tests/workbench
for sample in palette class-bell; do
    HOME="$scratch" /usr/bin/python3 -I -B docs/plugins/v1/qbplugin.py pack "docs/plugins/v1/examples/$sample" --output-dir "$scratch" --install --wait 0 >/dev/null
done
source Scripts/build-config.sh
source Scripts/sources.sh
quintbar_configure_build --min-macos 13.0
quintbar_collect_all_sources --no-main
xcrun swiftc -whole-module-optimization -swift-version 5 -target "$QUINTBAR_TARGET" -warnings-as-errors -parse-as-library \
    "${QUINTBAR_SWIFT_COMPAT_FLAGS[@]}" "${QUINTBAR_SOURCES[@]}" App/Tests/UserPlugins/{Services,Runtime,WebView}.swift \
    App/Tests/UserPlugins/Workbench/Verify.swift -o build/plugin-tests/workbench/check
build/plugin-tests/workbench/check "$scratch" "$PWD/build/plugin-tests/workbench"
