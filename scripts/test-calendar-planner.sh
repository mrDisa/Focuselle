#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/.build/calendar-preview"
mkdir -p "$out"
FOCUS_BUILD_APP="$out/Focuselle.app" ./scripts/build.sh
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -j 4 -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" "${sources[@]}" \
    Tests/CalendarPlannerTests.swift -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o "$out/CalendarPlannerTests"
"$out/CalendarPlannerTests"
