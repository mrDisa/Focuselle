import {tabSnapshot} from './domain.mjs';

export function createController(api) {
  let queue = Promise.resolve();
  let revision = 0;
  function serial(action) {
    const result = queue.then(action);
    queue = result.catch(() => {});
    return result;
  }
  async function publish(snapshot) {
    const value = {...snapshot, observedAt: new Date().toISOString()};
    await api.storage.session.set({snapshot: value});
    return value;
  }
  async function sample(ticket) {
    const {settings} = await api.storage.session.get('settings');
    let snapshot = {status: 'disabled'};
    try {
      if (settings?.enabled === true) {
        if (!await api.permissions.contains({permissions: ['tabs']})) {
          snapshot = {status: 'noAccess'};
        } else {
          const window = await api.windows.getLastFocused();
          if (window.focused !== true || window.incognito !== false) {
            snapshot = {status: window.focused === true ? 'unavailable' : 'inactive'};
          } else {
            const [tab] = await api.tabs.query({active: true, windowId: window.id});
            snapshot = tabSnapshot(window, tab, settings.excluded);
          }
        }
      }
    } catch { snapshot = {status: 'unavailable'}; }
    // An event, pause or permission change invalidates an in-flight lookup.
    if (ticket !== revision) return {status: 'superseded'};
    return publish(snapshot);
  }
  return {
    refresh() {
      const ticket = ++revision;
      return serial(() => sample(ticket));
    },
    configure(enabled, excluded = []) {
      const ticket = ++revision;
      return serial(async () => {
        await api.storage.session.set({settings: {enabled: enabled === true, excluded}});
        // Always erase the previous domain before enabling or acknowledging stop.
        await publish({status: enabled ? 'unknown' : 'disabled'});
        return sample(ticket);
      });
    }
  };
}
