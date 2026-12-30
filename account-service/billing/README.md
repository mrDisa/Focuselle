# Focuselle Pro billing — local preparation

Planned deterministic policy: 249 RUB per calendar month; plan tied to verified
Supabase account, explicit versioned consent for saved payment method, no charge
before due; cancel stops future charges, access remains through paid period.
A single attempted renewal per cycle, no silent retry on a verified cancellation.
Re-check provider status, never grant from redirect or webhook body. Tests contain
made-up provider events and never send requests. No live feature or cron enabled.

## Remaining production gates

1. Confirm YooKassa live shop and recurring-payment permission. Provide secrets
   to server only, never Pages/Git. Configure NPD receipt flow with verified
   delivery and refund handling; verify terms and privacy disclosures, including
   recurring charge consent and cancellation instructions.
2. Persist each state transition in the dedicated billing schema (server-only
   writes), account row lock/CAS, unique order and provider payment IDs, immutable
   consent/receipt audit, outbox reconciliation. Claim only immediately before
   sending, never start a second request after cancellation or ambiguous timeout;
   recover original idempotence key within the provider window. Never grant from
   a client status or webhook body. Resolve status with authenticated provider GET.
3. Atomic entitlement projection through the reviewed
   focuselle_pro_apply_event RPC. Revision monotonic per account; compute current
   access from successful non-refunded periods. Expire at server clock.
4. App auth-bound status/checkout/cancel routes; signed native UI must show
   actual subscription/next billing date, explicit annual/monthly price and
   consent, cancellation that does not remove paid access; when backend is
   unavailable, do not claim a cancellation or purchase succeeded.
5. Authenticated integration, concurrency/race and recovery tests against
   disposable DB and fake provider, then one authorized live transaction and
   cancellation/refund/receipt validation before publishing native release.

Do not deploy the test checkout route or enable actual charging for this stage.

## Local acceptance at 2026-12-30

- Real YooKassa demo shop: initial 199 RUB virtual card payment (historical sandbox tariff, not the new planned price), identical
  idempotence key reused, method saved, simulated renewal and refund verified.
  One network interruption was recovered using the original payment ID.
  No real charge, account entitlement or production cloud change.
- The authoritative policy lives in supabase/functions/_shared/subscription-core.mjs.
  subscription-core.test.mjs validates 12 cases (including month-end, late capture,
  consent, cancellation, refunds and stale replay).
- 20261230161000_focuselle_billing.sql: separate sandbox/live records, immutable
  order/payment ownership, CAS and entitlement projection within one DB transaction,
  restricted server-only endpoints. billing-db.test.mjs uses disposable PGlite.
- billing-service.test.mjs: provider/handler auth, concurrent checkout, renewal,
  cancellation, canonical provider GET, webhook and local worker.
- billing-e2e.test.mjs runs actual PostgreSQL state, client-facing handler,
  webhook, due query, worker and account entitlement together with a fake provider.
- Native BillingDetailsView previews and strict client payload validation in
  Tests/ProBillingPreviewTests.swift; releaseEnabled remains false.
- The local-only demo script (verify-demo-shop.py) is ignored, never committed.
  Never add the test/live API secret or credentials to a repository.
- Paid release must merge the already-published signed landing-only update before
  committing; do not overwrite or reset the current dirty native checkout.
- Need: real merchant agreement + separate recurring permission, confirm NPD
  receipt and privacy/offer requirements, approve live ingress and scheduler
  (no deployed webhook/worker), ensure receipt/reconciliation monitoring, test
  actual signed-in device, safe real controlled charge after authorization.
