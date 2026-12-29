// Native visual contract and safe migration from the old default appearance.
import assert from "node:assert/strict";
import {createServer} from "node:http";
import {readFile} from "node:fs/promises";
import {join} from "node:path";
import {createRequire} from "node:module";
const {chromium}=createRequire(import.meta.url)("playwright");
const root=process.env.PWA_ROOT;
assert(root,"Run scripts/package-pwa.py first and set PWA_ROOT");
const types={html:"text/html",js:"text/javascript",css:"text/css",json:"application/json",png:"image/png",webmanifest:"application/manifest+json"};
const server=createServer(async(req,res)=>{
 const name=new URL(req.url,"http://localhost").pathname.replace(/^\/mobile\/?/,"")||"index.html";
 try{const bytes=await readFile(join(root,name));res.setHeader("Content-Type",types[name.split(".").at(-1)]||"application/octet-stream");res.end(bytes);}catch{res.writeHead(404).end();}
});
await new Promise(r=>server.listen(0,"127.0.0.1",r));
const browser=await chromium.launch(process.env.PWA_CHROMIUM?{executablePath:process.env.PWA_CHROMIUM}:{channel:"chrome"});
const context=await browser.newContext({locale:"ru-RU",timezoneId:"Europe/Moscow",viewport:{width:390,height:844},isMobile:true,hasTouch:true});
const page=await context.newPage();
try{
 await page.goto("http://127.0.0.1:"+server.address().port+"/mobile/");
 await page.waitForSelector(".hero");
 await page.evaluate(async()=>{
  const db=await new Promise((r,j)=>{const q=indexedDB.open("focuselle",1);q.onsuccess=()=>r(q.result);q.onerror=j;});
  const tx=db.transaction("day","readwrite"), table=tx.objectStore("day"), get=table.get("v1");
  get.onsuccess=()=>{const state={...(get.result||{}),appearance:"ios",theme:"lightMode",own:[{id:"migration-fixture",name:"Проверка",category:"work",minutes:30,energy:1,resource:"none"}]};delete state.nativeAppearance;table.put(state,"v1");};
  await new Promise((r,j)=>{tx.oncomplete=r;tx.onerror=j;});db.close();
 });
 await page.reload();
 await page.waitForSelector(".hero");
 await page.waitForFunction(()=>document.documentElement.dataset.appearance==="classic"&&!document.documentElement.classList.contains("dark"));
 await page.waitForFunction(()=>!document.documentElement.dataset.saving);
 assert.deepEqual(await page.evaluate(()=>{const s=getComputedStyle(document.documentElement);return ["--bg","--surface","--ink","--secondary","--line"].map(k=>s.getPropertyValue(k).trim().toLowerCase());}),["#f3f3f3","#ffffff","#111111","#525252","#e0e0e0"]);
 const data=await page.evaluate(async()=>{
   const db=await new Promise(r=>{const q=indexedDB.open("focuselle",1);q.onsuccess=()=>r(q.result);});
   const result=await new Promise(r=>{const q=db.transaction("day").objectStore("day").get("v1");q.onsuccess=()=>r(q.result);});
   db.close();return result;
 });
 assert.equal(data.appearance,"classic");assert.equal(data.nativeAppearance,1);assert(data.own.some(v=>v.id==="migration-fixture"));
 await page.click("nav .quick-menu");await page.click('[data-action="go:4"]');await page.check("[name=accent]");await page.waitForFunction(()=>!document.documentElement.dataset.saving);await page.reload();await page.waitForSelector(".hero");assert.equal(await page.getAttribute("html","data-appearance"),"ios");
 console.log("PASS native appearance: legacy default migrated, existing data untouched, explicit color preference persisted");
}finally{await context.close();await browser.close();await new Promise(r=>server.close(r));}
