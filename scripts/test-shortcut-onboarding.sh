#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != "--skip-build" ]]; then FOCUS_CODE_SIGN_IDENTITY=- ./scripts/build.sh; fi
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -j 4 -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${sources[@]}" Tests/ShortcutOnboardingTests.swift -F "$sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o .build/ShortcutOnboardingTests
.build/ShortcutOnboardingTests
