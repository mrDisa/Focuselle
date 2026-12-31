#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="${1:-951308eff4df1deb34e6e3801d35f980fe6c84c7}"
mkdir -p .build/keychain-upgrade .build/module-cache
fixture="$PWD/.build/keychain-upgrade"
git show "$base:Focuselle/Models/SupabaseAccount.swift" > "$fixture/PreviousSupabaseAccount.swift"
# The previous release used the login keychain implicitly. Inject ONLY the
# disposable test keychain selector into that historical source; no change
# to its authentication, session, namespace, label or migration logic.
python3 - "$fixture/PreviousSupabaseAccount.swift" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
needle='struct KeychainAccountSessionStore: AccountSessionStore {\n    let namespace: String'
assert s.count(needle)==1
s=s.replace(needle,needle+'\n    let keychain: SecKeychain?\n    let fixtureAccess:SecAccess?\n    init(namespace:String,keychain:SecKeychain?=nil,fixtureAccess:SecAccess?=nil){self.namespace=namespace;self.keychain=keychain;self.fixtureAccess=fixtureAccess}')
needle='kSecAttrAccount as String: "session-v1",\n         kSecAttrSynchronizable as String: false]'
assert s.count(needle)==1
s=s.replace(needle,needle[:-1]+',kSecMatchSearchList as String: [keychain!]]')
needle='params.merge(attributes) { _, value in value }\n            status = SecItemAdd'
assert s.count(needle)==1
s=s.replace(needle,'params.merge(attributes) { _, value in value }\n            params.removeValue(forKey:kSecMatchSearchList as String)\n            params[kSecUseKeychain as String]=keychain!\n            params[kSecAttrAccess as String]=fixtureAccess!\n            status = SecItemAdd')
p.write_text(s)
PY
common=(Focuselle/Models/AccountClient.swift Focuselle/Models/TelegramAvatar.swift Tests/SupabaseAuthMock.swift Tests/KeychainUpgradeTests.swift)
xcrun swiftc -D LEGACY_KEYCHAIN_FIXTURE -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" "${common[@]}" "$fixture/PreviousSupabaseAccount.swift" -o "$fixture/Previous"
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/module-cache" "${common[@]}" Focuselle/Models/SupabaseAccount.swift -o "$fixture/Current"
codesign --force --sign - --identifier dev.focuselle.fixture.previous "$fixture/Previous"
codesign --force --sign - --identifier dev.focuselle.fixture.current "$fixture/Current"
testdir="$(mktemp -d "${TMPDIR:-/tmp}/focuselle-upgrade-keychain-XXXXXX")"
cleanup(){ # Only this test keychain; never the login keychain.
    if [[ -f "$testdir/fixture.keychain-db" || -f "$testdir/fixture.keychain" ]]; then
        security delete-keychain "$testdir/fixture.keychain" >/dev/null 2>&1 || true
    fi
    rm -rf "$testdir"
}
trap cleanup EXIT
export FOCUSELLE_FIXTURE_KEYCHAIN_PASSWORD="$(uuidgen)"
"$fixture/Previous" legacy "$testdir/fixture.keychain" "$fixture/Previous" "$fixture/Current"
"$fixture/Current" migrate "$testdir/fixture.keychain" "$fixture/Previous" "$fixture/Current"
"$fixture/Current" reopen "$testdir/fixture.keychain" "$fixture/Previous" "$fixture/Current"
"$fixture/Current" logout "$testdir/fixture.keychain" "$fixture/Previous" "$fixture/Current"
