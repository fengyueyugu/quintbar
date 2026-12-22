#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
mkdir -p build
xcrun swiftc -swift-version 5 -warnings-as-errors Core/Compatibility/QuintBarCapabilities.swift \
  Fans/Fan{Controller,Temperature,Receipt,ServiceProtocol,Authorization}.swift \
  App/Monitor/{SystemSample,SystemMonitor,MonitorStatus,MonitorHardware,MonitorProcesses}.swift App/Tests/SystemMonitor/Check.swift -o build/check-system-monitor
build/check-system-monitor "$@"
