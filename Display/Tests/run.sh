#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build
xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos13.0" -warnings-as-errors \
  Display/DisplayHiDPI.swift \
  Display/DisplayAssistantTypes.swift \
  Display/DisplayBrightnessEngine.swift \
  Display/DisplayModeCatalog.swift \
  Display/DisplayModeController.swift \
  Display/Tests/main.swift -o build/check-display-hidpi
build/check-display-hidpi
