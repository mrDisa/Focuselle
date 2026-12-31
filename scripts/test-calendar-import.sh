#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset FOCUSELLE_TEST_CHECKOUT
app="$PWD/.build/Import.bundle"
mkdir -p .build/module-cache "$app/Contents/Resources"
cp pwa/day.json "$app/Contents/Resources/day.json"
cp Focuselle/Info.plist "$app/Contents/Info.plist"
# CLT does not ship xcstringstool. Compile the same catalog into .strings here.
python3 - "$app/Contents/Resources" <<'PY'
import json, pathlib, sys
catalog = json.loads(pathlib.Path('Focuselle/Resources/Localizable.xcstrings').read_text())
languages = sorted({lang for entry in catalog['strings'].values() for lang in entry.get('localizations', {})})
for lang in languages:
    folder = pathlib.Path(sys.argv[1]) / (lang + '.lproj')
    folder.mkdir(exist_ok=True)
    rows = []
    for key, entry in catalog['strings'].items():
        value = entry['localizations'][lang]['stringUnit']['value']
        rows.append(json.dumps(key, ensure_ascii=False) + ' = ' + json.dumps(value, ensure_ascii=False) + ';')
    (folder / 'Localizable.strings').write_text('\n'.join(rows) + '\n')
PY
xcrun swiftc -D ICS_MODEL_TEST -module-cache-path "$PWD/.build/module-cache" Focuselle/Models/{FocusTimer,Records,DayBook,ProTemplates,CalendarImport}.swift Tests/CalendarImportModelTests.swift -o .build/CalendarImportModelTests
.build/CalendarImportModelTests
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -j 4 -D PRO_FLOW_TESTS -D CALENDAR_TRANSFER_TEST -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${sources[@]}" Tests/SupabaseAuthMock.swift Tests/PlanNavigationTests.swift Tests/AccountSyncTests.swift Tests/CalendarImportTests.swift -F "$sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o .build/CalendarImportTests
.build/CalendarImportTests
