import {tabSnapshot} from './domain.mjs';
import {envelope} from './native-protocol.mjs';
let port = null, session = null, sequence = 0, beat = null, revision = 0, trackingAllowed = false;
async function refresh() {
  const ticket = ++revision;
  const {enabled} = await chrome.storage.local.get('enabled');
  let snapshot = {status: 'disabled'};
  if (enabled && await chrome.permissions.contains({permissions: ['tabs', 'nativeMessaging']})) {
    if (!port) connect();
    try {
      if (!session || !trackingAllowed) throw new Error('appPaused');
      const window = await chrome.windows.getLastFocused();
      if (window.incognito === false && window.focused === true) {
        const [tab] = await chrome.tabs.query({active: true, windowId: window.id});
        snapshot = tabSnapshot(window, tab, []);
      } else snapshot = {status: window.focused ? 'unavailable' : 'inactive'};
    } catch { snapshot = {status: 'unavailable'}; }
  } else if (enabled) snapshot = {status: 'noAccess'};
  if (ticket !== revision) return;
  const value = {...snapshot, observedAt: new Date().toISOString()};
  // Popup displays status only. No hostnames or URLs enter persistent storage.
  await chrome.storage.session.set({status: snapshot.status, connected: !!session});
  if (ticket !== revision) return;
  if (session && port) {
    try { port.postMessage(envelope(value, session, ++sequence)); } catch { disconnect(); }
  }
  if (!enabled) disconnect();
}
function disconnect() {
  session = null;
  if (beat) clearInterval(beat);
  beat = null;
  const previous = port; port = null;
  previous?.disconnect();
}
function connect() {
  try {
    port = chrome.runtime.connectNative('dev.focuselle.sites');
    port.onMessage.addListener(message => {
      trackingAllowed = message.allowed === true;
      if (message.type === 'hello') { session = message.session; sequence = 0; chrome.storage.session.set({connected:true, bridgeError:null}); refresh(); }
    });
    port.onDisconnect.addListener(() => {
      const error = chrome.runtime.lastError?.message ?? 'Connection closed';
      session = null; port = null;
      if (beat) clearInterval(beat);
      beat = null;
      chrome.storage.session.set({connected: false, bridgeError:error});
    });
    beat = setInterval(refresh, 5000);
  } catch { disconnect(); }
}
chrome.tabs.onActivated.addListener(refresh);
chrome.tabs.onRemoved.addListener(refresh);
chrome.tabs.onUpdated.addListener((_id, change) => { if ('url' in change || 'status' in change) refresh(); });
chrome.windows.onFocusChanged.addListener(refresh);
chrome.permissions.onRemoved.addListener(refresh);
chrome.alarms.create('reconnect', {periodInMinutes: 0.5});
chrome.alarms.onAlarm.addListener(refresh);
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.id !== chrome.runtime.id || sender.url !== chrome.runtime.getURL('popup.html')) return false;
  if (message.type !== 'refresh') return false;
  refresh().then(() => reply({ok: true})); return true;
});
refresh();

export {refresh};
