#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != --consent ]]; then
    echo 'Usage: bash scripts/test-limits-live.sh --consent (real TextEdit, disposable history)'
    exit 2
fi
./scripts/build.sh
sparkle_sdk=$(./scripts/prepare-sparkle.sh)
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
app="$PWD/.build/FocuselleLimitsLive.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>FocuselleLimitsLive</string>
<key>CFBundleIdentifier</key><string>dev.focuselle.limits-live</string>
<key>CFBundleName</key><string>Focuselle Limits Check</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${sources[@]}" Tests/ActivityLimitsLive.swift -F "$sparkle_sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$sparkle_sdk" -lsqlite3 -o "$app/Contents/MacOS/FocuselleLimitsLive"
codesign --force --sign - "$app"
"$app/Contents/MacOS/FocuselleLimitsLive" --consent
