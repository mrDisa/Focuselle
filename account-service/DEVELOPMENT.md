# Focuselle account integration and test service

Focuselle is local-first. The existing macOS database, preferences and browser/activity
records are untouched by this service. The PWA is unchanged.

`server.py` is an isolated **loopback-only test server**, not the production identity provider. The Mac app uses the configured hosted Supabase Auth project for release builds.
It supports real account creation, sign-in, profile verification, expiry and logout
against a dedicated SQLite database using per-account random salts, scrypt and opaque
random bearer tokens. The server stores only token digests. Account passwords and
tokens are never stored in Focuselle preferences or its database. Loopback test sessions are
memory-only. Test registration is intentionally based on a test username, not an email or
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

It renders the dedicated profile and authentication views (local-only, signed-in, compact and test form) under
`.build/account-previews` and verifies that sign-in and logout do not change a
pre-existing local task. It also checks the guest and signed-in avatar actions,
including switching directly between Profile and General settings. It also checks
first-launch optional authentication, skip and successful sign-in to onboarding,
restart and cancellation, and preserving existing onboarding progress.

For additional development on the API, start the service in one terminal:

```sh
mkdir -p .build/account-test
python3 account-service/server.py --db .build/account-test/accounts.sqlite --port 8765
```

Use a dedicated isolated preview or test application data directory when testing,
not the installed release. Enable the UI using `FOCUS_ACCOUNT_TEST_PORT=8765`
for the test process. Open the sidebar avatar → Profile, then choose sign-in.
On a genuinely fresh local database the app offers optional authentication before
onboarding. General settings remain available via ⌘,. A development build without a hosted configuration or explicit test port shows the local-only state.

## Release status and remaining gates

The Mac Early Access release uses a dedicated Supabase project and a deployed Telegram chat
broker, not the loopback test server. Sign-in remains optional; workspace sync is opt-in and
guarded by account isolation and optimistic revisions (see below). Telegram was exercised in
the native preview. Full cross-device acceptance, public email confirmation/recovery delivery,
account deletion and privacy-policy review remain separate tasks. Passive website/application
history is not uploaded; the loopback server must never be exposed publicly.

## Hosted Supabase Auth and Telegram (native Mac)

This branch includes a direct HTTPS client for the official Supabase Auth API
without introducing new Swift package dependencies into the existing CLI build.
The release Info.plist configures only the dedicated Focuselle project's public endpoint and publishable client key; development may override those public values. Never reuse another app's project.

### Public application configuration

For a development process set:

- `FOCUSELLE_SUPABASE_URL`: `https://<20-character-project-ref>.supabase.co`
- `FOCUSELLE_SUPABASE_PUBLISHABLE_KEY`: project publishable key (legacy anon JWT
  accepted only if its role and project ref match).
- `FOCUSELLE_TELEGRAM_ENABLED=1`: set only after the Telegram provider is configured
  and tested. Otherwise its button is disabled honestly.
- `FOCUSELLE_TELEGRAM_BOT_ENABLED=1`: opt in only after configuring and end-to-end testing
  the independent `custom:telegram-bot` provider. The same native PKCE flow uses that
  provider as primary; regular `custom:telegram` stays available if enabled. No
  auto-linking or fallback between identities is performed.

For a signed Finder-launchable app the equivalent optional Info.plist keys are
`FocuselleSupabaseURL`, `FocuselleSupabasePublishableKey`, and Boolean
`FocuselleTelegramEnabled`, `FocuselleTelegramBotEnabled`. Configure them before signing; the release ships only public values. **Never** bundle a service_role or secret API key, Telegram bot token, OIDC
client secret or private credential. The client rejects non-HTTPS and non-project hosts
and refuses elevated keys.

### Telegram official OIDC fallback

In BotFather's mini app choose the Focuselle bot → Login Widget → OpenID Connect.
Add the exact Supabase callback `https://<project-ref>.supabase.co/auth/v1/callback`.
Copy the Login Widget Client ID and Client Secret (not the general Bot API token)
into the Supabase Dashboard's Custom OAuth/OIDC provider settings:

- identifier: `custom:telegram`, type: OIDC, name: Telegram
- issuer: `https://oauth.telegram.org`
- scopes: `openid profile`, email optional: true, PKCE enabled
- leave nonce validation on; use server-verified issuer/audience/signature
- configure Supabase's application Redirect URLs with the exact native callback:
  `dev.focuselle.auth://signin/callback`

The native app uses ASWebAuthenticationSession with a fresh random PKCE verifier,
accepts only its exact callback scheme/host/path and a single code parameter,
then exchanges the code on the same HTTPS Supabase project. Supabase performs the
provider-side state/nonce/token validation, including Telegram's JWKS; no Telegram
secret or provider ID token enters the native app. Phone access is not requested by the OIDC fallback. The native app displays the
profile photo from the OIDC snapshot only when its URL belongs to Telegram's
allowlisted CDN, with bounded raster decoding and an in-memory cache; otherwise
it displays initials. For native primary chat login and current avatar retrieval, see the deployed [broker guide](telegram-broker/DEPLOYMENT.md) and [avatar guide](telegram-broker/TELEGRAM_AVATAR.md).
Supabase Auth versions before v2.196.0 had a Telegram signing-algorithm issue; verify
the hosted provider accepts the current signing algorithm before activation.

### Secondary email login

Enable Email/password and Confirm email in Supabase; configure Site URL to the
Focuselle landing page. Registration sends an email request and does not sign in an
unconfirmed user. Following a standard confirmation link verifies the address; return
to Focuselle and sign in using the password. PKCE protects browser link redirects
from leaking bearer tokens; the native app does not import email-link callbacks.
If a signup confirmation template includes `{{ .Token }}`, the native six-digit
code option verifies it directly. The default SMTP service only serves authorized
team addresses with tight limits. New Free projects cannot customize built-in email
templates without custom SMTP, a Send Email hook, or an upgrade. Configure a real
sender and test both email confirmation and recovery before public rollout.

### Sessions and privacy

Project-namespaced macOS Keychain stores only the Supabase access/refresh session,
never passwords, OTP codes or productivity records. The app verifies restored
sessions online, refreshes near expiry, persists rotating tokens, and identifies
offline cached profiles honestly. Logout deletes local credentials and revokes
only the current server session when possible; offline revocation is reported as
unconfirmed. The separate opt-in sync client uses a dedicated RLS-protected RPC (below); no uploaded settings or raw website/app activity. No RLS migration is needed for Auth's own verified user identity. Account recovery, deletion and identity linking remain separate release gates.

Official references:
- [Supabase Custom OAuth/OIDC Providers](https://supabase.com/docs/guides/auth/custom-oauth-providers)
- [Supabase Telegram configuration example](https://supabase.com/docs/guides/self-hosting/self-hosted-custom-oauth-providers)
- [Telegram Login OIDC](https://core.telegram.org/bots/telegram-login)
- [Supabase PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow)
- [Supabase Auth REST](https://supabase.com/docs/reference/self-hosting-auth)
- [Supabase email templates](https://supabase.com/docs/guides/auth/auth-email-templates)
- [Supabase custom SMTP](https://supabase.com/docs/guides/auth/auth-smtp)
- [Supabase API keys](https://supabase.com/docs/guides/getting-started/api-keys)

Run the hosted API contract tests with the existing `./scripts/test-accounts.sh`.
They use an HTTPS URLProtocol mock that intercepts every request; no email,
Telegram browser session, live project or real password is needed. An optional
`FOCUSELLE_KEYCHAIN_TEST=1 ./scripts/test-accounts.sh` exercises one random,
disposable Keychain namespace and deletes it immediately. This verifies the actual
Keychain API on the developer Mac; persistence across separately signed production
upgrades still needs acceptance. `./scripts/preview-accounts.sh` captures the
Telegram-first page (wide light and compact dark), secondary email flow and a
mock-authenticated Telegram profile with unchanged local records.

### Normal browser OAuth

On macOS the app first checks Launch Services for the exact registered
`dev.focuselle.auth://signin/callback` handler and whether another instance with
the same bundle identifier is running. If the callback is routed unambiguously
to this bundle, NSWorkspace opens the HTTPS authorization URL in the default
browser (normally a tab; browser preferences control this). Otherwise it keeps
the existing system authentication window. It does not change default handlers.
One pending attempt accepts only the strict callback format, has a five-minute
timeout, can be cancelled in Focuselle, and ignores late / unrelated URLs; PKCE
still validates the code on the server. Closing the browser alone cannot notify
the app, so cancel in Focuselle or wait for timeout. With a custom URL scheme,
PKCE prevents other apps from redeeming an intercepted code, but they could
interfere with delivery; the fallback minimizes that risk for parallel builds.
No redirect allowlist changes, callback or verifier logging, or credentials on
local disk are introduced by this change.

### Native polling for Telegram bot login

With `FocuselleTelegramBotEnabled` the native app requests the outer Supabase PKCE
authorization and validates the two redirects to the configured project broker and
Focuselle-owned static pairing page. Only the pairing `start`, `pin`, fixed bot name
and `mode=native` reach the default browser. The browser and CSRF capabilities stay
in memory in Focuselle; the app polls the broker, finishes after approval and
redeems the validated Supabase callback and outer PKCE code itself. No Chrome or
Launch Services callback is necessary for this bot route. The normal Telegram OIDC
route remains unchanged. Timeout is five minutes; denial, expiration, network
failure and user cancellation stop the attempt, without persisting an account.

The mock client tests assert exact public routes and redirect status codes,
capability isolation, Origin and Bearer/CSRF requirements, duplicate fragment
rejection, state matching, hostile redirects, pending-to-approved, denial, expiry,
network failure and cancellation. The integration requires the static auth page
that supports the four-field `mode=native` fragment before activation.

### Verified Telegram bot profile photo

Bot sessions do not read user-supplied avatar URLs. After a successful login,
verified restore/profile refresh, or app activation Focuselle requests the exact
configured project `GET /functions/v1/telegram-avatar` using the active user
access token and public project key. The server verifies the immutable provider
identity and obtains the current Telegram photo. The client never possesses a
Telegram bot token, never follows redirects and never attaches a session token
to the public Telegram CDN used by ordinary Telegram OIDC.

The bot endpoint accepts 200 JPEG/PNG/WebP (max one MiB, static verified raster,
max 4096px and 16MP, downsampled to 256px); 204 clears the avatar; 401/403 clears
it without fabricating a session logout. A transient failure leaves the old
photo in memory only for the same verified account. The request is debounced
for 60 seconds between meaningful refreshes; a rotated token cancels stale work
and a change of identity or logout clears the photo and cancels outstanding
work. The photo is never written to disk. Changes made while Focuselle remains
open are picked up at the next eligible account refresh, not continuously polled.

## Account synchronization (first stage, opt-in)

Sync is disabled until a verified Focuselle account explicitly chooses to enable
it. There are two choices: a separate clean account workspace, or *copy* existing
local tasks, subtasks, goals, completed/interrupted focus sessions, visits and goal
history. Guest SQLite and preferences are never moved/deleted. Copy removes device
app/site automation associations from the transmitted goals. An existing account
cache is not overwritten by an import with differing local IDs. Subsequent login
reopens only the explicitly enabled account's cache, including offline use after
prior verified sign-in; sign-out/disable returns to the guest workspace, preserving
both copies. Active timer state is device-local and saved/paused when leaving a
scope; sync and conflict apply defer whenever a timer/activity is active. The
first-stage `DayBook` (activity plans, custom activities, habits, activity history)
is scoped locally but **not synchronized**; neither are time blocks, presets,
active timer state, passive browser/app history, app/site rules, preferences or
secrets. Today's goal snapshot is recomputed locally; historical daily goal totals
are transferred as one aggregated record per day and goal (no app/site identifiers,
no sum of two device totals). Conflicting snapshots require explicit choice.

Each record revision is checked by one authenticated RPC; deletes are durable
null-payload tombstones. A conflict rejects the whole write batch and preserves
local records. Explicit resolution keeps either local or server versions only
for conflict keys; unrelated local edits survive. Triple divergence during network
round trips is also a conflict. A remotely deleted task/goal with a locally edited
subtask, recorded session or goal association is a related-record conflict, so a
foreign-key cascade cannot silently erase the local work. Choosing the local side
may explicitly restore the deleted parent; the server side retains the deletion. A later retry is idempotent if a request committed
but its response was lost. Remote snapshots are verified before atomic SQLite
apply with revision checkpoint; deleted task references are normalized using the
existing foreign keys while history retains its recorded title. No account data
is sent while signed out or before opt-in. The sync client only contacts the
configured project's `/rest/v1/rpc/focuselle_sync_exchange` with the active user
Bearer and publishable apikey; never use service role in an app. All server rows
are scoped to `auth.uid()`, direct table access is revoked and RLS is enabled.
The bounded first-stage full-history protocol rejects more than 10,000 rows or
oversize payloads rather than silently truncating (which could imply deletions).

Before enabling a production UI: review and test
`account-service/telegram-broker/supabase/migrations/20261228233000_focuselle_account_sync.sql`
in a disposable PostgreSQL/Supabase instance, verify RLS and authenticated RPC
isolation with two users, and only then explicitly apply to the dedicated
Focuselle project (never a different project). Review the updated opt-in copy and
privacy notice. The migration is additive; disabling the client UI does not delete
cloud records. No cloud migration is applied by the native development slice.

Run `./scripts/test-account-sync.sh` for the real AppState two-device integration
against injected HTTPS mocks and disposable SQLite/defaults. It tests explicit
opt-in, copy versus clean guest, goal/task/session/visit/day snapshots, conflict
resolution, related-record conflict (new subtask and recorded time versus deleted
parent), tombstones, logout/disable scope isolation, corrupted destination cache
fail-closed handling and concurrent changes.

### Calendar workspace migration (v3)

Apply `20261231140000_focuselle_workspace_sync.sql` only after
`20261228233000_focuselle_account_sync.sql` exists in the dedicated Focuselle
project. The migration is forward-only and transactional; the previous focus
RPC and its data are unchanged. v3 covers all native day record types, including
Pro templates/preferences, and v2 filters them without altering existing Pro
records. The account-scoped CAS lock and rollback ensure focus/calendar updates
commit together; review decisions and their associated entries are checked before
commit. Deterministic imported event/recurrence IDs remain idempotent and deletes
leave tombstones. Neither guest records nor active timers enter the API.

Verification in SQL Editor (no user rows are read):

```sql
select to_regprocedure('public.focuselle_workspace_exchange_v3(jsonb,jsonb)') as v3,
       to_regprocedure('public.focuselle_workspace_exchange(jsonb,jsonb)') as v2,
       has_function_privilege('authenticated','public.focuselle_workspace_exchange_v3(jsonb,jsonb)','execute') as authenticated_can_call,
       has_function_privilege('anon','public.focuselle_workspace_exchange_v3(jsonb,jsonb)','execute') as anon_can_call,
       has_table_privilege('authenticated','public.focuselle_day_sync_records','select') as direct_read;
```

Expected: both procedures exist, authenticated=true, anon=false, direct_read=false.
The migration sends `NOTIFY pgrst, 'reload schema'` on commit. Do **not** run
`tests/workspace-sync.sql` in production: it creates synthetic UUIDs and tests
mutable data, and is only for a disposable database with fixture `auth.uid()`.
Actual PostgreSQL 17.12 tests passed all day kinds, Unicode, review related
records, mixed partition rollback, optimistic revisions, stale resurrection,
private role grants and separate users. Four simultaneous independent edits
at the same revision produced one winner and three conflicts. Native portable
AccountSyncModelTests additionally passed 500 deterministic randomized races.
