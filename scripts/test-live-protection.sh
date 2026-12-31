#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FOCUSELLE_TEST_CHECKOUT
bundle="$PWD/.build/LiveShield.bundle"
mkdir -p .build/module-cache "$bundle/Contents/Resources"
cp pwa/day.json "$bundle/Contents/Resources/day.json"
cp Focuselle/Info.plist "$bundle/Contents/Info.plist"
python3 - "$bundle/Contents/Resources" <<'PYCODE'
import json,pathlib,sys
catalog=json.loads(pathlib.Path("Focuselle/Resources/Localizable.xcstrings").read_text())
for lang in sorted({lang for entry in catalog["strings"].values() for lang in entry.get("localizations",{})}):
    folder=pathlib.Path(sys.argv[1])/(lang+".lproj")
    folder.mkdir(exist_ok=True)
    (folder/"Localizable.strings").write_text("\n".join(json.dumps(key,ensure_ascii=False)+" = "+json.dumps(entry["localizations"][lang]["stringUnit"]["value"],ensure_ascii=False)+";" for key,entry in catalog["strings"].items())+"\n")
PYCODE
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -j 4 -D PRO_FLOW_TESTS -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${sources[@]}" Tests/SupabaseAuthMock.swift Tests/PlanNavigationTests.swift Tests/AccountSyncTests.swift Tests/LiveProProtectionTests.swift \
    -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o .build/LiveProProtectionTests
if [[ "${FOCUSELLE_LIVE_BUILD_ONLY:-0}" != 1 ]]; then .build/LiveProProtectionTests; fi
