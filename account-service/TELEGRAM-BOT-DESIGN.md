# Telegram chat login and current avatar: historical integration design

The implemented design is documented in [the broker deployment guide](telegram-broker/DEPLOYMENT.md) and [avatar guide](telegram-broker/TELEGRAM_AVATAR.md). The options below are design history, not instructions to redeploy.

## Current behavior and reason for keeping it

Focuselle already uses Telegram's official OpenID Connect provider through Supabase:
the system authentication browser presents Telegram consent and Supabase handles the
provider exchange. The project is configured for `openid profile` and does not
request phone numbers or bot-message permission. No Bot API token or Telegram
client secret is in the application.

Telegram's OIDC profile contains a unique `sub`, a numeric Telegram user `id`,
and sometimes a `picture`. `sub` and Bot API `User.id` are distinct fields.
Supabase receives the verified provider assertion and exposes the display metadata
in its user object. Supabase `user_metadata` can subsequently be edited by users:
never treat its `id`, name, photo or username as authorization or proof of ownership.

Focuselle displays an OIDC `picture` only from the known Telegram CDN family
(`https://cdn<number>.telesco.pe/file/…`, no arbitrary hosts or redirects).
It streams at most 1 MiB, checks type and pixel bounds, downsamples a raster to 256 px
and keeps only an in-memory copy. Verified login, refresh, profile or app activation
check the latest Supabase user object; the same CDN source is re-requested at most
once per minute. A missing/invalid/replaced picture clears the old one immediately;
a transient failure can retain the previous image in RAM for the same account/URL.
No app credential or user data is sent to the CDN. No disk avatar cache persists.

Metadata is a snapshot from the provider. Supabase refreshes its own tokens, not
necessarily the Telegram profile. A new picture in Telegram may require a new OIDC
login before it appears. For continuously current photos we need the separate
server-side integration below.

## Phase 1: link a bot to the account that already exists

Do this only after a user is signed in to the existing Focuselle Supabase UUID,
preferably after recent Telegram OIDC sign-in. A link is explicit and revocable.

1. Native client creates a 32-byte random verifier and sends its SHA-256/base64url
   challenge to the Focuselle HTTPS service using its current Supabase access token.
   Server verifies the token through Supabase Auth `getUser`, validates the active
   provider identity, and obtains the immutable verified `custom:telegram` identity
   subject plus Telegram numeric `id`, if Auth's server-side identity record
   actually contains both. No trust in editable metadata or client supplied IDs.
2. Service creates a CSPRNG one-time 32-byte handle (43 URL-safe chars), stores
   a hash, expected account UUID, expected numeric Telegram ID, PKCE challenge,
   purpose (`link`), expiry at most 5 minutes, status pending, and a short matching
   code for the user to compare. It returns a deep link
   `https://t.me/<FocuselleBot>?start=<opaque-handle>`. The link never contains
   a Supabase JWT, refresh token, email, account ID, verifier or secret.
3. Telegram delivers a private-chat /start via HTTPS webhook. Validate
   `X-Telegram-Bot-Api-Secret-Token` with constant-time comparison, strictly parse the
   update and exact handle, reject unknown/expired/replayed handles, public/group
   chats, bots, mismatched `from.id` or chat ID. Deduplicate Telegram update_ids.
   Ask for explicit confirmation in the bot with a one-time inline button, showing
   the same matching code and a clear instruction to approve only the request
   visible in their own Focuselle window. Do not approve on /start alone.
4. Callback query must match the pending user, private chat, confirmation handle,
   purpose and expiry, not a username nor a user-supplied ID. User can deny.
   Verify the PKCE verifier when the original native session completes the link.
   Compare the bot's trusted numeric ID with the verified OIDC identity's numeric ID.
   If Supabase does not expose a server-owned verified numeric ID, do not infer
   it from user_metadata or from `sub`. Require both proofs in one reviewed
   linking flow and a trusted provider-claim validation path; stop on ambiguity.
5. In a transaction, consume the challenge once and bind the existing Supabase
   user UUID, OIDC issuer + subject, and Telegram numeric ID in a private server
   table. Unique constraints on account/subject/numeric ID prevent duplicates.
   Return only link status to the original authenticated native request. Linking
   does not mint a new session or create a new user. Existing links remain revocable.

Use server-only tables/views with no grants to public/anon/authenticated; all reads
and writes go through the tightly scoped service. Store credentials in server-side
secrets, not raw database rows, client configuration, URLs or logs. Rate-limit
creates/polls/webhooks per account/IP; expire and purge pending handles; audit
security events without secrets or photo URLs. Webhook callbacks are authenticated
by Telegram's secret header, limited to allowed update types and idempotent.
Telegram's `answerCallbackQuery` acknowledges valid buttons.

## Phase 2: current-photo proxy (small, independently useful server feature)

After explicit linking, an authenticated native request to the Focuselle photo
endpoint authenticates the existing Supabase session, looks up the trusted private
binding and determines the numeric Bot API user ID server-side.

- Use the server-only, newly rotated Bot API token with Telegram's official
  `getUserProfilePhotos(user_id, offset=0, limit=1)`. Select a suitable bounded
  size from the latest visible photo and call `getFile`.
- Fetch the resulting file from Telegram server-side using the returned file path;
  the URL includes the Bot API token and must **never** go to the app/browser,
  be logged or become a redirect. Reject unexpected hosts, traversal and
  redirects. Bound response bytes, MIME, actual decoded type, image pixel count
  and time; re-encode a small static 256px JPEG/PNG with metadata removed.
- Respond with image bytes only, no public bucket or unscoped signed link. Return
  204 if no visible photo (client clears the avatar); 401/403 if not authenticated
  or not linked; 503/429 for transient failure (client keeps prior same-account
  RAM photo). Honor Telegram privacy and errors.
- Coalesce concurrent refreshes; use private short cache/ETag based on file
  identity or a protected digest and a TTL of about 60 seconds. Refresh on
  profile/avatar open, application activation or manual request rather than
  polling continuously in the background. Never return another account's data.
  Remove cached photo and binding on unlink/delete; no permanent history of photos.

This removes the OIDC snapshot limitation within the limits of Telegram visibility,
cache TTL and network availability. It does not claim an instantaneous update when
the user changes a Telegram photo while offline.

## Phase 3: optional login entirely from the bot chat (higher-risk integration)

A Telegram Bot API update proves control of a Telegram numeric account to the
trusted webhook, but it does not mint a Telegram OIDC ID token and cannot be fed
to `signInWithIdToken` as one. Do not generate imaginary Supabase passwords/emails,
magic links for fabricated email addresses, admin-created sessions or custom
Supabase JWTs from numeric IDs.

If avoiding Telegram's official consent page is essential, deploy a separately
reviewed, standards-compliant OIDC identity broker under a Focuselle HTTPS domain.
It must implement discovery, authorization code with PKCE, token endpoint,
asymmetric JWKS, issuer/audience/expiry/nonce/state and short single-use code
verification correctly. Use a reviewed OIDC server/framework, not a hand-rolled
JWT service. The broker may use the one-time private-chat confirmation mechanism
described above to authenticate a bound Telegram identity; additionally bind the
pending browser request, client ID, exact redirect URI, issuer, PKCE challenge,
nonce and state, reject forwarded/mismatched/replayed challenges, and require
the user to compare the matching codes in both the native and bot context.

Configure a **separate** Supabase custom provider for that broker, keeping
`custom:telegram` intact. Before enabling bot login for existing users, signed-in
users must link the new provider to their *existing* Supabase UUID through Supabase
Auth's documented manual identity linking flow. Confirm support for custom
provider linking with the deployed Auth version, require recent authentication,
verify that both provider identities correspond to the same private mapping, and
ensure duplicate/conflicting candidates fail closed instead of creating two users.
Until this end-to-end migration/identity-linking flow is tested, leave bot-only
login disabled. If the official linking API does not support this custom flow,
retain official OIDC login and the linked-photo service rather than use an
unsupported auth bypass.

## Acceptance checklist before any deployment

- No secret in source, app assets, request URLs, logs or API response.
- Existing Telegram OIDC and email accounts remain unchanged.
- Wrong webhook secret, group update, /start without confirmation, wrong bot user,
  username spoofing, editable metadata spoofing, invalid verifier, expired/replayed
  handle, wrong matching code, denial and duplicate callbacks all fail closed.
- Atomic race: simultaneous confirmations can consume exactly one challenge;
  duplicate numeric ID or OIDC subject cannot create a second account.
- Same account linked on two devices remains same Supabase UUID. Logout/revoke
  cannot use a stale challenge. Unlink removes authorization to fetch current photos.
- Photo proxy respects no-photo/privacy cases, expected max bytes, malformed images,
  safe dimensions, TLS, redirects, file path allowlist and per-user cache isolation.
- Complete real browser/bot OIDC callback acceptance and identity linking with
  disposable accounts first; test recovery, session refresh, account deletion,
  and abuse/rate limiting before public rollout.

Official references:
- [Telegram Login OIDC profile claims](https://core.telegram.org/bots/telegram-login)
- [Telegram bot deep links](https://core.telegram.org/bots/features#deep-linking)
- [Telegram Bot API, webhook and profile photos](https://core.telegram.org/bots/api)
- [Supabase Auth users and mutable metadata](https://supabase.com/docs/guides/auth/users)
- [Supabase Auth identities](https://supabase.com/docs/guides/auth/identities)
- [Supabase manual identity linking](https://supabase.com/docs/guides/auth/auth-identity-linking)
- [Supabase custom OAuth/OIDC providers](https://supabase.com/docs/guides/auth/custom-oauth-providers)
