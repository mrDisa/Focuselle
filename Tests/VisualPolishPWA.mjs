// Visual smoke coverage for small iPhone / standard / large phone, light and dark.
import assert from "node:assert/strict";
import {createServer} from "node:http";
import {readFile,mkdir} from "node:fs/promises";
import {join} from "node:path";
import {createRequire} from "node:module";
const {chromium,webkit}=createRequire(import.meta.url)("playwright");
const safari=process.argv.includes("--webkit");
const root=process.env.PWA_ROOT, shots=process.env.VISUAL_SHOTS;
assert(root);if(shots)await mkdir(shots,{recursive:true});
const types={html:"text/html",js:"text/javascript",css:"text/css",json:"application/json",png:"image/png",woff2:"font/woff2",webmanifest:"application/manifest+json"};
const server=createServer(async(req,res)=>{
 const name=new URL(req.url,"http://localhost").pathname.replace(/^\/mobile\/?/,"")||"index.html";
 try{res.setHeader("Content-Type",types[name.split(".").at(-1)]||"application/octet-stream");res.end(await readFile(join(root,name)));}catch{res.writeHead(404).end();}
});
await new Promise(r=>server.listen(0,"127.0.0.1",r));
const browser=await (safari?webkit:chromium).launch(safari?{}:process.env.PWA_CHROMIUM?{executablePath:process.env.PWA_CHROMIUM}:{channel:"chrome"});
const ctx=await browser.newContext({locale:"ru-RU",timezoneId:"Europe/Moscow",viewport:{width:390,height:844},isMobile:true,hasTouch:true,reducedMotion:"reduce"});
const page=await ctx.newPage();page.setDefaultTimeout(15000);
const errors=[];page.on("pageerror",e=>errors.push(e.message));
const press=locator=>safari?locator.tap():locator.click();
const action=async(name,scope="")=>press(page.locator(scope+' [data-action="'+name+'"]:visible').last());
const more=()=>press(page.locator("nav .quick-menu"));
const close=async()=>{await page.keyboard.press("Escape");await page.waitForFunction(()=>!document.querySelector("dialog[open]"));};
const stable=async()=>{await page.evaluate(()=>document.fonts.ready);await page.waitForTimeout(180);};
async function inspect(name,width,theme){
 await stable();
 const failures=await page.evaluate(()=>{
  const active=[...document.querySelectorAll("dialog[open]")].at(-1);
  const scope=active||document.querySelector("main");
  const issues=[];
  if(document.documentElement.scrollWidth>innerWidth+1)issues.push("document has horizontal overflow");
  if(scope.scrollWidth>scope.clientWidth+2)issues.push("active screen has horizontal overflow");
  if(active&&Number(getComputedStyle(active).opacity)<0.99)issues.push("dialog is translucent");
  const header=[...scope.querySelectorAll("h1")].find(e=>!e.closest(".sr,[hidden]")&&e.getBoundingClientRect().height>1);
  if(header&&parseFloat(getComputedStyle(header).fontSize)>28.1)issues.push("oversized workspace title");
  const email=scope.querySelector("#accountEmail input");
  if(email&&email.getBoundingClientRect().width<email.parentElement.getBoundingClientRect().width-3)issues.push("email field is narrower than its row");
  for(const e of scope.querySelectorAll("button,h1,h2,h3,label,input,select")){
    const r=e.getBoundingClientRect(),s=getComputedStyle(e);
    if(r.width<1||r.height<1||s.visibility==="hidden"||s.display==="none"||e.classList.contains("sr")||e.closest("[hidden],.account-calendar-scroll"))continue;
    if(r.left < -2||r.right>innerWidth+2)issues.push(e.tagName+" "+(e.textContent||e.name||"").trim().slice(0,45)+" crosses screen");
    if(s.overflowX==="visible"&&e.scrollWidth>e.clientWidth+4&&r.height<200&&e.clientWidth>40&&!e.querySelector("svg"))issues.push(e.tagName+" "+(e.textContent||"").trim().slice(0,45)+" text overflow");
  }
  return issues.slice(0,20);
 });
 assert.deepEqual(failures,[],theme+" "+width+" "+name);
 if(shots)await page.screenshot({path:join(shots,theme+"-"+width+"-"+name+".png")});
}
async function themeMode(theme){
 await more();await action("go:4");await action("theme:"+theme+"Mode","#preferences");await action("return","#preferences");
 await page.waitForFunction(()=>!document.querySelector("#preferences[open]"));
}
try{
 await page.goto("http://127.0.0.1:"+server.address().port+"/mobile/");await page.waitForSelector(".hero");
 await more();await action("addToday","main");await page.fill("#quick-add [name=name]","Монтаж и обработка большого проекта");await page.click("#quick-add .primary");await stable();
 for(const theme of ["dark","light"]){
  await themeMode(theme);
  for(const width of [320,390,430]){
   await page.setViewportSize({width,height:width===320?660:width===390?844:932});
   await action("go:0","nav");await inspect("today",width,theme);
   await action("newGoal","main");await inspect("goal-editor",width,theme);await close();
   await action("go:1","nav");await inspect("planner",width,theme);
   const firstDay=page.locator(".weekstrip button").first();
   assert.match(await firstDay.getAttribute("aria-label"),/понедельник/i);
   await press(firstDay);
   assert.equal(await firstDay.getAttribute("aria-pressed"),"true");
   await action("date:today","main");
   await action("plannerCalendar","main");
   await inspect("choose-date",width,theme);
   await page.fill("#planner-date-form [name=date]","2027-01-04");
   await press(page.locator("#planner-date-form .primary"));
   await page.waitForFunction(()=>!document.querySelector("dialog[open]"));
   assert.match(await page.locator(".planner-date-picker").innerText(),/4 января/);
   await action("date:today","main");
   assert.equal(await page.locator(".weekstrip [aria-current=date]").getAttribute("aria-pressed"),"true");
   await action("quickAdd","main");await inspect("quick-add",width,theme);await action("catalog","dialog[open]");await inspect("catalog",width,theme);await action("back","main");await close();
   await action("go:3","nav");await inspect("progress",width,theme);
   await action("sectionGoals","main");await inspect("goal-progress",width,theme);
   const heat=page.locator(".goal-heat-cell:enabled").first();assert(await heat.locator("i").evaluate(i=>i.getBoundingClientRect().width>5&&i.getBoundingClientRect().height>5));const description=await heat.getAttribute("data-day-label");await press(heat);assert.equal(await page.locator(".goal-day-readout").innerText(),description);await action("sectionTime","main");
   await more();await inspect("more",width,theme);
   await action("account","main");await inspect("account",width,theme);await close();
   await action("proHome","main");await inspect("subscription",width,theme);await close();
   await action("go:2","main");await inspect("focus",width,theme);await action("focusSetup","main");await inspect("focus-setup",width,theme);await close();
   await more();await action("go:4","main");await inspect("settings",width,theme);
   await page.locator("#preferences .look").scrollIntoViewIfNeeded();await inspect("appearance",width,theme);
   await action("return","#preferences");await page.waitForFunction(()=>!document.querySelector("#preferences[open]"));
  }
 }
 assert.deepEqual(errors,[]);console.log("PASS "+(safari?"WebKit":"Chromium")+" visual audit: 90 screen/theme/width combinations; no horizontal text or viewport overflow");
}finally{await ctx.close();await browser.close();await new Promise(r=>server.close(r));}
