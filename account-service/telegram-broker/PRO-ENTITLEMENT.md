# Focuselle Pro — account entitlement

## State of this change

This is production-shaped **entitlement plumbing only**, not a payment system.
No provisioned account is granted access by this migration. No provider,
payment credentials, checkout, purchase, refund, receipt, webhook or recurring
billing is connected. No real Supabase project is modified by this work.
Keep checkout disabled until these separate parts are implemented and verified.

The commercial concept discussed for Pro is 199 ₽/month. Pricing, tax/receipt
handling, payment method, renewal/termination terms, refunds, seller details
and privacy/legal documents must be confirmed before collecting money. Sync,
standard timer, planner, tasks, habits, basic goals and basic statistics remain
free. Existing sync RPCs are not altered by this migration.

## Model and read protocol

- Entitlement identity is the canonical UUID from the current Supabase Auth
  user, not a device ID, email, Telegram name, local flag, or an activity ID.
  Mac and PWA with the same account/provider identity see the same entitlement.
  The payment backend must resolve that exact UUID from verified session/order
  ownership. It must not grant by an unverified email or claim to link two
  differently identified accounts automatically.
- `public.focuselle_pro_entitlements` is a minimal current-state projection
  (grant/revoke and start/end epoch seconds). `public.focuselle_pro_events`
  is a minimal provider-scoped idempotency ledger. Both have a FK to
  `auth.users(id)` with cascading account deletion, RLS enabled, no direct
  client policies, and no grants to public/anon/authenticated/service_role.
- The authenticated **POST**
  `/rest/v1/rpc/focuselle_pro_entitlement` accepts **only** an empty JSON
  object `{}`; the caller's identity is `auth.uid()`. No caller-supplied user
  ID, no service credential, and no payment-related PII in the response.

Example (entirely fictional fixture):

```json
{
  "account_id": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
  "status": "active",
  "expires_at": 1800003600,
  "checked_at": 1800000000
}
```

Dates are integral UTC epoch seconds. Every response includes all four
fields. `status` is one of:

| Status | Meaning | expires_at |
| --- | --- | --- |
| free | no entitlement exists | null |
| active | grant with start ≤ server time < expiry | future epoch |
| pending | grant start is still in the future | future epoch |
| expired | grant expired | past/current epoch |
| revoked | access deliberately revoked (or no eligible paid period remains) | null |

Only an active, account-bound, freshly verified response can enable Pro.
A future expiry by itself is not a grant.

### Client contract

Both clients check the returned UUID against the session used for the
request, reject malformed/overlarge/redirected responses and require verified
HTTP JSON over the configured project. They use a lease of at most five minutes
(or the earlier paid/session expiry), with monotonic time plus wall-time
bounds to handle suspended apps. The server clock supplies the paid expiry;
a wrong local clock may shorten access but cannot extend this in-memory lease.

- **PWA:** `fetchProEntitlement(session)` in `pwa/pro-entitlement.js`,
  returning `accountID,status,expiresAt,checkedAt,verifiedAt,verifiedUntil,
  verifiedWallAt,verifiedWallUntil`. The server dates remain epoch seconds.
  Call `isProEntitled(value,session.id)` for the gate.
- **macOS:** `ProEntitlementClient(project:).fetch(session:)` returns
  `ProEntitlement`, with status enum and `Date?` expiry. Gate on
  `value.isActive(for:session.account.id)`.

Integrating view/controller must refresh on login/token refresh, app
activation/background resume, and periodically (before lease deadline).
Clear the state immediately on logout, account switch, invalid response,
network/authentication failure or a definitive ineligible status. Ignore
late responses when the account or request generation changed. Do not
persist the verified lease in IndexedDB, localStorage, UserDefaults or sync
records. On a restart or stale/unknown state, fail closed for Pro only;
free functionality and local/synced data remain available. Never delete any
user-created plan/data when entitlement ends.

On both platforms, UI feature checks are not DRM: a user can modify a local
open-source client. All future server-hosted paid actions must independently
enforce the entitlement on the server using the current verified account and
the server clock, not trust the client's gate.

## Server-only event contract for payment integration

`focuselle_pro_apply_event(p_account_id uuid,p_provider text,
p_event_id text,p_revision bigint,p_action text,p_starts_at bigint,
p_expires_at bigint)` is granted **only** to Supabase `service_role`
(the migration owner retains its administrative powers). Clients cannot use
it. It is not a public upgrade endpoint and does not verify or create payments.

Before calling, a future trusted backend must:

1. Bind a checkout/order to a verified logged-in account server-side. It
   should re-read this binding when the provider reports a payment; do not
   trust any client-supplied UUID, plan, price, currency or amount on a webhook.
2. Verify the actual provider's webhook signature and payment/settlement
   state, exact commercial terms and any refund/reversal/termination.
   Fail closed when provider verification or mapping is ambiguous.
3. Serialize/reconcile authoritative subscription changes and assign a stable,
   strictly increasing **per-account revision** to each verified transition.
   A delayed event must not be assigned a newer revision merely because it
   arrived later. A stale webhook should cause a provider-state reconciliation,
   not blind payment fulfillment. Multiple providers share the account
   revision ordering; that coordination is the future billing backend's job.
4. Derive `p_event_id` as lowercase SHA-256 of the provider's immutable opaque
   event identifier (64 hex characters). `p_provider` is a stable lowercase
   ASCII provider ID, not credentials or a person identifier.
5. Pass `grant` with a bounded whole-second interval `starts_at < expires_at`,
   or `revoke` with both dates null. The paid period is an absolute interval
   from verified state; retries cannot cumulatively add time. Cancellation
   that preserves access until the already-paid expiry should retain that
   interval; a provider-verified loss of eligibility uses revoke. Do not
   interpret all cancellation/chargeback/refund states uniformly without
   the confirmed billing policy.

The RPC returns `{result:"applied"|"duplicate"|"stale",revision:N}`.
It atomically updates the projection and ledger under a per-account
transaction lock. An exact retry is harmless. A reused provider/event ID
with a different account/action/interval/revision, or conflicting event
different ID at the same account revision, fails rather than mutating
entitlement. Lower revisions cannot revive an older grant after a revoke.
Receipt storage contains no card data, tokens or raw webhook body.

A trusted backend must never expose this service RPC as an unguarded proxy
or send a service-role key to browser/Mac clients. Keep private provider
secrets solely in server secret storage. No manual production grants are part
of this branch.

## Testing and rollout

Run in disposable PostgreSQL (PGlite) and Node, without network:

```sh
PGLITE_MODULE=/absolute/path/to/@electric-sql/pglite/dist/index.js node Tests/ProEntitlementSQL.mjs
node Tests/ProEntitlementPWA.mjs
```

These exercise the actual migration and client transport validation.
The SQL suite covers no account grants, own-account isolation, anonymous and
authenticated write denial, direct table denial including service role, exact
replay, stale delivery, revocation, future start, expiry, invalid interval,
mismatched duplicate and account deletion. The Node suite checks strict
account, status/expiry, short lease, sleep/clock changes, malformed/overlarge
responses and request headers/redirect/cache policy.

When the Mac is connected, compile/run the native entitlement test against
the app sources (same source setup as `scripts/test-account-sync.sh`, use
`Tests/ProEntitlementTests.swift` as the sole test main). Also verify the actual
Mac and mobile login/account switching, lease invalidation, refresh and
feature gating with temporary test data. Never run synthetic grants against
the live Supabase project. Apply this migration in staging only after review,
verify the exact project and account scopes, then review billing/entitlement
rollout independently. No actual publish or production migration is needed
to validate this change.
