#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/{FocusTimer,Records,DayBook,ProTemplates,ProAnalytics,ActivityLedger,DistractionAdvisor,ProTimeReview}.swift \
    Tests/ProWeekBreakdownTests.swift -o .build/ProWeekBreakdownTests
.build/ProWeekBreakdownTests
