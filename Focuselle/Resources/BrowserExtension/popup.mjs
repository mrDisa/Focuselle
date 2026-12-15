async function show() {
  const {enabled} = await chrome.storage.local.get('enabled');
  const {connected, bridgeError} = await chrome.storage.session.get(['connected','bridgeError']);
  document.querySelector('#status').textContent = enabled ? (connected ? 'Connected to Focuselle' : ('Connection needs attention: ' + (bridgeError ?? 'open Focuselle and prepare the connection in Settings.'))) : 'Tracking paused';
}
document.querySelector('#enable').onclick = async () => {
  const allowed = await chrome.permissions.request({permissions: ['tabs', 'nativeMessaging']});
  if (allowed) { await chrome.storage.local.set({enabled: true}); await chrome.runtime.sendMessage({type:'refresh'}); }
  await show();
};
document.querySelector('#stop').onclick = async () => {
  await chrome.storage.local.set({enabled: false});
  await chrome.runtime.sendMessage({type:'refresh'});
  await chrome.permissions.remove({permissions: ['tabs', 'nativeMessaging']});
  await show();
};
show();

chrome.storage.onChanged.addListener(show);
