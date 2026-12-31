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

"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift Tests/LocalDayTests.swift -o .build/LocalDayTests
.build/LocalDayTests
# Calendar/history and Pro engines also compile without SwiftUI or AppKit.
model=Focuselle/Models
calendar_sources=("$model/FocusTimer.swift" "$model/Records.swift" "$model/DayBook.swift" "$model/ProTemplates.swift")
for suite in DayBookTests TodayTimeSummaryModelTests CalendarGeometryModelTests ProTemplatesTests; do
    "${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
        "${calendar_sources[@]}" "Tests/$suite.swift" -o ".build/$suite"
    ".build/$suite"
done
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${calendar_sources[@]}" "$model/ProAnalytics.swift" Tests/ProAnalyticsTests.swift -o .build/ProAnalyticsTests
.build/ProAnalyticsTests
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "$model/ProPlanner.swift" Tests/ProPlannerTests.swift -o .build/ProPlannerTests
.build/ProPlannerTests Tests/ProPlannerFixtures.json
"${compiler[@]}" -swift-version 5 -D PRO_PLANNING_MODEL_TEST -module-cache-path "$PWD/.build/module-cache" \
    "${calendar_sources[@]}" "$model/ProAnalytics.swift" "$model/ProPlanner.swift" "$model/ProWorkspace.swift" \
    Tests/NativeProPlanningTests.swift Tests/NativeProGoalFactsParityTests.swift -o .build/NativeProPlanningTests
.build/NativeProPlanningTests
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "$model/DistractionAdvisor.swift" "$model/ActivityLedger.swift" "$model/ProProtection.swift" Tests/ProProtectionTests.swift -o .build/ProProtectionTests
.build/ProProtectionTests
"${compiler[@]}" -swift-version 5 -D ACCOUNT_SYNC_MODEL_TEST -module-cache-path "$PWD/.build/module-cache" \
    "${calendar_sources[@]}" "$model/AccountSync.swift" Tests/AccountSyncModelTests.swift -o .build/AccountSyncModelTests
.build/AccountSyncModelTests
"${compiler[@]}" -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/BrowserActivity.swift Tests/BrowserSnapshotModelTests.swift -o .build/BrowserSnapshotModelTests
.build/BrowserSnapshotModelTests
python3 Tests/IsolatedReviewBuildTests.py
python3 Tests/LocalizationTests.py
node --test Tests/BrowserDomainTests.mjs Tests/ProductionBrowserWorkerTests.mjs
