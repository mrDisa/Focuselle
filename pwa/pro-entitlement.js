// Account-linked server entitlement; never read/write a "pro" flag in local
// storage. Keep only a short, in-memory lease tied to the signed-in UUID.
import { project, publishable } from "./account-sync.js";

const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const statuses = new Set(["free", "active", "expired", "revoked", "pending"]);
const leaseMS = 5 * 60 * 1000;
const endpoint = project + "/rest/v1/rpc/focuselle_pro_entitlement";
function epoch(v) { return Number.isSafeInteger(v) && v >= 1 && v <= 7258118400; }
function account(v) { return typeof v === "string" && uuid.test(v) ? v.toLowerCase() : null; }
function token(v) { return typeof v === "string" && v.length > 0 && v.length <= 32768 && /^[!-~]+$/.test(v); }

export function validateProEntitlement(value, expectedAccountID, { now = performance.now(), wallNow = Date.now(), elapsedMS = 0, sessionRemainingMS = leaseMS } = {}) {
  const id = account(expectedAccountID);
  if (!id || !value || typeof value !== "object" || Array.isArray(value) ||
      account(value.account_id) !== id || !statuses.has(value.status) || !epoch(value.checked_at) ||
      !Number.isFinite(now) || now < 0 || !Number.isFinite(wallNow) || wallNow < 0 ||
      !Number.isFinite(elapsedMS) || elapsedMS < 0 || !Number.isFinite(sessionRemainingMS) || sessionRemainingMS < 0 ||
      !Object.hasOwn(value, "expires_at")) throw Error("Invalid entitlement");
  const { status, expires_at: expiresAt, checked_at: checkedAt } = value;
  if (status === "free" || status === "revoked") {
    if (expiresAt !== null) throw Error("Invalid entitlement");
  } else {
    if (!epoch(expiresAt) ||
        ((status === "active" || status === "pending") && expiresAt <= checkedAt) ||
        (status === "expired" && expiresAt > checkedAt)) throw Error("Invalid entitlement");
  }
  // Conservatively subtract one full second for SQL's floored server time
  // and all request elapsed time. Changes in the device wall clock do not
  // extend access. A network error must clear the calling UI's lease.
  const validity = status === "active"
    ? Math.max(0, Math.min(Math.min(leaseMS, (expiresAt - checkedAt - 1) * 1000) - elapsedMS, sessionRemainingMS))
    : 0;
  return Object.freeze({
    accountID: id,
    status,
    expiresAt,
    checkedAt,
    verifiedAt: now,
    verifiedUntil: now + validity,
    verifiedWallAt: wallNow,
    verifiedWallUntil: wallNow + validity
  });
}

export function isProEntitled(value, expectedAccountID, now = performance.now(), wallNow = Date.now()) {
  const id = account(expectedAccountID);
  return Boolean(id && value?.accountID === id && value.status === "active" &&
    epoch(value.expiresAt) && epoch(value.checkedAt) && value.expiresAt > value.checkedAt &&
    Number.isFinite(now) && Number.isFinite(value.verifiedAt) && Number.isFinite(value.verifiedUntil) &&
    now >= value.verifiedAt && now < value.verifiedUntil &&
    Number.isFinite(wallNow) && Number.isFinite(value.verifiedWallAt) && Number.isFinite(value.verifiedWallUntil) &&
    wallNow >= value.verifiedWallAt && wallNow < value.verifiedWallUntil &&
    value.verifiedWallUntil - value.verifiedWallAt <= leaseMS &&
    value.verifiedUntil - value.verifiedAt <= leaseMS &&
    value.verifiedUntil - value.verifiedAt <= (value.expiresAt - value.checkedAt - 1) * 1000);
}

export async function fetchProEntitlement(session, fetcher = fetch) {
  if (!account(session?.id) || !token(session?.token) ||
      !Number.isFinite(session?.expires) || session.expires <= Date.now() / 1000) throw Error("Account session required");
  const requestStarted = performance.now();
  const response = await fetcher(endpoint, {
    method: "POST",
    headers: {
      apikey: publishable,
      Authorization: "Bearer " + session.token,
      "Content-Type": "application/json",
      Accept: "application/json"
    },
    body: "{}",
    credentials: "omit",
    cache: "no-store",
    redirect: "error",
    referrerPolicy: "no-referrer",
    signal: AbortSignal.timeout(20000)
  });
  if (!response.ok) {
    const error = Error("Entitlement verification failed");
    error.status = response.status;
    throw error;
  }
  const limit = 8192;
  const type = response.headers.get("content-type") || "";
  if (response.status !== 200 || response.url !== endpoint || !/^application\/json(?:\s*;|\s*$)/i.test(type) ||
      Number(response.headers.get("content-length")) > limit || !response.body) {
    await response.body?.cancel();
    throw Error("Invalid entitlement response");
  }
  const reader = response.body.getReader();
  const chunks = [];
  let length = 0;
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > limit) {
        await reader.cancel();
        throw Error("Invalid entitlement response");
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  const now = performance.now(), wallNow = Date.now();
  const sessionRemainingMS = session.expires * 1000 - wallNow;
  if (sessionRemainingMS <= 0) throw Error("Account session required");
  const parsed = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
  return validateProEntitlement(parsed, session.id, { now, wallNow, elapsedMS: Math.max(0, now - requestStarted), sessionRemainingMS });
}
