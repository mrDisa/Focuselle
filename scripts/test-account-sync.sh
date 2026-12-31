#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${sources[@]}" Tests/SupabaseAuthMock.swift Tests/AccountSyncTests.swift -F "$sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o .build/AccountSyncTests
.build/AccountSyncTests
.build/AccountSyncTests --manual-calendar
.build/AccountSyncTests --calendar-time-boundary
