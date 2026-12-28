#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh
sdk="$(./scripts/prepare-sparkle.sh)"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find Focuselle -name '*.swift' ! -path '*/App/*' -print | sort)
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path "$PWD/.build/module-cache" \
    "${sources[@]}" Tests/SupabaseAuthMock.swift Tests/TelegramAvatarMock.swift scripts/preview-accounts.swift -F "$sdk" -framework Sparkle \
    -Xlinker -rpath -Xlinker "$sdk" -lsqlite3 -o .build/AccountPreview
test_dir=$(mktemp -d)
pid=""
cleanup() {
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  rm -f "$test_dir/accounts.sqlite" "$test_dir/server.log"
  rmdir "$test_dir" 2>/dev/null || true
}
trap cleanup EXIT
python3 account-service/server.py --db "$test_dir/accounts.sqlite" --port 0 > "$test_dir/server.log" &
pid=$!
for ((i=0;i<50;i++)); do
    [[ -s "$test_dir/server.log" ]] && break
    sleep 0.1
done
port=$(sed -n 's|^Focuselle TEST account service: http://127.0.0.1:||p' "$test_dir/server.log")
[[ "$port" =~ ^[0-9]+$ ]]
FOCUS_ACCOUNT_TEST_PORT="$port" .build/AccountPreview
