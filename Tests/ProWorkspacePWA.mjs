import assert from "node:assert/strict";
import http from "node:http";
import {readFile,mkdir} from "node:fs/promises";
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
await db.exec(`create role anon; create role authenticated; create role service_role bypassrls; create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
insert into auth.users values ('${a}'),('${b}');`);
for(const f of ["20261228233000_focuselle_account_sync.sql","20261229100000_focuselle_workspace_sync.sql","20261229110000_focuselle_pro.sql"])await db.exec(await readFile(new URL(f,migration),"utf8"));
let pending=Promise.resolve();
function rpc(user,focus=[],day=[]){
 const work=async()=>{await db.query("select set_config('request.jwt.claim.sub',$1,false)",[user]);return (await db.query("select public.focuselle_workspace_exchange_v3($1::jsonb,$2::jsonb) as answer",[JSON.stringify(focus),JSON.stringify(day)])).rows[0].answer;};
 const result=pending.then(work);pending=result.catch(()=>{});return result;
}
const date=new Date();
const d=new Intl.DateTimeFormat("en-CA",{timeZone:"Europe/Moscow",year:"numeric",month:"2-digit",day:"2-digit"}).format(date);
const g1="33333333-3333-3333-3333-333333333333",g2="55555555-5555-5555-5555-555555555555";
const montage={id:"montage",category:"work",minutes:50,energy:1,resource:"none",name:"Монтаж"};
const english={id:"english",category:"learn",minutes:30,energy:1,resource:"none",name:"Английский"};
const meeting={id:"meeting",category:"social",minutes:30,energy:1,resource:"none",name:"Встреча"};
const rr=(kind,id,value,revision=0)=>({kind,id,payload:JSON.stringify(value),revision});
const historyGoals=[];
const todayRows=[rr("activity",montage.id,montage),rr("activity",english.id,english),rr("activity",meeting.id,meeting),rr("assignment",montage.id,{id:montage.id,goalID:g1}),rr("assignment",english.id,{id:english.id,goalID:g2}),rr("habit",english.id,{id:english.id}),rr("habit",montage.id,{id:montage.id}),rr("plan","fixed-meeting",{id:"fixed-meeting",item:meeting,day:d,startMinute:960}),rr("plan","unscheduled-english",{id:"unscheduled-english",item:english,day:d}),rr("plan","missed-work",{id:"missed-work",item:{...meeting,id:"missed",name:"Разбор материалов"},day:d,startMinute:480})];
for(let i=1;i<=6;i++){
 const past=new Date(d+"T12:00:00Z");past.setUTCDate(past.getUTCDate()-i);const key=past.toISOString().slice(0,10);
 const id="history-"+i,completed=i%3!==0;
 historyGoals.push(rr("goalDay",key+"."+g1,{day:key,goalID:g1,title:"Монтаж",targetSeconds:45*60,seconds:completed?35*60:0}));
 todayRows.push(rr("plan",id,{id,item:montage,day:key,startMinute:540,...(completed?{completedAt:Date.parse(key+"T10:00:00Z")/1000}:{})}));
 if(completed)todayRows.push(rr("entry","time-"+i,{id:"time-"+i,item:montage,start:Date.parse(key+"T09:00:00Z")/1000,end:Date.parse(key+"T09:35:00Z")/1000,goalID:g1,planID:id}));
}
await rpc(a,[...historyGoals,rr("goal",g1,{id:g1,title:"Монтаж",period:"week",targetMinutes:300,taskIDs:[]}),rr("goal",g2,{id:g2,title:"Английский",period:"day",targetMinutes:45,taskIDs:[]})],todayRows);
const n=Math.floor(Date.now()/1000);
await db.exec("set role service_role");
await db.query("select public.focuselle_pro_apply_event($1::uuid,$2,$3,$4::bigint,$5,$6::bigint,$7::bigint)",[a,"test-provider","1".repeat(64),1,"grant",n-30,n+86400]);
await db.exec("reset role");
async function entitlement(user){
 const work=async()=>{await db.query("select set_config('request.jwt.claim.sub',$1,false)",[user]);return (await db.query("select public.focuselle_pro_entitlement() as answer")).rows[0].answer;};
 const result=pending.then(work);pending=result.catch(()=>{});return result;
}
await new Promise(resolve=>server.listen(0,"127.0.0.1",resolve));
const origin="http://127.0.0.1:"+server.address().port,url=origin+"/mobile/";
const browser=await chromium.launch(process.env.PWA_CHROMIUM?{executablePath:process.env.PWA_CHROMIUM}:{channel:"chrome"});
const errors=[],contexts=[];
async function newPage() {
 const context=await browser.newContext({locale:"ru-RU",timezoneId:"Europe/Moscow",viewport:{width:390,height:844},isMobile:true,hasTouch:true});contexts.push(context);
 await context.route(project+"/**",async route=>{
  const r=route.request(), u=new URL(r.url());
  const headers={"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"*","Access-Control-Allow-Methods":"GET,POST,OPTIONS","Content-Type":"application/json"};
  if(r.method()==="OPTIONS")return route.fulfill({status:204,headers});
  if(u.pathname==="/auth/v1/token") {
   const data=r.postDataJSON(), user=data.email==="b@example.test"?b:a;
   return route.fulfill({status:200,headers,json:{access_token:"test-token-"+user,refresh_token:"test-refresh-"+user,token_type:"bearer",expires_at:Date.now()/1000+3600,user:{id:user,user_metadata:{name:user===a?"Алекс":"Пользователь Free"},app_metadata:{provider:"email"},created_at:"2026-12-01T12:00:00Z"}}});
  }
  if(u.pathname==="/auth/v1/logout")return route.fulfill({status:200,headers,body:"{}"});
  if(u.pathname==="/rest/v1/rpc/focuselle_pro_entitlement"){
   const user=(r.headers().authorization||"").replace("Bearer test-token-","");
   assert([a,b].includes(user));return route.fulfill({status:200,headers,json:await entitlement(user)});
  }
  if(u.pathname==="/rest/v1/rpc/focuselle_workspace_exchange_v3") {
   const token=r.headers().authorization||"",user=token.replace("Bearer test-token-","");
   assert([a,b].includes(user));const body=r.postDataJSON();
   try {return route.fulfill({status:200,headers,json:await rpc(user,body.focus_changes,body.day_changes)});}
   catch(e){errors.push(e.message);return route.fulfill({status:400,headers,json:{error:"invalid"}});}
  }
  return route.abort();
 });
 const p=await context.newPage();p.setDefaultTimeout(10000);await p.clock.setFixedTime(date);p.on("pageerror",e=>errors.push(e.message));await p.goto(url);await p.waitForSelector(".hero");
 return {p,context};
}
const click=(p,k)=>p.locator('[data-action="'+k+'"]:visible').last().click();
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
const screenshots=process.env.PRO_SCREENSHOTS;
if(screenshots)await mkdir(screenshots,{recursive:true});
const shot=async(p,name,scroll=false)=>{if(!screenshots)return;await p.waitForTimeout(300);if(scroll)await p.locator("dialog[open]").evaluate(e=>e.scrollTop=e.scrollHeight);await p.screenshot({path:screenshots+"/"+name+".png"});};
const dismiss=async p=>{await p.locator("dialog[open]").evaluate(e=>e.close());await p.waitForTimeout(100);};
try {
 const one=await newPage(),two=await newPage();
 const palette=async p=>p.evaluate(()=>{const e=getComputedStyle(document.querySelector("main"));return ["--bg","--surface","--ink","--secondary","--line"].map(k=>e.getPropertyValue(k).trim().toLowerCase());});
 assert.deepEqual(await palette(one.p),["#000000","#161616","#fafafa","#b5b5b5","#303030"]);
 await click(one.p,"newHabit");await one.p.locator(".habit-choice").first().click();await settled(one.p);await one.p.waitForSelector(".native-habit");await one.p.waitForFunction(()=>!document.querySelector("dialog[open]"));await one.p.locator(".native-habit [data-action^='habit:']").first().click();await one.p.locator("[data-action^='confirm-habit:']").click();await settled(one.p);

 await more(one.p);await click(one.p,"proHome");await one.p.waitForSelector(".pro-price");
 await shot(one.p,"01-pro-free");await dismiss(one.p);
 await login(one.p,"a@example.test");await one.p.waitForFunction(()=>document.querySelector(".pro-card-footer")?.textContent.includes("Подписка активна"));
 await shot(one.p,"09-more");await click(one.p,"account");await one.p.waitForSelector(".account-heatmap");assert.equal(await one.p.locator(".account-heatmap i").count(),364);await shot(one.p,"10-profile",true);await dismiss(one.p);await click(one.p,"go:0");await shot(one.p,"11-today");await click(one.p,"go:1");await shot(one.p,"12-planner");assert((await one.p.locator(".planner-gap").count())>0);await one.p.locator(".planner-gap button").first().click();await one.p.waitForSelector("[data-action^='gapNew:']");await one.p.locator("[data-action^='gapNew:']").click();await one.p.waitForSelector("#quick-add");await shot(one.p,"17-gap-editor");await dismiss(one.p);await click(one.p,"go:3");assert.deepEqual(await palette(one.p),["#000000","#161616","#fafafa","#b5b5b5","#303030"]);await shot(one.p,"13-progress");await click(one.p,"sectionGoals");await one.p.waitForSelector(".native-goal-heatmap");assert.equal(await one.p.locator(".native-goal-heatmap i").count(),91);await shot(one.p,"16-goals-progress");await click(one.p,"sectionTime");await more(one.p);await click(one.p,"go:2");await shot(one.p,"18-focus");await more(one.p);
 await click(one.p,"proHome");await one.p.waitForSelector(".pro-active-note");await shot(one.p,"02-pro-active");await dismiss(one.p);
 await login(two.p,"b@example.test");await two.p.waitForFunction(()=>document.querySelector(".pro-card-footer")?.textContent.includes("199"));
 await click(two.p,"go:1");await click(two.p,"proFeature:plan");
 await two.p.waitForSelector(".pro-pay-unavailable");assert.equal(await two.p.locator("#pro-plan-controls").count(),0);await dismiss(two.p);
 await click(one.p,"go:1");await click(one.p,"proFeature:plan");
 await one.p.waitForSelector("#pro-plan-controls");await one.p.fill("#pro-plan-controls [name=budget]","120");
 await one.p.click("#pro-plan-controls button");await one.p.waitForSelector(".pro-plan-row");
 await settled(one.p);await shot(one.p,"03-smart-plan-top");await shot(one.p,"03-smart-plan",true);
 await click(one.p,"proApplyPlan");await one.p.waitForFunction(()=>!document.querySelector("dialog[open]"));await settled(one.p);
 await syncNow(one.p);
 let r=await rpc(a);assert(r.day.records.some(x=>x.kind==="plan"&&x.id==="fixed-meeting"&&JSON.parse(x.payload).startMinute===960));
 assert(r.day.records.filter(x=>x.kind==="plan"&&x.payload).length>8);
 await click(one.p,"go:1");await click(one.p,"proFeature:adapt");await one.p.waitForSelector("#pro-plan-controls");
 await one.p.fill("#pro-plan-controls [name=budget]","45");await one.p.click("#pro-plan-controls button");await settled(one.p);await one.p.waitForSelector(".pro-plan-row");await shot(one.p,"04-adaptive-plan",true);await click(one.p,"proApplyPlan");await one.p.waitForFunction(()=>!document.querySelector("dialog[open]"));await settled(one.p);await syncNow(one.p);r=await rpc(a);assert(JSON.parse(r.day.records.find(x=>x.id==="missed-work").payload).startMinute>480);assert(JSON.parse(r.day.records.find(x=>x.id==="fixed-meeting").payload).startMinute===960);
 await click(one.p,"go:3");await click(one.p,"proFeature:report");await one.p.waitForSelector(".pro-chart");await shot(one.p,"05-weekly-report");await shot(one.p,"06-goal-insights",true);await dismiss(one.p);
 await click(one.p,"go:1");await click(one.p,"proFeature:templates");await one.p.fill("#pro-template-create [name=name]","Учебный день");
 await one.p.click("#pro-template-create button");await one.p.waitForSelector(".pro-template-row");await settled(one.p);await shot(one.p,"07-template-list");
 await one.p.locator('[data-action^="proTemplatePreview:"]').click();await one.p.waitForSelector("#pro-template-refresh");const nextDay=new Date(d+"T12:00:00Z");nextDay.setUTCDate(nextDay.getUTCDate()+1);await one.p.fill("#pro-template-refresh [name=startDay]",nextDay.toISOString().slice(0,10));await one.p.click("#pro-template-refresh button");await one.p.waitForSelector('[data-action="proTemplateApply"]');await shot(one.p,"08-template-preview",true);
 await click(one.p,"proTemplateApply");await one.p.waitForFunction(()=>!document.querySelector("dialog[open]"));await settled(one.p);await syncNow(one.p);
 r=await rpc(a);assert(r.day.records.some(x=>x.kind==="proTemplate"&&x.payload));
 // Revocation cannot enable paid UI on the free device or survive logout.
 await signOut(one.p);await more(one.p);await click(one.p,"proHome");await one.p.waitForSelector(".pro-price");assert.equal(await one.p.locator(".pro-active-note").count(),0);
 await dismiss(one.p);await more(one.p);await click(one.p,"go:4");await click(one.p,"theme:lightMode");await click(one.p,"return");await click(one.p,"go:0");assert.deepEqual(await palette(one.p),["#f3f3f3","#ffffff","#111111","#525252","#e0e0e0"]);await shot(one.p,"14-today-light");await more(one.p);await click(one.p,"proHome");await shot(one.p,"15-subscription-light");
 assert.deepEqual(errors,[]);
 console.log("PASS Pro PWA: real DB entitlement/Free gate, active account badge, plan preview/apply, adaptation, analytics, template capture/apply, logout");
} finally {for(const c of contexts)await c.close();await browser.close();await db.close();await new Promise(r=>server.close(r));}
