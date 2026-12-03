import {hostname} from './domain.mjs';

const statuses = new Set(['domain', 'disabled', 'unknown', 'inactive', 'unavailable',
  'noAccess', 'navigating', 'unsupported', 'excluded']);

// Only this projection is sent to the host, never a raw Tab or arbitrary object.
export function envelope(snapshot, session, sequence, now = Date.now()) {
  if (typeof session !== 'string' || !/^[a-f0-9-]{36}$/.test(session)
    || !Number.isSafeInteger(sequence) || sequence <= 0 || !statuses.has(snapshot?.status)) {
    throw new Error('invalidMessage');
  }
  const observedAt = Date.parse(snapshot.observedAt);
  if (!Number.isFinite(observedAt) || now - observedAt >= 10_000 || observedAt - now > 2000) {
    throw new Error('invalidMessage');
  }
  const value = {version: 1, type: 'snapshot', session, sequence, status: snapshot.status, observedAt};
  if (snapshot.status === 'domain') {
    if (typeof snapshot.domain !== 'string' || hostname(`https://${snapshot.domain}`) !== snapshot.domain) {
      throw new Error('invalidMessage');
    }
    value.domain = snapshot.domain;
  } else if ('domain' in snapshot) { throw new Error('invalidMessage'); }
  return value;
}
