// Actual disposable PostgreSQL migration checks, not a mock of SQL behavior.
// Run from repository root with PGLITE_MODULE set to the PGlite ESM entrypoint
// (or install @electric-sql/pglite in a test environment).
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
const { PGlite } = await import(process.env.PGLITE_MODULE || "@electric-sql/pglite");
const db = new PGlite();
const A = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
const B = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
const now = Math.floor(Date.now() / 1000);
const event = (digits) => digits.repeat(64);
const sql = "select public.focuselle_pro_apply_event($1::uuid,$2::text,$3::text,$4::bigint,$5::text,$6::bigint,$7::bigint) as result";
async function role(name, uid = null) {
  assert(["authenticated", "anon", "service_role", "postgres"].includes(name));
  await db.exec("reset role;" + (name === "postgres" ? "" : "set role " + name + ";"));
  await db.query("select set_config('request.jwt.claim.sub',$1,false)", [uid || ""]);
}
async function check(account, name = "authenticated") {
  await role(name, account);
  return (await db.query("select public.focuselle_pro_entitlement() as result")).rows[0].result;
}
async function apply(account, id, revision, action, start = null, end = null, name = "service_role", provider = "test-provider") {
  await role(name, account);
  return (await db.query(sql, [account, provider, id, revision, action, start, end])).rows[0].result;
}
try {
  await db.exec(`
    create role anon; create role authenticated; create role service_role bypassrls;
    create schema auth;
    create table auth.users(id uuid primary key);
    create function auth.uid() returns uuid language sql stable as
      $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
    insert into auth.users values ('${A}'), ('${B}');
  `);
  const migration = new URL("../account-service/telegram-broker/supabase/migrations/20261229110000_focuselle_pro.sql", import.meta.url);
  await db.exec(await readFile(migration, "utf8"));

  assert.equal((await check(A)).status, "free", "migration grants nothing");
  assert.equal((await check(B)).status, "free", "all fresh accounts are free");
  await assert.rejects(() => check(A, "anon"));
  await assert.rejects(() => check(null));
  for (const name of ["anon", "authenticated", "service_role"]) {
    await role(name, A);
    for (const table of ["focuselle_pro_entitlements", "focuselle_pro_events"]) {
      await assert.rejects(() => db.query("select * from public." + table));
      await assert.rejects(() => db.query("delete from public." + table));
      await assert.rejects(() => db.query("update public." + table + " set account_id=$1 where true", [A]));
      assert.equal((await db.query("select has_table_privilege(current_user,'public." + table + "','INSERT') as allowed")).rows[0].allowed, false);
      assert.equal((await db.query("select relrowsecurity as enabled from pg_class where relname=$1", [table])).rows[0].enabled, true);
    }
  }
  for (const name of ["anon", "authenticated"]) {
    await assert.rejects(() => apply(A, event("a"), 1, "grant", now - 30, now + 600, name));
    await assert.rejects(() => apply(B, event("a"), 1, "grant", now - 30, now + 600, name));
    await assert.rejects(() => apply(A, event("a"), 1, "revoke", null, null, name));
  }

  assert.deepEqual(await apply(A, event("1"), 2, "grant", now - 30, now + 600), { result: "applied", revision: 2 });
  const active = await check(A);
  assert.equal(active.account_id, A);
  assert.equal(active.status, "active");
  assert.equal(active.expires_at, now + 600);
  assert(Math.abs(active.checked_at - now) < 60);
  assert.equal((await check(B)).status, "free");
  assert.equal((await apply(A, event("1"), 2, "grant", now - 30, now + 600)).result, "duplicate");
  await assert.rejects(() => apply(B, event("1"), 2, "grant", now - 30, now + 600));
  await assert.rejects(() => apply(A, event("1"), 2, "grant", now - 30, now + 700));
  await assert.rejects(() => apply(A, event("2"), 2, "grant", now - 30, now + 600)); // conflicting revision
  assert.deepEqual(await apply(A, event("2"), 1, "grant", now - 100, now + 3600), { result: "stale", revision: 2 });
  assert.equal((await check(A)).expires_at, now + 600, "stale event cannot extend paid time");

  assert.equal((await apply(A, event("3"), 3, "revoke")).result, "applied");
  assert.deepEqual(await apply(A, event("1"), 2, "grant", now - 30, now + 600), { result: "duplicate", revision: 3 });
  assert.equal((await check(A)).status, "revoked");
  assert.equal((await check(A)).expires_at, null);
  // A newer verified transition can grant again, including a future start.
  assert.equal((await apply(A, event("4"), 4, "grant", now + 60, now + 600)).result, "applied");
  assert.equal((await check(A)).status, "pending");
  assert.equal((await apply(A, event("5"), 5, "grant", now - 200, now - 10)).result, "applied");
  assert.equal((await check(A)).status, "expired");
  assert.equal((await check(A)).expires_at, now - 10);
  for (const inputs of [
    [A, event("6"), 0, "grant", now, now + 10],
    [A, "raw-event-id", 6, "grant", now, now + 10],
    [A, event("6"), 6, "grant", null, now + 10],
    [A, event("6"), 6, "grant", now + 10, now],
    [A, event("6"), 6, "grant", now, 7258118401],
    [A, event("6"), 6, "revoke", now, null],
    ["cccccccc-cccc-cccc-cccc-cccccccccccc", event("6"), 6, "grant", now, now + 10]
  ]) await assert.rejects(() => apply(...inputs));
  assert.equal((await check(A)).status, "expired");
  assert.equal((await check(B)).status, "free");

  await role("postgres");
  assert.equal((await db.query("select count(*)::int as n from public.focuselle_pro_events where account_id=$1", [A])).rows[0].n, 5);
  await db.query("delete from auth.users where id=$1", [A]);
  assert.equal((await db.query("select count(*)::int as n from public.focuselle_pro_entitlements")).rows[0].n, 0);
  assert.equal((await db.query("select count(*)::int as n from public.focuselle_pro_events")).rows[0].n, 0);
  console.log("PASS PostgreSQL entitlement: no grants on migration, account isolation, no direct R/W, anon denied, service-only grants, exact replay/ordering/revocation/expiration, input validation, account delete cleanup");
} finally {
  await db.close();
}
