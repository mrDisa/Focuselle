// Account data is a cache of versioned server records; guest data is never
// implicitly uploaded. No active timer, credentials, device settings or usage
// tracking enter the sync protocol.
export const project = "https://urxgyuoqgahxltovpeqv.supabase.co";
export const publishable = "sb_publishable_a3GhhkStv9Ch0b9wYRmh1w_qgS7KjSN";
export const callback = "https://mrdisa.github.io/Focuselle/mobile/";
const provider = "custom:telegram-bot";
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const key = (r) => r.kind + "\0" + r.id;
const timeZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
const dateKey = (value) => {
  const d = new Date(value);
  if (!Number.isFinite(d.getTime())) throw Error("Invalid date");
  return [d.getFullYear(), String(d.getMonth()+1).padStart(2,"0"), String(d.getDate()).padStart(2,"0")].join("-");
};
const localDate = (value) => new Date(value + "T12:00:00").toDateString();
const seconds = (n) => n / 1000;
const copy = (v) => structuredClone(v);
const normalized = (v) => {
  if (Array.isArray(v)) return v.map(normalized);
  if (v && typeof v === "object") return Object.fromEntries(Object.keys(v).sort().filter(k => v[k] !== undefined).map(k => [k, normalized(v[k])]));
  return v;
};
export const payload = (v) => JSON.stringify(normalized(v));
const equal = (a,b) => a === b || (a != null && b != null && payload(JSON.parse(a)) === payload(JSON.parse(b)));
function row(kind,id,value) { return {kind,id,payload:payload(value),revision:0}; }
export const dayKinds = new Set(["activity","plan","entry","habit","habitCheck","assignment","favorite","hidden","focusLink","proGoalPreference","proTemplate"]);
export const focusKinds = new Set(["task","subtask","goal","session","visit","goalDay"]);
export function rows(records, kinds, remote=false) {
  if (!Array.isArray(records) || records.length > 10000) throw Error("Invalid sync records");
  const m = new Map();
  for (const r of records) {
    if (!r || !kinds.has(r.kind) || typeof r.id !== "string" || !r.id || r.id.length > 160 || !Number.isInteger(r.revision) || r.revision < (remote?1:0) || r.revision > 2000000000 || (r.payload !== null && (typeof r.payload !== "string" || new TextEncoder().encode(r.payload).length > 100000)) || m.has(key(r))) throw Error("Invalid sync record");
    if (r.payload !== null) JSON.parse(r.payload);
    m.set(key(r),r);
  }
  return m;
}
export function mutations(local,base) {
  return [...new Set([...local.keys(),...base.keys()])].sort().flatMap(k => {
    const l=local.get(k), b=base.get(k), p=l?.payload??null;
    if (equal(p,b?.payload??null)) return [];
    return [{kind:(l||b).kind,id:(l||b).id,payload:p,revision:b?.revision??0}];
  });
}
// CAS conflicts stop the batch; independent edits survive explicit resolution.
// Refuse incomplete / older remote snapshots rather than interpreting them as deletions.
export function reconcile(sent,current,base,answer,changes,kinds) {
  const remote=rows(answer?.records,kinds,true);
  if (!Array.isArray(answer.conflicts)) throw Error("Invalid conflicts");
  const changed=new Set(changes.map(key)), conflicts=new Set();
  for(const c of answer.conflicts) {
    if (!changed.has(key(c))) throw Error("Invalid conflict");
    conflicts.add(key(c));
  }
  for(const [k,b] of base) {
    const r=remote.get(k);
    if(!r || r.revision<b.revision || (r.revision===b.revision && !equal(r.payload,b.payload))) throw Error("Stale server snapshot");
  }
  const desired=new Map(current);
  for(const k of new Set([...sent.keys(),...current.keys(),...remote.keys()])) {
    const s=sent.get(k)?.payload??null,c=current.get(k)?.payload??null,r=remote.get(k)?.payload??null;
    if(!equal(s,c) && !equal(s,r) && !equal(c,r)) conflicts.add(k);
    if(equal(s,c)) {
      if(r===null) desired.delete(k); else desired.set(k,remote.get(k));
    }
  }
  return {remote,desired,conflicts};
}
export function resolve(current,base,remote,conflicts,keepLocal) {
  const result=new Map(current);
  for(const k of new Set([...current.keys(),...base.keys(),...remote.keys()])) {
    if(conflicts.has(k)?keepLocal:!equal(current.get(k)?.payload??null,base.get(k)?.payload??null)) continue;
    const r=remote.get(k);
    if(r?.payload!=null) result.set(k,r); else result.delete(k);
  }
  return result;
}
function pastime(i) {
  if(!i?.id || !i.category || !i.resource || !Number.isInteger(i.minutes) || !Number.isInteger(i.energy)) throw Error("Invalid activity");
  return {id:i.id,category:i.category,minutes:i.minutes,energy:i.energy,resource:i.resource,name:typeof i.name==="string"?i.name:undefined,detail:typeof i.detail==="string"?i.detail:undefined};
}
function dateSeconds(p) {
  return p.completedAt ?? seconds(new Date(dateKey(p.date)+"T12:00:00").getTime());
}
function stampIDs(state) {
  for(const entry of state.history) {
    if(!entry.id) entry.id=crypto.randomUUID();
  }
  for(const p of state.plans) {
    if(p.done && !p.completedAt) p.completedAt=dateSeconds(p);
    if(!p.done) delete p.completedAt;
  }
  for(const g of state.goals) if(!g.cloudID) g.cloudID=crypto.randomUUID();
}
export function snapshots(state, catalogItems=[]) {
  stampIDs(state);
  const d=[], f=[];
  const knownFocus=rows(state.cloud?.focusRecords||[],focusKinds);
  const definitions=new Map([...catalogItems,...state.own].map(i=>[i.id,i]));
  const previousAssignments=new Map((state.cloud?.assignments||[]).map(a=>[a.id,a.goalID]));
  const assignments=new Map(previousAssignments);
  for(const g of state.goals) {
    if(!g.cloudID) continue;
    if(!g.cloudSynthetic) assignments.set(g.item.id,g.cloudID);
  }
  // Keep orphaned assignments (the goal may have been deleted on the other
  // device while offline). Never infer a deletion from a missing projection.
  for(const [id,goalID] of assignments) d.push(row("assignment",id,{id,goalID}));
  for(const p of state.proGoalPreferences||[]) d.push(row("proGoalPreference",p.id,{id:p.id,priority:p.priority,deadlineDay:p.deadlineDay||undefined}));
  for(const t of state.proTemplates||[]) d.push(row("proTemplate",t.id,t));
  for(const i of state.own) d.push(row("activity",i.id,pastime(i)));
  for(const p of state.plans) d.push(row("plan",p.id,{id:p.id,item:pastime(p.item),day:dateKey(p.date),startMinute:p.time ? Number(p.time.slice(0,2))*60+Number(p.time.slice(3,5)):undefined,completedAt:p.done?dateSeconds(p):undefined}));
  const activeHabits=new Set(state.habits.map(h=>h.item.id));
  for(const check of state.cloud?.orphanChecks||[]) if(!activeHabits.has(check.itemID)) d.push(row("habitCheck",check.id,check));
  for(const h of state.habits) {
    d.push(row("habit",h.item.id,{id:h.item.id}));
    for(const c of h.checks) {
      const day=dateKey(c),id=h.item.id+"|"+day;
      d.push(row("habitCheck",id,{id,itemID:h.item.id,day}));
    }
  }
  for(const kind of ["favorite","hidden"]) for(const id of new Set(state[kind==="favorite"?"favorites":"hidden"])) d.push(row(kind,id,{id}));
  // Preserve native tasks/subtasks and historic goal plans not editable in PWA.
  for(const r of knownFocus.values()) if(r.payload!==null && ["task","subtask","goalDay","visit"].includes(r.kind)) f.push(r);
  const today=dateKey(Date.now());
  if(!f.some(r=>r.kind==="visit" && r.id===today)) f.push(row("visit",today,today));
  for(const g of state.goals) {
    const old=knownFocus.get("goal\0"+g.cloudID);
    const original=old?.payload?JSON.parse(old.payload):null;
    f.push(row("goal",g.cloudID,{id:g.cloudID,title:original?.title||g.item.name||g.cloudTitle||g.item.id,period:original?.period||"day",targetMinutes:Number(g.target),taskIDs:original?.taskIDs||[]}));
  }
  for(const link of state.cloud?.orphanLinks||[]) d.push(row("focusLink",link.id,link));
  for(const e of state.history) {
    const original=e.cloudPayload;
    if(e.focus) {
      // Read-only original native records round-trip precisely. PWA-created
      // segments have one stable session ID each and never duplicate an activity.
      if(e.activity && e.item?.category) d.push(row("focusLink",e.id,{id:e.id,item:pastime(e.item),start:seconds(e.start),planID:e.planID||undefined,groupID:e.sessionID||undefined,finished:Boolean(e.finished)}));
      if(original) {f.push({kind:"session",id:e.id,payload:original,revision:0});continue;}
      const goalID=assignments.get(e.item?.id);
      f.push(row("session",e.id,{id:e.id,startedAt:seconds(e.start),endedAt:seconds(e.start+e.elapsed),focusSeconds:seconds(e.elapsed),status:e.complete?"completed":"interrupted",localDay:dateKey(e.start),timeZoneID:timeZone(),taskTitle:e.item?.name||undefined,goalID,goalTitle:state.goals.find(g=>g.cloudID===goalID)?.item?.name||undefined}));
    } else if(original) {
      d.push({kind:"entry",id:e.id,payload:original,revision:0});
    } else {
      d.push(row("entry",e.id,{id:e.id,item:pastime(e.item),start:seconds(e.start),end:seconds(e.start+e.elapsed),planID:e.planID||undefined,goalID:assignments.get(e.item.id),loggedMinutes:e.manual?Math.round(e.elapsed/60000):undefined}));
    }
  }
  return {day:rows(d,dayKinds),focus:rows(f,focusKinds)};
}
export function applySnapshots(state,dayRows,focusRows,catalogItems=[]) {
  const next=copy(state);
  const live=m=>[...m.values()].filter(r=>r.payload!==null).map(r=>[r,JSON.parse(r.payload)]);
  const d=live(dayRows), f=live(focusRows);
  const byKind=k=>d.filter(([r])=>r.kind===k).map(([,v])=>v);
  next.proGoalPreferences=byKind("proGoalPreference");
  next.proTemplates=byKind("proTemplate");
  next.own=byKind("activity");
  const definitions=new Map([...catalogItems,...next.own].map(i=>[i.id,i]));
  next.plans=byKind("plan").map(p=>({id:p.id,item:p.item,date:localDate(p.day),time:p.startMinute==null?"":String(Math.floor(p.startMinute/60)).padStart(2,"0")+":"+String(p.startMinute%60).padStart(2,"0"),done:p.completedAt!=null,completedAt:p.completedAt}));
  next.favorites=byKind("favorite").map(v=>v.id); next.hidden=byKind("hidden").map(v=>v.id);
  next.habits=byKind("habit").flatMap(v=>{
    const item=definitions.get(v.id)||state.habits.find(h=>h.item.id===v.id)?.item||
      next.plans.find(p=>p.item.id===v.id)?.item||{id:v.id,name:v.id,category:"work",resource:"none",energy:1,minutes:1};
    return [{item,checks:byKind("habitCheck").filter(c=>c.itemID===v.id).map(c=>localDate(c.day))}];
  });
  const liveHabits=new Set(next.habits.map(h=>h.item.id));
  next.cloud.orphanChecks=byKind("habitCheck").filter(c=>!liveHabits.has(c.itemID));
  next.cloud.assignments=byKind("assignment");
  const assignments=next.cloud.assignments;
  next.goals=f.filter(([r])=>r.kind==="goal").map(([,g])=>{
    const links=assignments.filter(a=>a.goalID===g.id).map(a=>a.id);
    const linked=links.length===1?(links[0]==="focusTitle"?{id:"focusTitle"}:definitions.get(links[0])):null;
    const synthetic={id:"cloud-goal-"+g.id,name:g.title,category:"work",resource:"none",energy:1,minutes:Math.min(1440,g.targetMinutes)};
    return {item:linked?{...linked,name:g.title}:synthetic,target:g.targetMinutes,cloudID:g.id,cloudTitle:g.title,cloudSynthetic:!linked,cloudPeriod:g.period,cloudLinks:links};
  });
  const entries=d.filter(([r])=>r.kind==="entry").map(([r,e])=>({id:e.id,item:e.item,start:e.start*1000,elapsed:e.loggedMinutes==null?Math.max(0,(e.end-e.start)*1000):e.loggedMinutes*60000,manual:e.loggedMinutes!=null,planID:e.planID,goalID:e.goalID,cloudPayload:r.payload}));
  const focusLinks=new Map(byKind("focusLink").map(l=>[l.id,l]));
  const sessions=f.filter(([r])=>r.kind==="session").map(([r,s])=>{
    const link=focusLinks.get(s.id);
    const goal=next.goals.find(g=>g.cloudID===s.goalID);
    const prior=state.history.find(h=>h.id===s.id);
    const item=link?.item||prior?.item||goal?.item||{id:"focusTitle",name:s.taskTitle||s.goalTitle};
    return {id:s.id,item,start:s.startedAt*1000,cloudDay:localDate(s.localDay),elapsed:s.focusSeconds*1000,focus:true,complete:s.status==="completed",finished:link?.finished??(s.status==="completed"),goalID:s.goalID,cloudPayload:r.payload,activity:!!link||prior?.activity,planID:link?.planID||prior?.planID,sessionID:link?.groupID||prior?.sessionID};
  });
  next.history=[...entries,...sessions].sort((a,b)=>a.start-b.start||a.id.localeCompare(b.id));
  for(const p of next.plans) {
    const recorded=next.history.filter(h=>h.planID===p.id).reduce((n,h)=>n+h.elapsed,0);
    if(recorded) p.actual=Math.floor(recorded/60000);
  }
  next.cloud.focusRecords=[...focusRows.values()].filter(r=>r.payload!==null);
  next.cloud.orphanLinks=[...focusLinks.values()].filter(l=>!next.history.some(e=>e.id===l.id));
  return next;
}
const tokenKey="focuselle:auth:v2", attemptKey="focuselle:pkce:v2";
function token(v) { return typeof v==="string"&&v.length>0&&v.length<=32768&&/^[!-~]+$/.test(v); }
function session(v,expected) {
  if(!token(v?.access_token)||!token(v?.refresh_token)||v?.token_type?.toLowerCase()!=="bearer"||!uuid.test(v?.user?.id||"")||(expected && expected!==v.user.id.toLowerCase())) throw Error("Invalid session");
  const expiry=Number(v.expires_at||Date.now()/1000+Number(v.expires_in));
  if(!Number.isFinite(expiry)) throw Error("Invalid expiry");
  const registration=Date.parse(v.user.created_at);
  const provider=String(v.user.app_metadata?.provider||"").slice(0,80);
  return {id:v.user.id.toLowerCase(),token:v.access_token,refresh:v.refresh_token,expires:expiry,provider,registeredAt:Number.isFinite(registration)?registration:null,name:String(v.user.user_metadata?.full_name||v.user.user_metadata?.name||v.user.user_metadata?.preferred_username||v.user.email||"Focuselle").slice(0,150)};
}
async function request(path,body,bearer) {
  const res=await fetch(project+path,{method:body===undefined?"GET":"POST",headers:{apikey:publishable, ...(bearer?{Authorization:"Bearer "+bearer}:{}),...(body===undefined?{}:{"Content-Type":"application/json"}),Accept:"application/json"},body:body===undefined?undefined:JSON.stringify(body),credentials:"omit",cache:"no-store",redirect:"error",referrerPolicy:"no-referrer",signal:AbortSignal.timeout(20000)});
  if(!res.ok) {const e=Error("Account request failed");e.status=res.status;throw e;}
  const limit=15_000_000, declared=Number(res.headers.get("content-length"));
  if(declared>limit) throw Error("Response too large");
  if(!res.body)return null;
  const reader=res.body.getReader(), chunks=[];let length=0;
  try {
    for(;;){const {done,value}=await reader.read();if(done)break;length+=value.byteLength;if(length>limit){await reader.cancel();throw Error("Response too large");}chunks.push(value);}
  } finally {reader.releaseLock();}
  const bytes=new Uint8Array(length);let at=0;for(const chunk of chunks){bytes.set(chunk,at);at+=chunk.byteLength;}
  const text=new TextDecoder("utf-8",{fatal:true}).decode(bytes);return text?JSON.parse(text):null;
}
export function readSession() {
  try {const v=JSON.parse(sessionStorage.getItem(tokenKey));if(uuid.test(v?.id||"")&&token(v.token)&&token(v.refresh)&&Number.isFinite(v.expires))return v;}catch{}
  return null;
}
export function storeSession(v) {if(v) sessionStorage.setItem(tokenKey,JSON.stringify(v));else sessionStorage.removeItem(tokenKey);}
export async function validSession(v) {
  if(v.expires>Date.now()/1000+60) return v;
  const next=session(await request("/auth/v1/token?grant_type=refresh_token",{refresh_token:v.refresh}),v.id);
  return next;
}
export async function emailLogin(email,password) {return session(await request("/auth/v1/token?grant_type=password",{email,password}));}
export async function telegramLogin() {
  if(location.origin!==new URL(callback).origin||location.pathname!==new URL(callback).pathname)throw Error("Telegram sign-in requires the published HTTPS app");
  const encode=bytes=>btoa(String.fromCharCode(...bytes)).replaceAll("+","-").replaceAll("/","_").replaceAll("=","");
  const verifier=encode(crypto.getRandomValues(new Uint8Array(32)));
  const challenge=encode(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(verifier))));
  sessionStorage.setItem(attemptKey,JSON.stringify({verifier,started:Date.now()}));
  const u=new URL(project+"/auth/v1/authorize");
  u.search=new URLSearchParams({provider,scopes:"profile",redirect_to:callback,code_challenge:challenge,code_challenge_method:"s256"});
  location.assign(u.href);
}
export async function consumeCallback() {
  const u=new URL(location.href), code=u.searchParams.get("code");
  if(!code && !u.searchParams.has("error"))return null;
  const raw=sessionStorage.getItem(attemptKey);
  sessionStorage.removeItem(attemptKey);
  history.replaceState(null,"",u.pathname+u.hash);
  if(!raw||!code||u.searchParams.getAll("code").length!==1) throw Error("Login attempt expired");
  const v=JSON.parse(raw);
  if(!/^[A-Za-z0-9_-]{43}$/.test(v.verifier)||Date.now()-v.started>600000)throw Error("Login attempt expired");
  return session(await request("/auth/v1/token?grant_type=pkce",{auth_code:code,code_verifier:v.verifier}));
}
export async function logout(v) {
  storeSession(null);
  try {await request("/auth/v1/logout?scope=local",{},v.token);}catch{}
}
export async function exchangeWorkspace(v,focus_changes,day_changes) {
  return request("/rest/v1/rpc/focuselle_workspace_exchange_v3",{focus_changes,day_changes},v.token);
}
