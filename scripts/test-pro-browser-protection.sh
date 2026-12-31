#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/DistractionAdvisor.swift Focuselle/Models/ActivityLedger.swift Focuselle/Models/ProProtection.swift \
    Focuselle/Models/ActivityTracker.swift Focuselle/Models/BrowserActivity.swift Tests/ProBrowserBridgeProtectionTests.swift -o .build/ProBrowserBridgeProtectionTests
xcrun swiftc -module-cache-path "$PWD/.build/module-cache" BrowserIntegration/BridgeState.swift BrowserIntegration/Host.swift -o .build/FocuselleBrowserHostFixture
# The integrated harness and protocol test both use this exact production host.
FOCUS_BROWSER_HOST="$PWD/.build/FocuselleBrowserHostFixture" python3 Tests/BrowserHostRuntimeTests.py
node --test Tests/BrowserDomainTests.mjs Tests/ProductionBrowserWorkerTests.mjs
.build/ProBrowserBridgeProtectionTests

if [[ "${FOCUSELLE_CHROMIUM_PILOT:-0}" == 1 ]]; then
    node Tests/ChromiumProtectionPilot.mjs
fi
