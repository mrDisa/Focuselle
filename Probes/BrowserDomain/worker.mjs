import {createController} from './controller.mjs';
import {exclusions} from './domain.mjs';

const controller = createController(chrome);
// No raw Tab/changeInfo is retained by a closure or forwarded to the controller.
const refresh = () => { controller.refresh().catch(() => {}); };
chrome.tabs.onActivated.addListener(refresh);
chrome.tabs.onRemoved.addListener(refresh);
chrome.tabs.onUpdated.addListener((_id, change) => {
  if ('url' in change || 'status' in change) refresh();
});
chrome.windows.onFocusChanged.addListener(refresh);
chrome.permissions.onRemoved.addListener(refresh);
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  // Only our popup can configure collection; no content or external messages.
  if (sender.id !== chrome.runtime.id || sender.url !== chrome.runtime.getURL('popup.html')) return false;
  let operation;
  if (message?.type === 'configure' && typeof message.enabled === 'boolean') {
    try {
      const excluded = message.excludedText?.trim() ? exclusions(message.excludedText) : [];
      operation = controller.configure(message.enabled, excluded);
    } catch { reply({error: 'invalidDomain'}); return false; }
  } else if (message?.type === 'refresh') {
    operation = controller.refresh();
  } else { return false; }
  operation.then(snapshot => reply({snapshot})).catch(() => reply({error: 'unavailable'}));
  return true;
});
// Worker restart reconciles the current snapshot; it does not create a history.
refresh();
