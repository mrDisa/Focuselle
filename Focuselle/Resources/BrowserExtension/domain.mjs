// Full URLs exist only in the browser response and this parsing boundary.
// This module returns a hostname; never pass Tab objects to storage or logs.
export function hostname(raw) {
  try {
    const url = new URL(raw);
    if (!['http:', 'https:'].includes(url.protocol)) return null;
    const host = url.hostname.toLowerCase().replace(/\.$/, '');
    // App-only fallback for IPs, local single-label names and malformed DNS.
    if (host.length > 253 || !host.includes('.') || /^[\d.]+$/.test(host)) return null;
    if (!host.split('.').every(label => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))) return null;
    return host;
  } catch { return null; }
}

export function exclusions(text) {
  return [...new Set(text.split(',').map(value => {
    const input = value.trim();
    if (!input || /[\s/:?#@\\]/.test(input)) throw new Error('invalidDomain');
    const domain = hostname(`https://${input}`);
    if (!domain) throw new Error('invalidDomain');
    return domain;
  }))];
}

export function tabSnapshot(window, tab, excluded = []) {
  if (!window || window.focused !== true) return {status: 'inactive'};
  // Require explicit false, rather than treating missing incognito as public.
  if (window.incognito !== false || tab?.incognito !== false) return {status: 'unavailable'};
  if (tab.active !== true || tab.windowId !== window.id) return {status: 'unknown'};
  if (tab.pendingUrl) return {status: 'navigating'};
  const domain = hostname(tab.url);
  if (!domain) return {status: 'unsupported'};
  if (excluded.some(item => domain === item || domain.endsWith(`.${item}`))) return {status: 'excluded'};
  return {status: 'domain', domain};
}
