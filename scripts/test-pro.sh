#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
model=Focuselle/Models
# Independent native engines: fixture-only, no production services.
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" "$model/ProPlanner.swift" Tests/ProPlannerTests.swift -o .build/ProPlannerTests
.build/ProPlannerTests Tests/ProPlannerFixtures.json
xcrun swiftc -swift-version 5 -D PRO_PLANNING_MODEL_TEST -module-cache-path "$PWD/.build/module-cache" "$model/FocusTimer.swift" "$model/Records.swift" "$model/DayBook.swift" "$model/ProTemplates.swift" "$model/ProAnalytics.swift" "$model/ProPlanner.swift" "$model/ProWorkspace.swift" Tests/NativeProPlanningTests.swift Tests/NativeProGoalFactsParityTests.swift -o .build/NativeProPlanningTests
.build/NativeProPlanningTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" "$model/FocusTimer.swift" "$model/Records.swift" "$model/DayBook.swift" "$model/ProTemplates.swift" Tests/ProTemplatesTests.swift -o .build/ProTemplatesTests
.build/ProTemplatesTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" "$model/FocusTimer.swift" "$model/Records.swift" "$model/DayBook.swift" "$model/ProTemplates.swift" "$model/ProAnalytics.swift" Tests/ProAnalyticsTests.swift -o .build/ProAnalyticsTests
.build/ProAnalyticsTests
xcrun swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" "$model/DistractionAdvisor.swift" "$model/ActivityLedger.swift" "$model/ProProtection.swift" Tests/ProProtectionTests.swift -o .build/ProProtectionTests
.build/ProProtectionTests
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" "$model/AccountClient.swift" "$model/SupabaseAccount.swift" "$model/TelegramAvatar.swift" "$model/ProEntitlement.swift" Tests/ProEntitlementTests.swift -o .build/ProEntitlementTests
.build/ProEntitlementTests
node Tests/ProCheckoutTests.mjs
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" "$model/AccountClient.swift" "$model/SupabaseAccount.swift" "$model/TelegramAvatar.swift" "$model/ProEntitlement.swift" Tests/ProCheckoutTests.swift -o .build/ProCheckoutTests
.build/ProCheckoutTests
