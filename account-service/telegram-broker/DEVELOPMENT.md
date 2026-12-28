# Telegram chat sign-in broker — isolated local proof of concept

**Status: runnable loopback-only protocol / integration tests, not production-enabled.**
Existing `custom:telegram` OIDC, email auth, native UI and the published release
are unchanged. The proof never contacts Telegram or Supabase, never reads a
bot token and cannot listen on a public interface. Do not tunnel or deploy its
Python development HTTP listener.

## Why a separate OAuth2 provider

Supabase supports custom OAuth2 providers whose authorization, token and userinfo
endpoints are supplied by the owner. It performs the provider token exchange
server-side and creates the real Supabase user/session. Telegram chat messages
alone are not Supabase credentials; the broker must be an actual provider, not a
client that tries to forge a JWT, mint synthetic email users or fabricate a session.
This design uses a separate `custom:telegram-bot` provider with `email_optional`
and PKCE. It cannot replace or silently coalesce the current `custom:telegram` OIDC
identity. Both are different provider namespaces.

### Flow and entry points

1. Native Focuselle begins its **existing client PKCE** flow against Supabase Auth,
   with provider `custom:telegram-bot`, scope `profile`, and its exact allowed
   `dev.focuselle.auth://signin/callback`. Keep the native verifier in memory.
2. Supabase starts its separate upstream OAuth2 code + S256 PKCE request to the
   broker `GET /authorize`. The broker pins the one Supabase callback and exact
   broker client ID. It rejects missing/duplicate/unknown parameters, bad scope,
   state, insecure PKCE method and arbitrary callbacks. Supabase owns the OAuth
   state; the broker stores the opaque value and returns it unchanged.
3. Broker returns a minimal browser page: an 8-digit **pairing code only in this
   page**, a button linking to `https://t.me/<bot>?start=<random-43-character>`
   and a same-origin poll. A separate 256-bit browser cookie is HttpOnly,
   host-only, SameSite=Strict, short-lived, and never sent to Telegram. On real
   HTTPS deployment it must also be Secure (`__Host-` cookie prefix).
4. A private Telegram `/start` update claims the pending flow for authenticated
   `from.id`; the bot asks the user to type `/confirm <their browser code>`. No
   code is sent to chat by the server, so forwarding the start link alone cannot
   complete login. Only the same private chat/actor can pair. Five wrong attempts
   cancel the flow. Pairing is not login: the bot then shows explicit inline
   confirm/deny buttons bound to a separate one-time capability (within Telegram's
   callback-data length limit). The Telegram user should approve only a login they
   initiated; no scheme can prevent a person consciously following a phisher's
   instructions. No phone number, chat history or plan data requested.
5. The public `POST /webhook` endpoint strictly compares
   `X-Telegram-Bot-Api-Secret-Token` before accepting the body. It records update
   IDs to reject replay, checks that the message/callback originated in the same
   private chat from a human and, for callbacks, that the inline keyboard message
   comes from the configured bot. A successful response contains a Bot API
   `sendMessage` or `answerCallbackQuery` method; Telegram permits invoking a Bot
   API method via webhook response. The PoC does not send anything to a real chat.
6. The browser polls `GET /status` using only the cookie, then navigates to
   `/finish` when approved/denied. It receives a 303 redirect to the pinned
   Supabase callback with the original state and one-use upstream code (or
   access_denied). No tokens in Telegram or a callback to the native app directly.
7. Supabase calls `POST /token` using its configured confidential client credentials
   (Basic or form body, never both) and upstream PKCE verifier. The broker binds
   code, verifier, client and redirect; a transaction consumes the code atomically
   and creates a short-lived, opaque, hashed-at-rest provider access token. No
   refresh token. Supabase requests `GET /userinfo` with Bearer access token,
   receiving `id`, `sub`, verified Telegram `telegram_id`, display name and
   optional username. No email, passwords, privilege claims or fabricated email.
8. Supabase creates its own authenticated session and redirects to the existing
   native callback. Native exchanges its **own original PKCE** code on the same
   Supabase project and stores the Supabase session in Keychain. There are two
   independent PKCE layers, not a direct Telegram-to-native token transfer.

The browser is still needed for the standard Supabase OAuth flow, but the actual
identity confirmation is **in the Telegram chat** rather than the Telegram OIDC
consent screen. Test ASWebAuthenticationSession ability to open the Telegram link,
return to the browser and complete routing on actual Mac before changing the main
login method. Avoid asking a user to copy tokens into any chat.

## Test on local Mac

```sh
cd account-service/telegram-broker
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest -v test_broker.py
```

Tests create their own ephemeral fixture-only project URL, fake client and webhook
secrets, SQLite database under a temporary directory, and a real HTTP listener
bound to `127.0.0.1`. They simulate Telegram messages and Supabase client requests
via HTTP. They cover complete flow; wrong browser, pending finish, malicious redirect,
wrong client, no/wrong PKCE, duplicate query keys, forged webhook, group/other-user
and wrong-bot callbacks, wrong pairing code, duplicate updates, denied/expired
requests, no-email identity, stable ID across username changes, concurrent token
exchange (exactly one success), code/token expiry, rejection of duplicate auth and rate
limits; they check raw credentials don't appear in the SQLite database dump. No test
contacts real Supabase or Telegram. HTML is rendered by the HTTP route and validated
for pairing code, link, CSP and cookie headers; the native browser/Telegram rendering
and Supabase's real OAuth exchange remain unverified.

`FLOW_TTL=300s`; upstream code and provider access token <=60s; hashed random
capabilities, HMAC-protected eight-digit PIN, SQLite `BEGIN IMMEDIATE` transaction
boundaries. SQLite is local reference storage only. Rate limits use conservative
fixed endpoint buckets; request logs are suppressed; bodies are bounded. Cleanup
runs on requests. Provider userinfo may retry a read within the short token TTL;
only code exchange is exactly one successful consumption. If Telegram webhook reply
delivery fails, start again with a fresh request; ambiguous delivery must not cause
a second account proof. Browser can close without touching local Focuselle data.

## Production blockers (must satisfy all before deployment)

- Use a dedicated authenticated HTTPS service or Supabase Edge Functions; **do not**
  expose the Python reference HTTP server. Provision a private PostgreSQL schema
  for flows, one-time codes, hashed access tokens, webhook update IDs, and bounded
  rate buckets. Do not expose it through PostgREST. `REVOKE ALL` access from PUBLIC,
  anon/authenticated/service-facing generic API users; RLS enabled and no client
  policies. Dedicated least-privilege broker role with only named queries/transactions.
  Replicate atomic compare-and-set and row locking (`SELECT ... FOR UPDATE`, or
  conditional `UPDATE ... WHERE status=... AND expires>now() RETURNING ...`) and
  single transaction for code consumption + token creation. Use DB clock and
  unique constraints. Validate concurrency and replay across independent instances.
  Persist rate limiting globally and per trusted IP/telegram account, cap outstanding
  flows; use a trusted reverse proxy, never trust arbitrary forwarded headers.
  Schedule expiry cleanup even if idle. Keep no complete Telegram event bodies.
- If using an Edge Function, isolate webhook/provider paths; only the required
  endpoints are public at transport level (their own exact OAuth/secret/cookie
  checks). Do not change project-wide auth protections. Require TLS, Secure host-only
  cookie, strict Host/origin/redirect validation, request-size limits, CSP/no-store,
  no URL/query/body/header logging at proxy/edge, and verify secret comparison.
- Generate **server-only** client-secret, random webhook secret, pin-HMAC key;
  use the rotated bot token only server-side for webhook configuration (never
  source, client or logs). Bot username and bot ID should be verified with the
  official Bot API. Use Telegram `setWebhook` to configure the actual HTTPS URL
  and `secret_token`, allowed updates `message` and `callback_query`; confirm bot
  belongs to this project, not another app. Never reuse a token already sent in
  chat. Do not use the owner's Telegram personal client token or messages.
- Configure a separate Supabase `custom:telegram-bot` provider, manual OAuth2:
  callback exactly `https://<20-char-project-ref>.supabase.co/auth/v1/callback`;
  authorization/token/userinfo URLs point to the deployed HTTPS broker;
  `scopes: ['profile']`, `email_optional: true`, `pkce_enabled: true`.
  Register no wildcard redirect. Ensure the real Supabase upstream state format,
  `code_challenge_method`, client auth method, profile mapping and optional-email
  behavior match the strict broker contract. If a mismatch occurs, adapt only the
  documented interoperable format with tests, not by weakening security checks.
  Do not disable existing OIDC or confirmation policies. Verify actual end-to-end
  user registration, login, second-device login, token refresh, revoke/logout,
  callback cancellation/error, expired request and identity linking.
- **Existing identity migration is an explicit product decision.** This provider's
  `tg-chat:<numeric id>` is independent of Telegram OIDC's `sub` (Telegram's docs
  show OIDC `sub` and numeric `id` are different). Never match by username, email,
  public profile metadata or unverified caller-provided `id`. Don't change the
  primary provider for existing users until identity linking is tested; require
  already authenticated Supabase account plus a fresh Telegram chat proof, check
  verified immutable provider identity attributes server-side, ensure uniqueness,
  and use documented Supabase linking flow. If immutable OIDC Telegram numeric
  `id` is absent, require both proofs and explicit link; no silent merging, no
  fake account, no extraction/transfer of existing local data. Enable new provider
  only with an understood migration strategy, scoped test users and owner consent.
- Do not claim production-ready before threat model/security review, service key
  isolation, no sensitive log exposure, abuse controls, monitoring, rotation and
  rollback, account recovery/deletion and privacy requirements are verified.

## Most recent Telegram avatar (separate server endpoint)

Telegram Bot API `getUserProfilePhotos` with `limit:1` can retrieve a visible
current photo for a **verified** numeric Telegram user ID, then `getFile` supplies
file path. The file download URL contains the bot token, so **never expose that URL
or token to the native app**. A separate authenticated HTTPS endpoint should derive
Supabase user UUID via server verification of the caller JWT, then obtain the numeric
Telegram ID from the trusted provider identity mapping (`auth.identities` under a
least-privilege server privilege; not editable `user_metadata` or a caller-supplied
ID). Block when no verified linkage. Request the most recent visible photo, privately
stream bounded image bytes from Telegram with TLS/no arbitrary redirects, validate
content type, decode size/dimensions, and return private/cache-controlled image bytes
with per-user rate limit and an ETag/short refresh policy. If Telegram privacy blocks
access or photo is absent, return no photo and show initials; honor logout/link removal.
This endpoint is intentionally **not implemented or deployed** until the stable ID
mapping and real auth exchange are verified. No fake "always fresh" promise.

### Official references

- [Supabase custom OAuth2/OIDC providers](https://supabase.com/docs/guides/auth/custom-oauth-providers)
- [Supabase identity linking](https://supabase.com/docs/guides/auth/auth-identity-linking)
- [Telegram deep links](https://core.telegram.org/bots/features#deep-linking)
- [Telegram setWebhook](https://core.telegram.org/bots/api#setwebhook) and [webhook response](https://core.telegram.org/bots/api#making-requests-when-getting-updates)
- [Telegram callback query](https://core.telegram.org/bots/api#callbackquery)
- [Telegram profile claims](https://core.telegram.org/bots/telegram-login#user-data-structure)
- [Telegram getUserProfilePhotos](https://core.telegram.org/bots/api#getuserprofilephotos) and [getFile](https://core.telegram.org/bots/api#getfile)
