#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FOCUSELLE_TEST_CHECKOUT
app="$PWD/.build/TodayQueue.bundle"
mkdir -p .build/module-cache "$app/Contents/Resources"
cp pwa/day.json "$app/Contents/Resources/day.json"
cp Focuselle/Info.plist "$app/Contents/Info.plist"
python3 - "$app/Contents/Resources" <<'PY'
import json, pathlib, plistlib, sys
strings = json.loads(pathlib.Path("Focuselle/Resources/Localizable.xcstrings").read_text())["strings"]
for language in ["ru", "en"]:
    folder = pathlib.Path(sys.argv[1]) / (language + ".lproj")
    folder.mkdir(exist_ok=True)
    values = {key: item["localizations"][language]["stringUnit"]["value"] for key, item in strings.items()}
    (folder / "Localizable.strings").write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))
PY
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -j 4 -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${sources[@]}" Tests/TodayQueueTests.swift -F "$sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o .build/TodayQueueTests
# Keep an elapsed morning activity and a usable afternoon in this process only.
offset=$(( (10#$(date -u +%H) + 21) % 24 - 12 ))
TZ="$(printf 'Etc/GMT%+d' "$offset")" .build/TodayQueueTests

# Render the morning entry point in a separate guest process at 08:xx.
offset=$(( (10#$(date -u +%H) + 4) % 24 - 12 ))
TZ="$(printf 'Etc/GMT%+d' "$offset")" .build/TodayQueueTests --morning
