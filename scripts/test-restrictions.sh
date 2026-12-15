#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
if [[ "$(uname -s)" == Darwin ]]; then
    compiler=(xcrun swiftc)
else
    compiler=("${SWIFTC:-swiftc}")
fi
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Tests/AppRestrictionTests.swift -o .build/AppRestrictionTests
.build/AppRestrictionTests
