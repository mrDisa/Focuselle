# Account development slice

Focuselle is local-first. The existing macOS database, preferences and browser/activity
records are untouched by this service. The PWA is unchanged.

This is an isolated **loopback-only test server**, not a production identity provider.
It supports real account creation, sign-in, profile verification, expiry and logout
against a dedicated SQLite database using per-account random salts, scrypt and opaque
random bearer tokens. The server stores only token digests. Account passwords and
tokens are never stored in Focuselle preferences or its database. Native sessions are
memory-only. Registration is intentionally based on a test username, not an email or
a verified identity; do not enter a real email or a reused password.

## Verify

```sh
./scripts/test-accounts.sh
```

The test creates disposable databases and checks the native client against a genuine
loopback HTTP service, including duplicate names, wrong credentials, independent
accounts, session expiry, sign-out/revocation and refresh failure after revocation.

Run an isolated native UI acceptance with a disposable account server and a
disposable planner database:

```sh
./scripts/preview-accounts.sh
```

It renders settings (local-only, signed-in, compact and test form) under
`.build/account-previews` and verifies that sign-in and logout do not change a
pre-existing local task. It also checks the guest and signed-in avatar actions,
including switching directly between Profile and General settings.

For additional development on the API, start the service in one terminal:

```sh
mkdir -p .build/account-test
python3 account-service/server.py --db .build/account-test/accounts.sqlite --port 8765
```

Use a dedicated isolated preview or test application data directory when testing,
not the installed release. Enable the UI using `FOCUS_ACCOUNT_TEST_PORT=8765`
for the test process. Open the sidebar avatar → Profile, or press ⌘, and select
Account in settings. The released build with no explicit
test port shows the local-only state and provides no sign-in or registration form.

## Production integration (not implemented)

Before public activation choose a real identity provider or audited server and public
HTTPS endpoint, with verified identity, account-recovery and deletion flows,
persistent platform-secured credentials, refresh/revocation, abuse controls, audit
and privacy-policy review. The loopback server must never be exposed publicly.

Cloud sync is a separate step. A first connection must ask whether to retain or
import local data and define conflict resolution, offline changes, deterministic
deduplication and per-account access controls. Activity syncing must have separate
consent and remain off by default. Until these are implemented no productivity
data is uploaded by Focuselle.
