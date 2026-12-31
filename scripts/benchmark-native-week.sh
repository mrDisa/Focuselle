#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
xcrun swiftc -O -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
  Focuselle/Models/{FocusTimer,Records,DayBook,ProTemplates,ProAnalytics,CalendarReminders,ActivityLedger,DistractionAdvisor,ProTimeReview}.swift \
  Tests/NativeWeekPerformance.swift -o .build/NativeWeekPerformance
.build/NativeWeekPerformance
