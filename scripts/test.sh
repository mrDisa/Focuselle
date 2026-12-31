#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/test-restrictions.sh
./scripts/test-accounts.sh
./scripts/test-calendar-reminders.sh
./scripts/test-pro.sh
./scripts/test-workspace-modal.sh
./scripts/test-workspace-dialog-router.sh
mkdir -p .build/module-cache
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Tests/DistractionAdvisorTests.swift -o .build/DistractionAdvisorTests
.build/DistractionAdvisorTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift Focuselle/Models/ProProtection.swift Focuselle/Models/ActivityTracker.swift Focuselle/Models/BrowserActivity.swift \
    Tests/ActivityTrackingTests.swift -o .build/ActivityTrackingTests
.build/ActivityTrackingTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift Focuselle/Models/ProProtection.swift Focuselle/Models/ActivityTracker.swift Focuselle/Models/BrowserActivity.swift \
    Tests/NotificationTests.swift -o .build/NotificationTests
.build/NotificationTests
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Tests/FocusTimerTests.swift -o .build/FocusTimerTests
.build/FocusTimerTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift Focuselle/Models/DayBook.swift Focuselle/Models/ProTemplates.swift \
    Tests/DayBookTests.swift -o .build/DayBookTests
.build/DayBookTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift Focuselle/Models/DayBook.swift Focuselle/Models/ProTemplates.swift \
    Tests/TodayTimeSummaryModelTests.swift -o .build/TodayTimeSummaryModelTests
.build/TodayTimeSummaryModelTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift Focuselle/Models/DayBook.swift Focuselle/Models/ProTemplates.swift \
    Tests/CalendarGeometryModelTests.swift -o .build/CalendarGeometryModelTests
.build/CalendarGeometryModelTests
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift \
    Focuselle/Models/SessionController.swift Focuselle/Storage/Database.swift \
    Focuselle/Storage/FocusStore.swift Tests/StorageTests.swift -lsqlite3 -o .build/StorageTests
.build/StorageTests
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Focuselle/Storage/Database.swift Focuselle/Storage/FocusStore.swift Tests/GoalTests.swift \
    -lsqlite3 -o .build/GoalTests
.build/GoalTests
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Focuselle/Models/SessionController.swift Focuselle/Storage/Database.swift \
    Focuselle/Storage/FocusStore.swift Tests/GoalAutomationTests.swift -lsqlite3 -o .build/GoalAutomationTests
.build/GoalAutomationTests
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Tests/ReportRangeTests.swift -o .build/ReportRangeTests
.build/ReportRangeTests

xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift Tests/LocalDayTests.swift -o .build/LocalDayTests
.build/LocalDayTests
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift \
    Focuselle/Models/SessionController.swift Focuselle/Storage/Database.swift \
    Focuselle/Storage/FocusStore.swift Tests/TaskTimeTests.swift -lsqlite3 -o .build/TaskTimeTests
.build/TaskTimeTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/FocusTimer.swift Focuselle/Models/Records.swift \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift \
    Focuselle/Models/BrowserActivity.swift Focuselle/Models/ProProtection.swift Focuselle/Models/ActivityTracker.swift \
    Focuselle/Storage/Database.swift Focuselle/Storage/FocusStore.swift Tests/WebsitePlanRestrictionTests.swift \
    -lsqlite3 -o .build/WebsitePlanRestrictionTests
.build/WebsitePlanRestrictionTests
node --test Tests/BrowserDomainTests.mjs
node --test Tests/ProductionBrowserWorkerTests.mjs
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" \
    BrowserIntegration/BridgeState.swift BrowserIntegration/Host.swift -o .build/BrowserHostTests
FOCUS_BROWSER_HOST="$PWD/.build/BrowserHostTests" python3 Tests/BrowserHostRuntimeTests.py
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/BrowserActivity.swift Tests/BrowserSnapshotModelTests.swift -o .build/BrowserSnapshotModelTests
.build/BrowserSnapshotModelTests
python3 Tests/IsolatedReviewBuildTests.py
python3 Tests/LocalizationTests.py
python3 Tests/UpdatePackagingTests.py
bash scripts/test-update-signing.sh

python3 Tests/ReleaseSigningTests.py

./scripts/test-updates.sh
