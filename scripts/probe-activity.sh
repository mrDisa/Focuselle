#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/activity-probe .build/module-cache
compile=(xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$PWD/.build/module-cache")
if [[ "${1:-}" == --test ]]; then
    "${compile[@]}" Probes/ActivityMonitor/ProbeTimeline.swift Tests/ActivityProbeTests.swift -o .build/activity-probe/tests
    exec .build/activity-probe/tests
fi
"${compile[@]}" Probes/ActivityMonitor/ProbeTimeline.swift Probes/ActivityMonitor/main.swift -o .build/activity-probe/monitor
exec .build/activity-probe/monitor "$@"
