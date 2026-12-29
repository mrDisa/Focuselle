import assert from "node:assert/strict";
import http from "node:http";
import {readFile} from "node:fs/promises";
import {createRequire} from "node:module";
const require=createRequire(import.meta.url);
const {chromium}=require("playwright");
const {PGlite}=await import(process.env.PGLITE_MODULE||"@electric-sql/pglite");
const db=new PGlite();
const a="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", b="bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
const project="https://urxgyuoqgahxltovpeqv.supabase.co";
const root=process.env.PWA_ROOT;assert(root);
const server=http.createServer(async(req,res)=>{
 const path=new URL(req.url,"http://localhost").pathname;
 if(!path.startsWith("/mobile/"))return res.writeHead(404).end();
 const file=path.split("/").at(-1)||"index.html";
 try {const data=await readFile(root+"/"+file);res.writeHead(200,{"Content-Type":({js:"text/javascript",html:"text/html",css:"text/css",json:"application/json",png:"image/png",webmanifest:"application/manifest+json"})[file.split(".").at(-1)]||"application/octet-stream","Cache-Control":"no-store"});res.end(data);}catch{res.writeHead(404).end();}
});
const migration=new URL("../account-service/telegram-broker/supabase/migrations/",import.meta.url);
await db.exec(`create role anon; create role authenticated; create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
insert into auth.users values ('${a}'),('${b}');`);
for(const f of ["20261228233000_focuselle_account_sync.sql","20261229100000_focuselle_workspace_sync.sql"])await db.exec(await readFile(new URL(f,migration),"utf8"));
let pending=Promise.resolve();
function rpc(user,focus=[],day=[]){
 const work=async()=>{await db.query("select set_config('request.jwt.claim.sub',$1,false)",[user]);return (await db.query("select public.focuselle_workspace_exchange_v3($1::jsonb,$2::jsonb) as answer",[JSON.stringify(focus),JSON.stringify(day)])).rows[0].answer;};
 const result=pending.then(work);pending=result.catch(()=>{});return result;
}
const date=new Date(), d=[date.getFullYear(),String(date.getMonth()+1).padStart(2,"0"),String(date.getDate()).padStart(2,"0")].join("-");
const item={id:"mac-item",category:"work",minutes:30,energy:1,resource:"none",name:"Mac seed"};
await rpc(a,[],[{kind:"activity",id:item.id,payload:JSON.stringify(item),revision:0},{kind:"plan",id:"mac-plan",payload:JSON.stringify({id:"mac-plan",item,day:d}),revision:0}]);
await new Promise(resolve=>server.listen(0,"127.0.0.1",resolve));
const origin="http://127.0.0.1:"+server.address().port,url=origin+"/mobile/";
const browser=await chromium.launch(process.env.PWA_CHROMIUM?{executablePath:process.env.PWA_CHROMIUM}:{channel:"chrome"});
const errors=[],contexts=[];
async function newPage() {
 const context=await browser.newContext({locale:"ru-RU",viewport:{width:390,height:844},isMobile:true,hasTouch:true});contexts.push(context);
 await context.route(project+"/**",async route=>{
  const r=route.request(), u=new URL(r.url());
  const headers={"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"*","Access-Control-Allow-Methods":"GET,POST,OPTIONS","Content-Type":"application/json"};
  if(r.method()==="OPTIONS")return route.fulfill({status:204,headers});
  if(u.pathname==="/auth/v1/token") {
   const data=r.postDataJSON(), user=data.email==="b@example.test"?b:a;
   return route.fulfill({status:200,headers,json:{access_token:"test-token-"+user,refresh_token:"test-refresh-"+user,token_type:"bearer",expires_at:Date.now()/1000+3600,user:{id:user,user_metadata:{name:user===a?"Account A":"Account B"}}}});
  }
  if(u.pathname==="/auth/v1/logout")return route.fulfill({status:200,headers,body:"{}"});
  if(u.pathname==="/rest/v1/rpc/focuselle_workspace_exchange_v3") {
   const token=r.headers().authorization||"",user=token.replace("Bearer test-token-","");
   assert([a,b].includes(user));const body=r.postDataJSON();
   try {return route.fulfill({status:200,headers,json:await rpc(user,body.focus_changes,body.day_changes)});}
   catch(e){errors.push(e.message);return route.fulfill({status:400,headers,json:{error:"invalid"}});}
  }
  return route.abort();
 });
 const p=await context.newPage();p.setDefaultTimeout(10000);p.on("pageerror",e=>errors.push(e.message));await p.goto(url);await p.waitForSelector(".hero");
 return {p,context};
}
const click=(p,k)=>p.locator('[data-action="'+k+'"]').last().click();
const more=async p=>{if(!await p.locator("main[data-page=more]").count())await p.click("nav .quick-menu");};
const settled=p=>p.waitForFunction(()=>!document.documentElement.dataset.saving);
const synced=async p=>{await more(p);await p.waitForFunction(()=>document.querySelector("[data-cloud-status]")?.textContent==="Данные синхронизированы",null,{timeout:20000});};
const add=async(p,name)=>{
 await more(p);await click(p,"addToday");await p.fill("#quick-add [name=name]",name);await p.click("#quick-add .primary");await settled(p);
};
async function login(p,email,copy=false){
 await more(p);await click(p,"account");await p.fill("#accountEmail [name=email]",email);await p.fill("#accountEmail [name=password]","test-only-password");await p.click("#accountEmail button");
 await p.waitForFunction(()=>!!document.querySelector('[data-action="accountOpen"]')||document.querySelector("[data-cloud-status]")?.textContent==="Данные синхронизированы",null,{timeout:20000});
 if(await p.locator('[data-action="accountOpen"]').isVisible())await click(p,copy?"accountCopy":"accountOpen");
 await synced(p);
}
async function planNames(p){
 await click(p,"go:1");
 return await p.locator("main").innerText();
}
async function syncNow(p){
 await more(p);await click(p,"account");await click(p,"accountSync");await synced(p);
}
async function signOut(p){
 await more(p);await click(p,"account");await click(p,"accountLogout");await p.waitForFunction(()=>document.querySelector("[data-cloud-status]")?.textContent==="Локальный режим");await settled(p);
}
try {
 const one=await newPage(),two=await newPage();
 await add(one.p,"Private guest");
 await login(one.p,"a@example.test");
 let names=await planNames(one.p);assert.match(names,/Mac seed/);assert.doesNotMatch(names,/Private guest/);
 await login(two.p,"a@example.test");assert.match(await planNames(two.p),/Mac seed/);
 await add(one.p,"Phone one");
 await synced(one.p);
 // Offline edits from a second device are saved locally and merged on reconnect.
 await two.context.setOffline(true);await add(two.p,"Phone two offline");await two.context.setOffline(false);await syncNow(two.p);
 assert.match(await planNames(two.p),/Phone one/);assert.match(await planNames(two.p),/Phone two offline/);
 await syncNow(one.p);names=await planNames(one.p);assert.match(names,/Phone two offline/);
 // The same plan changes while one phone is offline: no silent overwrite.
 await two.context.setOffline(true);
 await two.p.locator(".entry").filter({hasText:"Mac seed"}).click();
 await two.p.locator('[data-action^="schedule:"]').click();
 await two.p.fill("#schedule [name=time]","10:30");
 await two.p.click("#schedule button");await settled(two.p);
 let old=(await rpc(a)).day.records.find(r=>r.id==="mac-plan");
 const other={...JSON.parse(old.payload),startMinute:660};
 await rpc(a,[],[{...old,payload:JSON.stringify(other)}]);
 await two.context.setOffline(false);await more(two.p);await click(two.p,"account");await click(two.p,"accountSync");
 await two.p.waitForFunction(()=>document.querySelector("[data-cloud-status]")?.textContent==="Нужно разрешить различия",null,{timeout:20000});
 assert.equal(JSON.parse((await rpc(a)).day.records.find(r=>r.id==="mac-plan").payload).startMinute,660);
 await click(two.p,"account");await click(two.p,"accountKeepLocal");await synced(two.p);
 assert.equal(JSON.parse((await rpc(a)).day.records.find(r=>r.id==="mac-plan").payload).startMinute,630);
 await syncNow(one.p);assert.match(await planNames(one.p),/10:30/);
 await signOut(one.p);names=await planNames(one.p);assert.match(names,/Private guest/);assert.doesNotMatch(names,/Phone one|Mac seed/);
 await login(one.p,"b@example.test");names=await planNames(one.p);assert.doesNotMatch(names,/Phone one|Mac seed|Private guest/);
 await signOut(one.p);await login(one.p,"a@example.test");names=await planNames(one.p);assert.match(names,/Phone one/);
 await one.p.reload();await one.p.waitForSelector(".hero");await synced(one.p);assert.match(await planNames(one.p),/Phone two offline/);
 const three=await newPage();
 await add(three.p,"Guest explicitly copied");
 await login(three.p,"b@example.test",true);
 assert.match(await planNames(three.p),/Guest explicitly copied/);
 await signOut(three.p);assert.match(await planNames(three.p),/Guest explicitly copied/);
 const bRows=(await rpc(b)).day.records.filter(r=>r.kind==="plan"&&r.payload);
 assert.equal(bRows.length,1);
 assert.deepEqual(errors,[]);
 console.log("PASS browser: native plan to PWA, two signed-in devices, offline merge, explicit same-record conflict, guest isolation, logout/account switch and reload");
} finally {for(const c of contexts)await c.close();await browser.close();await db.close();await new Promise(r=>server.close(r));}
