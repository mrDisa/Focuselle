// Runs the actual PostgreSQL migrations in a disposable WASM PostgreSQL
// instance. Install @electric-sql/pglite outside the project and provide the
// absolute module path via PGLITE_MODULE if not installed alongside it.
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
const {PGlite}=await import(process.env.PGLITE_MODULE||"@electric-sql/pglite");
const db=new PGlite();
const repo=new URL("../account-service/telegram-broker/supabase/migrations/",import.meta.url);
const A="aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", B="bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
const G="33333333-3333-3333-3333-333333333333", T="44444444-4444-4444-4444-444444444444";
const item={id:"test",category:"work",resource:"none",minutes:30,energy:1,name:"Activity"};
const row=(kind,id,value,revision=0)=>({kind,id,payload:value===null?null:JSON.stringify(value),revision});
const plan=(id,title,rev=0)=>row("plan",id,{id,item:{...item,name:title},day:"2026-12-29",startMinute:540},rev);
const goal=(title,rev=0)=>row("goal",G,{id:G,title,period:"day",targetMinutes:60,taskIDs:[]},rev);
const request=async(user,focus=[],day=[],role="authenticated")=>{
  await db.exec("reset role; set role "+role);
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[user||""]);
  const r=await db.query("select public.focuselle_workspace_exchange($1::jsonb,$2::jsonb) as result",[JSON.stringify(focus),JSON.stringify(day)]);
  return r.rows[0].result;
};
try {
  await db.exec(`create role anon; create role authenticated; create schema auth;
  create table auth.users(id uuid primary key);
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  insert into auth.users values ('${A}'),('${B}');`);
  for(const f of ["20261228233000_focuselle_account_sync.sql","20261229100000_focuselle_workspace_sync.sql"])await db.exec(await readFile(new URL(f,repo),"utf8"));
  await assert.rejects(()=>request(A,[],[],"anon"));
  await assert.rejects(()=>request(null));
  await db.exec("reset role;set role authenticated");
  await assert.rejects(()=>db.query("select * from public.focuselle_day_sync_records"));
  await assert.rejects(()=>db.query("select public.focuselle_day_sync_exchange('[]'::jsonb)"));
  assert.equal((await request(A)).day.records.length,0);
  let r=await request(A,[goal("A")],[plan("p1","A"),row("activity",item.id,item)]);
  assert.equal(r.focus.records.length,1);assert.equal(r.day.records.length,2);
  assert.equal((await request(B)).day.records.length,0);
  await request(B,[],[plan("p1","private B")]);
  assert.equal(JSON.parse((await request(A)).day.records.find(x=>x.id==="p1").payload).item.name,"A");
  // response lost; same exact payload replay does not advance revision
  r=await request(A,[goal("A")],[plan("p1","A")]); assert.equal(r.day.records.find(x=>x.id==="p1").revision,1);
  // disjoint edits merge
  r=await request(A,[],[plan("p2","B")]);assert.equal(r.day.records.length,3);
  // change conflict in day rolls back focus change, and inverse
  r=await request(A,[goal("new",1)],[plan("p1","edited",1)]);assert.deepEqual(r.day.conflicts,[]);
  r=await request(A,[row("task",T,{id:T,title:"must not commit",plannedDay:"2026-12-29",estimate:1,isCompleted:false,sortOrder:0,details:""})],[plan("p1","stale",1)]);
  assert.deepEqual(r.day.conflicts,[{kind:"plan",id:"p1"}]);assert.equal(r.focus.records.length,1);
  r=await request(A,[goal("stale",1)],[plan("p3","must not commit")]);assert.equal(r.focus.conflicts.length,1);assert(!r.day.records.some(x=>x.id==="p3"));
  // tombstones survive retries and stale resurrection refused
  r=await request(A,[],[row("plan","p1",null,2)]);
  assert.equal(r.day.records.find(x=>x.id==="p1").payload,null);
  r=await request(A,[],[plan("p1","stale",1)]);assert.equal(r.day.conflicts.length,1);
  // invalid payload/unknown kind fails atomically
  await assert.rejects(()=>request(A,[goal("bad",2)],[row("entry","bad",{id:"bad",item,start:1,end:2,passiveHistory:"private"})]));
  assert.equal(JSON.parse((await request(A)).focus.records[0].payload).title,"new");
  await assert.rejects(()=>request(A,[],[row("habitCheck","test|2026-99-99",null)]));
  await assert.rejects(()=>request(A,[],[row("assignment",item.id,{id:item.id,goalID:"not-uuid"})]));
  await request(A,[],[row("habit",item.id,{id:item.id}),row("habitCheck","test|2026-12-29",{id:"test|2026-12-29",itemID:item.id,day:"2026-12-29"}),row("assignment",item.id,{id:item.id,goalID:G}),row("entry","e",{id:"e",item,start:1767000000,end:1767001800,goalID:G,planID:"p2"}),row("focusLink","f",{id:"f",item,start:1767000000,planID:"p2",finished:true})]);
  // Native v3 adds account-scoped Pro metadata. Older v2 PWA must still pull
  // without unknown kinds and can't mutate or delete hidden configuration.
  await db.exec("reset role;set role authenticated");
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[A]);
  const configs=[row("proGoalPreference",G,{id:G,priority:3,deadlineDay:"2027-01-10"}),row("proTemplate","template1",{id:"template1",name:"Study",items:[{item,startMinute:600,goalID:G}]})];
  const v3=async (changes=[]) => (await db.query("select public.focuselle_workspace_exchange_v3('[]'::jsonb,$1::jsonb) as result",[JSON.stringify(changes)])).rows[0].result;
  assert.equal((await v3(configs)).day.records.filter(r=>r.kind.startsWith("pro")).length,2);
  await assert.rejects(()=>request(A,[],[row("proGoalPreference",G,null,1)]));
  assert(!(await request(A)).day.records.some(r=>r.kind.startsWith("pro")));
  await request(A,[],[plan("v2-ordinary","Still works")]);
  assert.equal((await v3()).day.records.filter(r=>r.kind.startsWith("pro")).length,2);
  await assert.rejects(()=>v3([row("proGoalPreference",G,{id:G,priority:9},1)]));
  await assert.rejects(()=>v3([row("proTemplate","bad",{id:"bad",name:"Bad",items:[{item,siteUsage:["private"]}]})]));
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[B]);
  assert.equal((await v3()).day.records.filter(r=>r.kind.startsWith("pro")).length,0);
  // Old published Mac RPC sees only original kinds.
  await db.exec("reset role;set role authenticated");
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[A]);
  const legacy=(await db.query("select public.focuselle_sync_exchange('[]'::jsonb) as result")).rows[0].result;
  assert(legacy.records.every(r=>["task","subtask","goal","session","visit","goalDay"].includes(r.kind)));
  console.log("PASS PostgreSQL: auth isolation, denied direct access, mixed CAS atomicity, replay, tombstones, validation, v1 compatibility");
} finally {await db.close();}
