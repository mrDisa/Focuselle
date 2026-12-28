# Current Telegram profile avatar (separate Edge Function)

The existing chat broker/provider/Mac sign-in flow is unaffected. No changes to
auth.users, existing identities, Telegram webhook or broker migration.

## Contract
GET `https://<project-ref>.supabase.co/functions/v1/telegram-avatar`
with `Authorization: Bearer <current Supabase access JWT>`. No query string,
caller-supplied Telegram ID, browser Origin or request body; native-only
endpoint, no CORS. If necessary the client may include its normal publishable
apikey for routing, but it does not authenticate the user.

- 200 image/jpeg, image/png or image/webp bytes (1 MiB maximum, dimensions up to
  1024px), no file URL. The client should decode these bytes using its usual
  bounded image decoder.
- 204 no verified provider identity or no latest photo visible to the bot.
- 401 session invalid/expired, refresh session through normal Supabase flow.
- 403 ambiguous/malformed provider identity; do not silently link or repair.
- 429 user/global quota; Retry-After: 60.
- 502/503 unavailable; retain same-account last known image if desired, otherwise
  initials. Do not retry in a tight loop.

All responses have private/no-store, no-referrer, nosniff, no redirect and no
exposure of Telegram token, file path, Telegram ID or upstream error. A new
request always asks Telegram for the latest available profile photo; the native
app can refresh on profile open, sign-in or explicit refresh (debounce concurrent
calls, respect rate limit). If caching locally, scope cache strictly to current
account UUID, clear on logout/account switch, ignore old in-flight responses.
If 204 explicitly indicates absent/unavailable-to-bot photo, clear prior image.
Successful requests are rate limited to 6/min per authenticated user, 180/min
globally (fixed DB windows; valid requests over limit rejected).

## Security and verification
JWT is not trusted from a locally decoded payload. Supabase `/auth/v1/user`
verifies it with the fixed project endpoint. The verified response's exact
`custom:telegram-bot` identity's `identity_data.sub` / `identity_data.id` must be
`tg-chat:<numeric Telegram ID>`; when both fields or an identity Telegram ID
are provided they must agree. Exactly one broker identity required. Mutable
`user_metadata`, legacy provider OIDC subject, display name, username and
client input never used to determine Telegram ID.

Fetches use only fixed HTTPS Supabase/Telegram origins and reject redirects.
The bot token remains server-only. JSON and image bodies bounded by stream
size and time budget; file path grammar blocks absolute URL, traversal, escapes,
query or fragment. MIME, image magic, dimensions and nonanimated simple
formats validated; Telegram server provides the image, no arbitrary external
image fetching. This is format/size validation, not a full malicious image
decoder; the client must still use its safe OS decoder. No upstream headers or
errors returned, no token in app, no app-level secret logging. Ensure runtime
and outgoing request tracing don't export secret-bearing Bot API URLs.
Actual photo availability depends on Telegram bot privacy settings.

## Deployment (after review and owner authorization)
1. Before deployment, run the read-only `tests/avatar-live-preflight.sql` as
   the project administrator. It returns counts only, never raw IDs. Confirm every
   matching identity has valid provider_id and subject cross-check counts.
   Apply ONLY `supabase/migrations/20261228213000_telegram_avatar_rate.sql` on
   Focuselle Supabase. Private schema not exposed in PostgREST; RLS enabled,
   RPC execute granted only service_role. Rates store ephemeral UUID buckets,
   prune old windows automatically. Add idle cleanup under a restricted database
   job if deployment privacy policy requires strict maximum retention.
2. In Supabase Edge secrets, set `FOCUSELLE_AVATAR_BOT_TOKEN` to the current **rotated**
   token of the same bot used for chat confirmation. Keep in secret manager;
   never put in chat, git, URL sent to browser/client, shell history or CI output.
   Existing bot token originally pasted into chat should remain revoked.
   Supabase supplies `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`.
3. Deploy only `telegram-avatar` from this backend directory. `verify_jwt=false`
   is scoped to this function because the runtime validates the caller token
   with the real Supabase auth endpoint; not a public data endpoint.
   CLI command: `supabase functions deploy telegram-avatar --project-ref <ref> --no-verify-jwt`.
   Confirm service-role RPC access and that anon/authenticated direct RPC calls
   get permission denied. Do not modify the working broker configuration.
4. Verify with a signed-in test user: profile fetch returns 200 image and no token
   URL, changing Telegram photo and refreshing returns newest visible photo,
   logged-out and other providers cannot impersonate the profile, 204 only if
   photo unavailable, account switch cannot reuse an old image. Test actual
   `auth/v1/user` identity data shape without logging private profile fields,
   and identity conflicts. Do not loosen verification if the live shape differs;
   correct the server mapping using documented immutable provider identity.
5. Rollback: disable/delete ONLY dedicated avatar Edge Function and optional
   dedicated secret if not used elsewhere. Run `supabase/avatar_rollback.sql`
   to remove its rate schema/RPC; no account or webhook changes.

Tests: `node --test tests/avatar.test.mjs`, `deno check
supabase/functions/telegram-avatar/index.ts`, `deno test --no-check
tests/avatar.test.mjs`, and `psql -v ON_ERROR_STOP=1 -f tests/avatar-rate.sql` in
a disposable DB. Live acceptance requires the actual rotated bot token and
Supabase session; no real user data, token or DB is involved in local tests.

Sources: [Telegram getUserProfilePhotos](https://core.telegram.org/bots/api#getuserprofilephotos),
[Telegram getFile](https://core.telegram.org/bots/api#getfile).
