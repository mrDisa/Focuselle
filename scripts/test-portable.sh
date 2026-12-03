#!/bin/bash
# Foundation-only model and browser tests. Native UI/host acceptance still needs macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
if [[ "$(uname -s)" == Darwin ]]; then compiler=(xcrun swiftc); else compiler=("${SWIFTC:-swiftc}"); fi
./scripts/test-restrictions.sh
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Tests/DistractionAdvisorTests.swift -o .build/DistractionAdvisorTests
.build/DistractionAdvisorTests
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Tests/FocusTimerTests.swift -o .build/FocusTimerTests
.build/FocusTimerTests
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Tests/ReportRangeTests.swift -o .build/ReportRangeTests
.build/ReportRangeTests
node --test Tests/BrowserDomainTests.mjs Tests/ProductionBrowserWorkerTests.mjs
