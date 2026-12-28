# Telegram chat OAuth2 broker: deployment and verification guide

This directory contains a Deno Edge Function and Postgres migration, plus an optional
static browser page. Keep the existing official Telegram OIDC provider untouched.
The standalone Python implementation remains a reference integration test.

## Why an independent provider
Supabase Auth, not the broker, must issue the real Supabase session. Use a separate
generic OAuth2 provider named `custom:telegram-bot` (not the existing
`custom:telegram` OIDC). Stable broker subject is `tg-chat:<verified Telegram numeric ID>`.
OIDC subjects may differ from Telegram ID. Do not silently link accounts or assume a
username/email proves ownership. Account linking requires both identity proofs,
authenticated existing account, immutable server-side identity mapping, explicit
linking and conflict tests. Keep current sign-in enabled until this is solved.

## Browser hosting choices
Hosted Supabase **rewrites GET HTML to plain text without its custom-domain add-on**:
https://supabase.com/docs/guides/functions/limits. Do not ship the pure Edge HTML option
on its default host. Prefer the no-custom-domain mode using a manually approved static HTTPS
page (dedicated origin ideally; existing GitHub Pages is usable only if the entire origin is
trusted, with no unsafe service worker, third-party script or same-origin page compromise).
For the Focuselle release, the isolated static page is deployed at the configured dedicated HTTPS origin. Confirm the live headers before redeployment.

Build: `python3 static/build.py <20-char-project-ref> /path/to/telegram-login.html`.
For a dedicated Netlify static site, use an empty output directory and append
`--netlify-headers`: the builder generates both HTML and `_headers` (refuses to
overwrite existing header config). Do not host it alongside unrelated sites or scripts.
Netlify serves custom headers for files in the static publish directory, not reverse
proxy responses: https://docs.netlify.com/manage/routing/headers/. Disable any script
injection, preview drawer or redirects for this dedicated production origin. Verify
all aliases have strict response headers with curl and a real browser after publishing.
The build accepts only public project ref, pins backend URL in source and CSP, and computes
exact SHA-256 CSP hashes. Serve this one page via a known static HTTPS host. Configure
Referrer-Policy: no-referrer, X-Content-Type-Options: nosniff, Cache-Control: no-store and
CSP `frame-ancestors 'none'` response headers if host supports them; these stronger
headers are production requirements, especially clickjacking defense. The page itself
has CSP with no external scripts/styles/resources, pinned connect target, no forms.
The static host must not log or persist the fragment. Backend uses a 303 to exact
configured page with one-time browser capability, start capability, PIN and CSRF in
fragment (never query); page clears fragment synchronously before requests, keeps credentials
only in memory, uses exact Origin CORS and bearer browser capability plus CSRF for finish.
Refresh restarts the sign-in. No third-party cookies. Never send these capabilities to analytics.
Review the gateway logging of authorization responses before live deployment; redact Location,
cookies, bearer and CSRF headers from any telemetry. Static page MUST be opened directly as top
level, not an iframe. Dedicated custom domain mode instead uses Secure HttpOnly SameSite=Lax
host-only cookie, POST finish with Origin and HMAC CSRF and same-origin polling.
In custom domain mode configure BROKER_BROWSER_PAGE unset and exact browser origin to a
custom Supabase domain; the provider authorize URL must use that domain. Cookie
is host-only (no Domain), path-scoped to `/functions/v1/telegram-broker/`, rejects
duplicate cookies, and POST finish checks exact Origin plus per-browser CSRF. Do
not share its origin with untrusted same-origin code; path alone is not isolation.

## Deploy only after explicit production gate
1. Confirm this bot is dedicated to Focuselle. Rotate any exposed bot token using BotFather; never paste it into a chat, repo, logs,
   app or shared shell history. Keep it in a password manager. Assign independent
   random 32+ byte URL-safe values for client secret, webhook secret, PIN key
   (`openssl rand -hex 32` produces acceptable alphabets).
2. In disposable local Supabase project (CLI from this directory; existing project
   migration history must not be overwritten), apply migration
   `supabase/migrations/20261228211000_telegram_chat_broker.sql`. Production: review
   and apply **only this migration**, using SQL editor or project's established migration
   workflow. The private schema must not be exposed; RPC granted only service_role.
   The service-role key available by default in Edge runtime is confidential and used
   exclusively for a fixed RPC, not clients, not returned to browser. Validate privilege
   denial for anon/authenticated in deployment, no unexpected default grants. Set a scheduled
   server-side expiry purge (flows/tokens/updates/rates) even during idle periods.
3. In Supabase Edge secrets or a local mode-600 temporary env file removed after CLI
   upload (not tracked), set:
   - BROKER_CLIENT_ID: a fixed unique OAuth client ID (URL-safe)
   - BROKER_CLIENT_SECRET: independent confidential generated value
   - BROKER_WEBHOOK_SECRET: independent generated value; same value in Telegram setWebhook
   - BROKER_PIN_KEY: independent HMAC generated value
   - BROKER_BOT_USERNAME: verified bot username without @
   - BROKER_BOT_ID: verified numeric bot ID (Bot API getMe, new token, server-only)
   - BROKER_BROWSER_ORIGIN: exact static HTTPS origin, or approved Supabase custom domain
   - BROKER_BROWSER_PAGE: exact HTTPS .html URL in static mode; no query/fragment
   - SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase runtime.
   - The webhook response directly sends messages and callback answers. For the avatar proxy and post-confirmation message edit, set `FOCUSELLE_AVATAR_BOT_TOKEN` through Edge secret manager
     (Dashboard Edge Functions → Secrets), never through native code. Webhook setup
     requires the rotated token server-side only; in a secured terminal use an
     interactive masked prompt and HTTPS Bot API call without logging auth data.
4. Deploy only the `telegram-broker` function with `verify_jwt=false` as configured;
   this is not a project-wide setting. Each path authenticates itself or pins exact
   OAuth client/redirect. Confirm Edge public routing, body limit, no-store, exact
   CORS/Origin, no secrets logged, distinct route parsing, response rewriting behavior.
   Provider base is `https://<project-ref>.supabase.co/functions/v1/telegram-broker`
   (custom-domain option: authorization URL must use that custom domain instead).
   Bot webhook URL is base + /webhook; using Telegram setWebhook set secret_token
   and allowed_updates ["message","callback_query"]. Verify getWebhookInfo and
   actual Telegram chat with synthetic/test account; don't replace another bot webhook.
5. In Supabase custom providers configure manual OAuth2 `custom:telegram-bot`;
   exact base + /authorize, /token, /userinfo; confidential client id/secret as
   above; scope profile only (no email scope, no openid), optional email, PKCE enabled.
   Upstream callback **exactly** `https://<project-ref>.supabase.co/auth/v1/callback`;
   no wildcard or dynamic redirect. The application uses existing native Supabase
   callback/PKCE exchange, not provider access token. No fabricated email/JWT.
   Confirm real provider state, scope, token auth method, PKCE and userinfo claims
   are compatible; adapt only documented formats with tests.
6. Verify real end-to-end sign-in, Supabase UUID and session, refresh, logout,
   second device, malicious redirects, denied/replayed/expired requests, simultaneous
   token submissions, distinct identities, existing user linking policy, rate throttling
   and account lifecycle. Confirm physical Mac Apple ASWebAuthenticationSession can
   open Telegram and return via callback. Test static host headers and browser console.
   Review global resource limits and add trusted gateway WAF/IP limits before public use;
   don't trust user-supplied forwarding headers. Rate counters bound valid operation
   arrivals (global and per browser/actor), local cleanup, application body limits;
   global fixed-window limits are intentionally conservative and can be exhausted by
   abuse. Invalid schema/credential traffic is rejected before DB but needs gateway limits
   for CPU/network. Also assess PostgreSQL lock throughput under legitimate traffic.
7. Do not alter app's login provider until actual live acceptance and account-linking
   decisions are made. A provider deployment candidate is not "signed in".

## Tests / limitations
- `node --test tests/handler.test.mjs`: test Fetch API Edge handler using mocked RPC,
  exact callback & claims, static fragment, CORS & CSRF, webhook spoofing, token auth,
  cookie flags. Does not verify Deno gateway or actual Postgres.
- `python3 -m unittest -v test_broker.py`: full reference HTTP + SQLite proof,
  including concurrent code race, expiration and invalid requests.
- `tests/state.sql`: real Postgres transactional smoke assertions including grants,
  complete state machine, actor mismatch, PKCE and one-time exchange; run in disposable
  Supabase DB with psql. Requires PostgreSQL and Supabase roles.
- `tests/concurrency.py`: guarded disposable database test (requires an empty
  local `focuselle_broker_test` database, PGHOST=127.0.0.1,
  PGDATABASE=focuselle_broker_test, FOCUSELLE_BROKER_DISPOSABLE=1 and PSQL/PGPORT as
  applicable). Exercises 8 flows using 32 independent finish requests and 32
  independent token exchanges, lock-delay expiration and simultaneous same-user
  claims. It truncates only the dedicated broker tables; never invoke on a real DB.
- Verified in a disposable Debian cloud environment: PostgreSQL 17.12 migration,
  state.sql, independent-connection concurrency, expiry under lock and rollback all
  passed; Deno 2.9.10 check of index.ts and all five Fetch handler tests passed.
  No actual Supabase deployment/run or Netlify/Telegram live session yet.
- Provider token limited to 60 seconds and profile scope; no arbitrary JWT issuance.
  Token userinfo read may retry within TTL; authorization code consumed exactly once.
  No current avatar endpoint until verified provider identity linkage and secure Bot
  API image proxy are implemented; see DEVELOPMENT.md.
- SQL uses advisory lock across operations to serialize atomic state changes and
  avoid per-identity races. Test workload with independent concurrent connections,
  rather than claiming Postgres race proof from SQLite.

## Rollback
First keep/re-enable original official OIDC method and disable new provider, then delete
only this dedicated bot's webhook (never delete other applications' webhook). Disable the Edge
function; remove dedicated secret values. Once all requests expire, optionally run
`supabase/rollback.sql` only after verifying no other objects depend on private schema.
This deletes ephemeral broker state, not Supabase accounts/identities. Never delete or
merge user accounts as part of rollback. Remove static page if published; rotate compromised
secrets, verify logs and preserve an incident trail.
