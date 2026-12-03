import {test} from 'node:test';
import assert from 'node:assert/strict';
const event = () => ({listeners:[], addListener(fn) {this.listeners.push(fn);}, emit(...args) {return this.listeners.map(fn => fn(...args));}});
const savedLocal = {enabled: false}, savedSession = {};
let permission = true, reads = 0;
let window = {id: 1, focused: true, incognito: false};
let tab = {id:1, windowId:1, active:true, incognito:false, url:'https://docs.example.com/private?q=secret', title:'private title'};
let sent = [], port, beat;
const interval = globalThis.setInterval, clear = globalThis.clearInterval;
globalThis.setInterval = fn => {beat = fn; return 123;}; globalThis.clearInterval = () => {};
globalThis.chrome = {
 storage: {local:{async get(){return savedLocal;}},session:{async set(value){Object.assign(savedSession,value);}}},
 permissions:{async contains(){return permission;}, onRemoved:event()},
 windows:{async getLastFocused(){return window;},onFocusChanged:event()},
 tabs:{async query(){reads++;return [tab];},onActivated:event(),onRemoved:event(),onUpdated:event()},
 alarms:{create(){},onAlarm:event()},
 runtime:{id:'test',getURL:path=>'chrome-extension://test/'+path,onMessage:event(),connectNative(name){
  assert.equal(name,'dev.focuselle.sites');
  port={onMessage:event(),onDisconnect:event(),postMessage(value){sent.push(value);},disconnect(){}};
  queueMicrotask(()=>port.onMessage.emit({type:'hello',session:'00000000-0000-0000-0000-000000000001',allowed:true}));
  return port;
 }}
};
const {refresh} = await import('../Focuselle/Resources/BrowserExtension/worker.mjs');
const settle = async()=>{for(let i=0;i<6;i++)await new Promise(setImmediate);};
await settle();
test('production extension stays off until consent, projects only hostnames, clears private/denied/paused state', async()=>{
 assert.equal(reads,0);
 savedLocal.enabled=true; await refresh(); await settle();
 assert.ok(sent.some(value=>value.domain==='docs.example.com'));
 assert.ok(sent.every(value=>!JSON.stringify(value).includes('secret')&&!JSON.stringify(value).includes('private title')));
 assert.deepEqual(Object.keys(savedSession).sort(),['bridgeError','connected','status']);
 assert.equal(savedSession.bridgeError,null,'Successful handshake clears diagnostics without storing tab data');
 const before=reads;
 window={...window,incognito:true}; await refresh();
 assert.equal(reads,before,'Private windows must not even query tabs');
 assert.equal(sent.at(-1).status,'unavailable'); assert.ok(!('domain' in sent.at(-1)));
 window={...window,incognito:false};
 permission=false; await refresh(); assert.equal(reads,before); assert.equal(sent.at(-1).status,'noAccess');
 permission=true; port.onMessage.emit({type:'ack',allowed:false}); await refresh();
 assert.equal(reads,before,'Paused application must stop tab reads');
 savedLocal.enabled=false; await refresh(); assert.equal(sent.at(-1).status,'disabled');
 globalThis.setInterval=interval;globalThis.clearInterval=clear;
});
