import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {hostname, exclusions, tabSnapshot} from '../Probes/BrowserDomain/domain.mjs';
import {createController} from '../Probes/BrowserDomain/controller.mjs';

const normalWindow = {id: 3, focused: true, incognito: false};
const normalTab = {id: 7, windowId: 3, active: true, incognito: false,
  url: 'https://user:password@Sub.Example.COM:8443/secret?q=private#fragment', title: 'Private title'};

function fixture() {
  const data = {};
  const writes = [];
  let reads = 0;
  let permission = true;
  let window = normalWindow;
  let tab = normalTab;
  const api = {
    storage: {session: {
      async get(key) { return {[key]: structuredClone(data[key])}; },
      async set(value) { writes.push(structuredClone(value)); Object.assign(data, structuredClone(value)); }
    }},
    permissions: {async contains() { return permission; }},
    windows: {async getLastFocused() { return window; }},
    tabs: {async query(filter) { reads++; assert.deepEqual(filter, {active: true, windowId: 3}); return [tab]; }}
  };
  return {api, data, writes, get reads() {return reads;},
    permission(value) {permission = value;}, window(value) {window = value;}, tab(value) {tab = value;}};
}

test('normalizes only DNS hostnames; never emits credentials, path, query, fragment, title or port', () => {
  assert.equal(hostname(normalTab.url), 'sub.example.com');
  assert.equal(hostname('https://ПРИМЕР.РФ./x'), 'xn--e1afmkfd.xn--p1ai');
  for (const url of ['file:///private/file', 'chrome://settings', 'data:text/plain,secret',
    'about:blank', 'https://127.0.0.1', 'http://[::1]', 'http://localhost', 'not a URL']) {
    assert.equal(hostname(url), null, url);
  }
  assert.deepEqual(tabSnapshot(normalWindow, normalTab), {status: 'domain', domain: 'sub.example.com'});
});

test('private or unknown privacy state never reads the URL', () => {
  for (const incognito of [true, undefined]) {
    const tab = {...normalTab, incognito};
    Object.defineProperty(tab, 'url', {get() {throw new Error('Private URL was read');}});
    assert.deepEqual(tabSnapshot(normalWindow, tab), {status: 'unavailable'});
  }
  assert.deepEqual(tabSnapshot({...normalWindow, incognito: true}, normalTab), {status: 'unavailable'});
});

test('nonfocused window, inactive/mismatched tab and pending navigation have no domain', () => {
  assert.deepEqual(tabSnapshot({...normalWindow, focused: false}, normalTab), {status: 'inactive'});
  assert.deepEqual(tabSnapshot(normalWindow, {...normalTab, active: false}), {status: 'unknown'});
  assert.deepEqual(tabSnapshot(normalWindow, {...normalTab, windowId: 4}), {status: 'unknown'});
  assert.deepEqual(tabSnapshot(normalWindow, {...normalTab, pendingUrl: 'https://pending.example/secret'}), {status: 'navigating'});
  assert.deepEqual(tabSnapshot(normalWindow, undefined), {status: 'unavailable'});
});

test('exclusions cover subdomains with a label boundary and reject URLs', () => {
  assert.deepEqual(exclusions('Example.COM, пример.рф, example.com'), ['example.com', 'xn--e1afmkfd.xn--p1ai']);
  for (const input of ['https://example.com', 'example.com/path', 'a@b.com', 'example.com:443', 'a.com,', '127.0.0.1']) {
    assert.throws(() => exclusions(input), /invalidDomain/);
  }
  assert.deepEqual(tabSnapshot(normalWindow, normalTab, ['example.com']), {status: 'excluded'});
  assert.equal(tabSnapshot(normalWindow, {...normalTab, url: 'https://notexample.com'}, ['example.com']).status, 'domain');
});

test('installation and refresh without consent do not query tabs', async () => {
  const f = fixture();
  assert.equal((await createController(f.api).refresh()).status, 'disabled');
  assert.equal(f.reads, 0);
});

test('grant, event refresh, pause and permission revocation erase domain snapshots', async () => {
  const f = fixture();
  const controller = createController(f.api);
  assert.equal((await controller.configure(true)).domain, 'sub.example.com');
  f.permission(false);
  assert.equal((await controller.refresh()).status, 'noAccess');
  assert.ok(!('domain' in f.data.snapshot));
  const reads = f.reads;
  await controller.configure(false);
  await controller.refresh();
  assert.equal(f.reads, reads);
  assert.equal(f.data.snapshot.status, 'disabled');
});

test('exclusions remove identifiers before snapshot storage; raw URL and title never persist', async () => {
  const f = fixture();
  await createController(f.api).configure(true, ['example.com']);
  assert.equal(f.data.snapshot.status, 'excluded');
  const snapshots = JSON.stringify(f.writes.filter(item => item.snapshot));
  for (const secret of ['example.com', 'password', 'secret', 'private', 'fragment', 'Private title']) {
    assert.ok(!snapshots.includes(secret), secret);
  }
});

test('window focus loss and API failure clear previously observed domain', async () => {
  const f = fixture();
  const controller = createController(f.api);
  await controller.configure(true);
  f.window({...normalWindow, focused: false});
  const reads = f.reads;
  assert.equal((await controller.refresh()).status, 'inactive');
  assert.equal(f.reads, reads);
  f.api.windows.getLastFocused = async () => {throw new Error('private diagnostics');};
  assert.equal((await controller.refresh()).status, 'unavailable');
  assert.ok(!JSON.stringify(f.data.snapshot).includes('private diagnostics'));
});

test('pause invalidates an in-flight URL query; stale result cannot restore domain', async () => {
  const f = fixture();
  const controller = createController(f.api);
  await controller.configure(true);
  let release;
  let started;
  const entered = new Promise(resolve => {started = resolve;});
  f.api.tabs.query = () => {started(); return new Promise(resolve => {release = resolve;});};
  const lookup = controller.refresh();
  await entered;
  const pause = controller.configure(false);
  release([normalTab]);
  assert.equal((await lookup).status, 'superseded');
  await pause;
  assert.equal(f.data.snapshot.status, 'disabled');
  assert.ok(!('domain' in f.data.snapshot));
});

test('worker restart uses session consent, browser-session reset starts disabled', async () => {
  const f = fixture();
  await createController(f.api).configure(true);
  assert.equal((await createController(f.api).refresh()).status, 'domain');
  delete f.data.settings;
  assert.equal((await createController(f.api).refresh()).status, 'disabled');
});

test('manifest prohibits incognito and has no history, content scripts, network or blocking permissions', async () => {
  const manifest = JSON.parse(await readFile(new URL('../Probes/BrowserDomain/manifest.json', import.meta.url)));
  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.incognito, 'not_allowed');
  assert.deepEqual(manifest.permissions, ['storage']);
  assert.deepEqual(manifest.optional_permissions, ['tabs']);
  for (const key of ['content_scripts', 'host_permissions', 'externally_connectable', 'declarative_net_request']) {
    assert.equal(manifest[key], undefined);
  }
});

test('worker accepts controls only from its popup and reacts to browser events', async () => {
  const f = fixture();
  function event() {
    const callbacks = [];
    return {addListener(callback) {callbacks.push(callback);},
      fire(...args) {return callbacks.map(callback => callback(...args));}};
  }
  Object.assign(f.api.tabs, {onActivated: event(), onRemoved: event(), onUpdated: event()});
  f.api.windows.onFocusChanged = event();
  f.api.permissions.onRemoved = event();
  f.api.runtime = {id: 'test-extension', getURL(path) {return `chrome-extension://test-extension/${path}`;}, onMessage: event()};
  globalThis.chrome = f.api;
  try {
    await import('../Probes/BrowserDomain/worker.mjs');
    const sender = {id: 'test-extension', url: f.api.runtime.getURL('popup.html')};
    const message = {type: 'configure', enabled: true, excludedText: ''};
    assert.deepEqual(f.api.runtime.onMessage.fire(message, {id: 'other', url: sender.url}, () => assert.fail()), [false]);
    assert.deepEqual(f.api.runtime.onMessage.fire(message, {...sender, url: 'https://external.example'}, () => assert.fail()), [false]);
    const response = await new Promise(resolve => f.api.runtime.onMessage.fire(message, sender, resolve));
    assert.equal(response.snapshot.domain, 'sub.example.com');
    f.permission(false);
    f.api.permissions.onRemoved.fire({permissions: ['tabs']});
    // Drain asynchronous event work through a serialized popup refresh.
    const revoked = await new Promise(resolve => f.api.runtime.onMessage.fire({type: 'refresh'}, sender, resolve));
    assert.equal(revoked.snapshot.status, 'noAccess');
    const stopped = await new Promise(resolve => f.api.runtime.onMessage.fire({type: 'configure', enabled: false}, sender, resolve));
    assert.equal(stopped.snapshot.status, 'disabled');
    const reads = f.reads;
    f.api.tabs.onUpdated.fire(7, {url: 'https://secret.example/private'});
    const disabled = await new Promise(resolve => f.api.runtime.onMessage.fire({type: 'refresh'}, sender, resolve));
    assert.equal(disabled.snapshot.status, 'disabled');
    assert.equal(f.reads, reads);
  } finally {delete globalThis.chrome;}
});
