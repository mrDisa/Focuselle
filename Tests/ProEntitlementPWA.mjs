import assert from "node:assert/strict";
import { project, publishable } from "../pwa/account-sync.js";
import { fetchProEntitlement, validateProEntitlement, isProEntitled } from "../pwa/pro-entitlement.js";

const A = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", B = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
const checked = 1800000000, wall = 1800000000000;
const wire = (status, expires_at, account_id = A) => ({ account_id, status, expires_at, checked_at: checked });
const valid = (w, overrides) => validateProEntitlement(w, A, { now: 400, wallNow: wall, elapsedMS: 200, ...overrides });
const active = valid(wire("active", checked + 600));
assert.equal(active.accountID, A);
assert.equal(active.verifiedAt, 400);
assert.equal(active.verifiedUntil, 400 + 299800);
assert.equal(isProEntitled(active, A, 401, wall + 1), true);
assert.equal(isProEntitled(active, A.toUpperCase(), 401, wall + 1), true);
assert.equal(isProEntitled(active, B, 401, wall + 1), false);
assert.equal(isProEntitled(active, null, 401, wall + 1), false);
assert.equal(isProEntitled(active, A, 300200, wall + 299800), false);
assert.equal(isProEntitled(active, A, 800, wall + 299800), false); // sleep/frozen uptime
assert.equal(isProEntitled(active, A, 399, wall + 1), false);
assert.equal(isProEntitled(active, A, 401, wall - 1), false); // clock rolled back
assert.equal(isProEntitled(valid(wire("active", checked + 2)), A, 1199, wall + 799), true);
assert.equal(isProEntitled(valid(wire("active", checked + 2)), A, 1200, wall + 800), false);
assert.equal(isProEntitled(valid(wire("active", checked + 600), { sessionRemainingMS: 100 }), A, 500, wall + 100), false);
for (const [status, expiry] of [["free", null], ["revoked", null], ["pending", checked + 100], ["expired", checked]]) {
  assert.equal(isProEntitled(valid(wire(status, expiry)), A, 401, wall + 1), false);
}
for (const value of [
  wire("active", checked + 100, B), wire("active", null), wire("active", checked),
  wire("active", "1800000100"), wire("free", checked + 100), wire("revoked", checked + 100),
  wire("pending", checked), wire("expired", checked + 1), wire("paid", null),
  { account_id: A, status: "free", checked_at: checked },
  { ...wire("active", checked + 100), checked_at: NaN }, null
]) assert.throws(() => valid(value));

const session = { id: A, token: "test-token", expires: Date.now()/1000 + 600 };
const endpoint = project + "/rest/v1/rpc/focuselle_pro_entitlement";
const response = (body, options = {}) => {
  const r = new Response(body, { status: 200, headers: { "Content-Type": "application/json" }, ...options });
  Object.defineProperty(r, "url", { value: options.url || endpoint });
  return r;
};
let calls = 0;
const received = await fetchProEntitlement(session, async (url, options) => {
  calls++;
  assert.equal(url, endpoint);
  assert.equal(options.method, "POST");
  assert.equal(options.body, "{}");
  assert.equal(options.headers.apikey, publishable);
  assert.equal(options.headers.Authorization, "Bearer test-token");
  assert.equal(options.cache, "no-store");
  assert.equal(options.redirect, "error");
  assert.equal(options.credentials, "omit");
  return response(JSON.stringify(wire("active", checked + 600)));
});
assert.equal(calls, 1);
assert.equal(isProEntitled(received, A), true);
await assert.rejects(() => fetchProEntitlement({ ...session, token: "" }, async () => { assert.fail("Unexpected request"); }));
await assert.rejects(() => fetchProEntitlement({ ...session, expires: 1 }, async () => { assert.fail("Unexpected request"); }));
for (const r of [
  () => response(JSON.stringify(wire("active", checked + 600, B))),
  () => response(JSON.stringify(wire("active", checked + 600)), { url: "https://not-the-project.invalid" }),
  () => response(JSON.stringify(wire("active", checked + 600)), { headers: { "Content-Type": "text/plain" } }),
  () => response("{}", { status: 403 }),
  () => response("a".repeat(9000)),
  () => response("not json")
]) await assert.rejects(() => fetchProEntitlement(session, async () => r()));
console.log("PASS PWA entitlement: account-bound response, short expiry and revocation/unknown fail closed, bounded secure read, no credential leak, redirect denied, monotonic and wall clock lease");
