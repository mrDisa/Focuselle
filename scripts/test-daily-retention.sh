#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
FOCUS_CODE_SIGN_IDENTITY=- ./scripts/build.sh
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' -print | sort)
xcrun swiftc -j 4 -D FOCUS_WINDOW_TESTS -parse-as-library -swift-version 5 \
    -module-cache-path "$PWD/.build/module-cache" "${sources[@]}" Tests/DailyRetentionTests.swift \
    -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o .build/DailyRetentionTests
.build/DailyRetentionTests
