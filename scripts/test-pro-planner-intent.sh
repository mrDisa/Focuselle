#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FOCUSELLE_TEST_CHECKOUT
if [[ ! -d .build/Focuselle.app ]] ; then ./scripts/build.sh; fi
sdk="$(./scripts/prepare-sparkle.sh)"
out="$PWD/.build/planner-intent"
mkdir -p "$out/module-cache"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -j 4 -D PRO_FLOW_TESTS -parse-as-library -swift-version 5 -module-cache-path "$out/module-cache" \
    "${sources[@]}" Tests/SupabaseAuthMock.swift Tests/PlanNavigationTests.swift Tests/AccountSyncTests.swift Tests/ProPlannerIntentFlowTests.swift \
    -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o "$out/ProPlannerIntentFlowTests"
"$out/ProPlannerIntentFlowTests"
