#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Tests/AccountServiceTests.py
mkdir -p .build/module-cache
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/AccountClient.swift Focuselle/Models/SupabaseAccount.swift Focuselle/Models/TelegramAvatar.swift Tests/AccountClientTests.swift -o .build/AccountClientTests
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
FOCUS_ACCOUNT_TEST_PORT="$port" .build/AccountClientTests
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/AccountClient.swift Focuselle/Models/SupabaseAccount.swift Focuselle/Models/TelegramAvatar.swift Tests/SupabaseAuthMock.swift \
    Tests/SupabaseAuthTests.swift -o .build/SupabaseAuthTests
.build/SupabaseAuthTests
# Optional real Keychain check, only on an explicitly enabled developer machine.
if [[ "${FOCUSELLE_KEYCHAIN_TEST:-0}" == 1 ]]; then
    xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" \
      Focuselle/Models/AccountClient.swift Focuselle/Models/SupabaseAccount.swift Focuselle/Models/TelegramAvatar.swift Tests/KeychainAccountTests.swift \
      -o .build/KeychainAccountTests
    .build/KeychainAccountTests
fi
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" \
    Focuselle/Models/AccountClient.swift Focuselle/Models/SupabaseAccount.swift Focuselle/Models/TelegramAvatar.swift \
    Tests/SupabaseAuthMock.swift Tests/TelegramAvatarMock.swift Tests/TelegramAvatarTests.swift -o .build/TelegramAvatarTests
.build/TelegramAvatarTests
