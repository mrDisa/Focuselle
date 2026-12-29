# Focuselle workspace sync v2 – release checklist

This work is staged against public main bf0c6fa0687d183e5cee98300f2d0aea221f14c9. No project data, production migration, deployed function, website, existing installer or release is changed by this branch.

## Model
- The Mac and PWA use the same Supabase account UUID. Use the same custom Telegram-bot provider on both devices; a separate email/old Telegram identity is not implicitly merged.
- Guest cache stays private and separately recoverable. Opening the account is not permission to upload guest data. Explicit copy retains original guest data and stable IDs. Account writes use a per-account local durable cache only, scoped to project and UUID. Logging out returns to the untouched guest workspace. Offline edits remain pending in their account cache; no live timer or active activity transfers.
- Installed v1 Mac clients keep using the original RPC and table, without receiving unknown DayBook kinds. The v2 workspace RPC uses the same per-user advisory lock and combines v1 records and the new DayBook table in a single transaction. If either batch conflicts both roll back. Tombstones persist, exact retries are idempotent, full snapshots are bounded, and direct table access is denied to clients. Independent plan IDs and history entries merge; same-record conflicts require an explicit local/cloud choice. If plans overlap, keep both and warn instead of moving or removing either.
- Both clients share personal goals, sessions, visits, legacy tasks/subtasks (read-only display on mobile), historical goal totals, activity definitions, plans, activity history, habit checks, goal/activity associations, favorites and hidden items. PWA activity focus links carry plan attribution without duplicating the session as an activity-time row. Raw app/site usage, device-specific automation, credentials, currently running timers and device preferences are not synchronized. Historical goal totals are derived by native logic; the mobile client preserves them rather than silently overwriting them.
- PKCE web login needs a verified exact HTTPS callback. Current trial code targets the existing Pages mobile URL. An installed iPhone PWA must prove the callback returns to the same browser storage context; otherwise use a dedicated mobile origin/secure broker-return design. Browser auth is session-scoped (re-login after the browser discards sessionStorage), while the account cache is retained. Do not assume the existing Pages origin isolates unrelated repositories under different paths; prefer a dedicated mobile origin before a public auth release.

## Verification
1. In a disposable cloud or local PostgreSQL, run both migrations against test auth users; never test with live user payloads. Install PGlite into a temporary directory and use the absolute ESM module path:
   ```sh
   PGLITE_MODULE=/absolute/path/to/pglite/dist/index.js node Tests/WorkspaceSyncSQL.mjs
   node Tests/WorkspaceSyncCore.mjs
   export PWA_ROOT="$(python3 scripts/package-pwa.py)"
   PGLITE_MODULE=/absolute/path/to/pglite/dist/index.js node Tests/WorkspaceSyncPWA.mjs
   node Tests/DayPWA.cjs
   node Tests/PWARelease.cjs
   ```
   Optional PWA_CHROMIUM=/path/to/chromium runs the real Chromium executable. The tests use isolated browser contexts, fake auth tokens and an actual disposable Postgres. No production service receives test traffic.
2. On Mac, apply this patch to an isolated checkout of the exact base (never reset or overwrite the existing dirty PWA worktree). Run scripts/test-account-sync.sh, scripts/test.sh, and the native app against disposable local account/guest stores and a test server. Verify both conflict choices, active timer/sleep, guest import/copy and restore, and a full Mac ↔ physical iPhone PWA exchange with one test account.
3. After native acceptance, review migration/backups and deploy only the new workspace migration, exact redirect allowlist and broker function using authorized project management flow. Avoid touching v1 endpoint, Telegram webhook secrets, current account records, or other projects. Verify real redirect and token flow using a dedicated test identity, not existing user activity. No secrets are in the patch.
4. Once tests pass and the owner approves release, ship a new signed Mac build (will use the v2 endpoint) and the matching PWA artifact. Existing v1 Mac release should remain usable until upgrade. Verify Sparkle, installer, Pages and PWA with the release gates. Do not publish this branch or change the production project before the above checks.
