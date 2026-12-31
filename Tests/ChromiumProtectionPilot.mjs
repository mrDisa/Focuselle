import {spawn,execFile} from 'node:child_process';
import {promisify} from 'node:util';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {createHash} from 'node:crypto';
import http from 'node:http';
import assert from 'node:assert/strict';

// A genuine Chromium process with a private temporary profile and loopback
// pages. Do not write to the user's existing NativeMessagingHosts or browser
// profile. The test copy uses a unique host name and pregranted local test
// permissions; production worker logic and native framing remain unchanged.
const chrome = process.env.FOCUSELLE_TEST_CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const root = await fs.mkdtemp(path.join(os.tmpdir(),'focuselle-chromium-pilot-'));
const profile=path.join(root,'profile'), extension=path.join(root,'extension'), bridge=path.join(root,'bridge');
const server=http.createServer((_,res)=>{res.setHeader('content-type','text/html');res.end('<!doctype html><title>Focuselle isolated page</title><h1>Local test page</h1>')});
const exec=promisify(execFile);
let child, shield;
const visible=process.env.FOCUSELLE_CHROMIUM_VISIBLE==='1';
let stderr='';
let seq=0, input='';
const pending=new Map(), sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function wait(description,predicate,ms=12000){
  const limit=Date.now()+ms; let last;
  while(Date.now()<limit){
    try{const value=await predicate();if(value)return value}catch(e){last=e}
    await sleep(250);
  }
  throw Error(description+(last?': '+last.message:''));
}
function send(method,params={},sessionId){
  const id=++seq;
  return new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout: '+method))},10000);
    pending.set(id,{resolve,reject,timer});
    child.stdio[3].write(JSON.stringify({id,method,params,...(sessionId?{sessionId}:{})})+'\0');
  });
}
try{
  await fs.mkdir(path.join(profile,'NativeMessagingHosts'),{recursive:true});
  await fs.mkdir(bridge);
  await fs.cp('Focuselle/Resources/BrowserExtension',extension,{recursive:true});
  const manifest=JSON.parse(await fs.readFile(path.join(extension,'manifest.json'),'utf8'));
  const testHost='dev.focuselle.chromium_pilot';
  // Test permissions only, never modify production extension settings.
  manifest.permissions=[...manifest.permissions,...manifest.optional_permissions];
  delete manifest.optional_permissions;
  await fs.writeFile(path.join(extension,'manifest.json'),JSON.stringify(manifest));
  const worker=path.join(extension,'worker.mjs');
  await fs.writeFile(worker,(await fs.readFile(worker,'utf8')).replace("'dev.focuselle.sites'","'"+testHost+"'"));
  const id=[...createHash('sha256').update(Buffer.from(manifest.key,'base64')).digest().subarray(0,16)].flatMap(b=>[String.fromCharCode(97+(b>>4)),String.fromCharCode(97+(b&15))]).join('');
  const origin='chrome-extension://'+id+'/';
  const launcher=path.join(root,'host.sh');
  const q=x=>"'"+x.replaceAll("'","'\\''")+"'";
  const host=path.resolve('.build/FocuselleBrowserHostFixture');
  await fs.writeFile(launcher,'#!/bin/sh\nexport FOCUSELLE_BROWSER_TEST_ROOT='+q(bridge)+'\nexec '+q(host)+' --browser com.google.Chrome --origin '+q(origin)+' "$@"\n',{mode:0o700});
  await fs.writeFile(path.join(profile,'NativeMessagingHosts',testHost+'.json'),JSON.stringify({name:testHost,description:'Focuselle isolated pilot',path:launcher,type:'stdio',allowed_origins:[origin]}));
  await fs.writeFile(path.join(bridge,'browser-consent'),'com.google.Chrome');
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const port=server.address().port;
  child=spawn(chrome,[...(visible?['--new-window','--window-size=980,720']:['--headless=new']),'--remote-debugging-pipe','--enable-unsafe-extension-debugging','--user-data-dir='+profile,
    '--no-first-run','--no-default-browser-check','--disable-sync','--disable-background-networking','--disable-component-update','--no-proxy-server',
    '--host-resolver-rules=MAP blocked.focuselle.test 127.0.0.1, MAP allowed.focuselle.test 127.0.0.1, EXCLUDE localhost','about:blank'],
    {stdio:['ignore','ignore','pipe','pipe','pipe']});
  child.stderr.on('data',d=>{stderr=(stderr+d.toString()).slice(-4000)});
  child.stdio[4].on('data',chunk=>{
    input+=chunk.toString();
    let i;while((i=input.indexOf('\0'))>=0){
      const raw=input.slice(0,i);input=input.slice(i+1);if(!raw)continue;
      try{const msg=JSON.parse(raw);const p=pending.get(msg.id);if(p){clearTimeout(p.timer);pending.delete(msg.id);msg.error?p.reject(Error(msg.error.message)):p.resolve(msg.result)}}catch{}
    }
  });
  const version=await send('Browser.getVersion');
  console.log('Isolated Chromium:',version.product);
  const loaded=await send('Extensions.loadUnpacked',{path:extension});
  assert.equal(loaded.id,id);
  const sw=await wait('Extension service worker did not start',async()=>{
    const r=await send('Target.getTargets');return r.targetInfos.find(t=>t.type==='service_worker'&&t.url.startsWith(origin))
  });
  const swSession=(await send('Target.attachToTarget',{targetId:sw.targetId,flatten:true})).sessionId;
  const evalWorker=async expression=>send('Runtime.evaluate',{expression,awaitPromise:true,returnByValue:true},swSession);
  await evalWorker("chrome.storage.local.set({enabled:true})");
  const target=(await send('Target.createTarget',{url:'http://blocked.focuselle.test:'+port+'/'})).targetId;
  await send('Target.activateTarget',{targetId:target});
  const page=(await send('Target.attachToTarget',{targetId:target,flatten:true})).sessionId;
  await send('Page.bringToFront',{},page);
  async function snapshot(){
    const dir=path.join(bridge,'BrowserSessions');
    let all=[];try{all=await fs.readdir(dir)}catch{}
    for(const f of all){if(!f.endsWith('.json'))continue;const s=JSON.parse(await fs.readFile(path.join(dir,f),'utf8'));if(s.browserID==='com.google.Chrome')return s}
  }
  const blocked=await wait('No blocked-tab snapshot from actual Chromium extension/native host',async()=>{const s=await snapshot();return s?.domain==='blocked.focuselle.test'?s:null});
  assert.deepEqual(Object.keys(blocked).sort(),['browserID','domain','observedAt','status']);
  console.log('PASS actual active tab -> native host: blocked.focuselle.test');
  console.log((await exec(path.resolve('.build/ProBrowserBridgeProtectionTests'),['--chromium-snapshot',bridge,'blocked.focuselle.test'],{timeout:8000})).stdout.trim());
  const uiDir=path.join(bridge,'pilot-ui');
  if(visible){
    shield=spawn(path.resolve('.build/LiveProProtectionTests'),['--chromium-ui',bridge,String(child.pid)],{stdio:['ignore','inherit','inherit']});
    await wait('Scoped live Chromium shield not visible',async()=>{await fs.access(path.join(uiDir,'blocked'));return true},16000);
  }
  await send('Page.navigate',{url:'http://allowed.focuselle.test:'+port+'/'},page);
  await wait('No allowed-tab snapshot',async()=>{const s=await snapshot();return s?.domain==='allowed.focuselle.test'});
  console.log('PASS actual tab navigation -> native host: allowed.focuselle.test');
  console.log((await exec(path.resolve('.build/ProBrowserBridgeProtectionTests'),['--chromium-snapshot',bridge,'allowed.focuselle.test'],{timeout:8000})).stdout.trim());
  if(visible){
    await wait('Scoped live Chromium shield did not release allowed tab',async()=>{await fs.access(path.join(uiDir,'allowed'));return true});
    await send('Page.navigate',{url:'http://blocked.focuselle.test:'+port+'/'},page);
    await wait('Scoped live Chromium shield did not return to blocked tab',async()=>{await fs.access(path.join(uiDir,'reentered'));return true});
  }
  await evalWorker("chrome.storage.local.set({enabled:false})");
  // Event-based worker refresh, exactly the production popup route.
  const popup=(await send('Target.createTarget',{url:origin+'popup.html'})).targetId;
  const popupSession=(await send('Target.attachToTarget',{targetId:popup,flatten:true})).sessionId;
  await send('Runtime.evaluate',{expression:"chrome.runtime.sendMessage({type:'refresh'})",awaitPromise:true},popupSession);
  await wait('Opt-out did not clear domain',async()=>{const s=await snapshot();return !s?.domain});
  console.log('PASS actual extension stops reporting after opt-out');
  if(visible){
    await wait('Scoped live Chromium shield did not release on opt-out',async()=>{await fs.access(path.join(uiDir,'stopped'));return true});
    const code=shield.exitCode??await new Promise(r=>shield.once('exit',r));
    assert.equal(code,0);
  }
}catch(error){
  console.error('Chromium pilot not confirmed:',error.message);
  if(stderr)console.error(stderr.replaceAll(root,'<temporary profile>').slice(-1200));
  process.exitCode=1;
}finally{
  if(shield&&shield.exitCode===null){shield.kill('SIGTERM');await Promise.race([new Promise(r=>shield.once('exit',r)),sleep(1000)])}
  if(child&&!child.killed){
    try{await Promise.race([send('Browser.close'),sleep(1500)])}catch{}
    if(child.exitCode===null){child.kill('SIGTERM');await Promise.race([new Promise(r=>child.once('exit',r)),sleep(2000)])}
  }
  for(const p of pending.values()){clearTimeout(p.timer);p.reject(Error('Browser closed'))}
  server.close();
  await fs.rm(root,{recursive:true,force:true});
}
