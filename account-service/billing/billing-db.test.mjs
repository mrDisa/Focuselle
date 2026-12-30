import {PGlite} from "../../.build/billing-db-test/node_modules/@electric-sql/pglite/dist/index.js";
import {readFile} from "node:fs/promises";
import assert from "node:assert/strict";
import {empty,startCheckout,claim,reconcile,cancelRenewal,queueRenewal,TERMS} from "./subscription-core.mjs";
const db=new PGlite();
const a="11111111-1111-4111-8111-111111111111",b="22222222-2222-4222-8222-222222222222",o="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",o2="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const t=Date.UTC(2026,11,30,15),shop="12345";
const pay=(order,when,{test,refund="0.00",id="payment-"+order}={})=>({id,recipient:{account_id:shop},test,metadata:{product:"focuselle_pro_monthly",order},amount:{value:"249.00",currency:"RUB"},status:"succeeded",paid:true,captured_at:new Date(when).toISOString(),payment_method:{id:"bank_method_123",saved:true},refunded_amount:{value:refund,currency:"RUB"}});
const begin=(account,order,now)=>claim(startCheckout(empty(account),{account,order,now,consent:{accepted:true,terms:TERMS,at:now}}),{order,now});
const settle=(s,order,when,test,refund="0.00",id)=>reconcile(s,{order,payment:pay(order,when,{test,refund,id}),shop,test,now:when});
const commit=async(account,test,rev,s)=>(await db.query("select public.focuselle_billing_commit($1,$2,$3,$4::jsonb) as result",[account,test,rev,JSON.stringify(s)])).rows[0].result;
const read=async(account,test)=>(await db.query("select public.focuselle_billing_read($1,$2) result",[account,test])).rows[0].result;
const getent=async account=>(await db.query("select action,starts_at,expires_at,revision from public.focuselle_pro_entitlements where account_id=$1",[account])).rows[0];
async function role(name,fn){await db.exec("set role "+name);try{return await fn()}finally{await db.exec("reset role")}}
try {
 await db.exec("create schema auth;create table auth.users(id uuid primary key); create role anon;create role authenticated;create role service_role;create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;");
 await db.query("insert into auth.users values($1),($2)",[a,b]);
 for(const file of ["20261229110000_focuselle_pro.sql","20261230161000_focuselle_billing.sql"])await db.exec(await readFile(new URL("../telegram-broker/supabase/migrations/"+file,import.meta.url),"utf8"));
 for(const r of ["anon","authenticated"]){
  await role(r,async()=>{await assert.rejects(()=>read(a,false));await assert.rejects(()=>commit(a,false,0,empty(a)));await assert.rejects(()=>db.query("select * from public.focuselle_billing_accounts"))});
 }
 await role("service_role",async()=>assert.rejects(()=>db.query("select * from public.focuselle_billing_accounts")));
 console.log("PASS RLS and RPC roles");
 const start=begin(a,o,t);
 assert.equal((await role("service_role",()=>commit(a,true,0,start))).result,"applied");
 const sandbox=settle(start,o,t,true);
 await role("service_role",()=>commit(a,true,1,sandbox));
 assert.equal(await getent(a),undefined);
 console.log("PASS sandbox cannot grant entitlement");
 const source=begin(a,o,t);
 assert.equal((await role("service_role",()=>commit(a,false,0,source))).result,"applied");
 assert.equal((await role("service_role",()=>commit(a,false,0,source))).result,"conflict");
 assert.equal(await getent(a),undefined);
 const paid=settle(source,o,t,false);
 assert.equal((await role("service_role",()=>commit(a,false,1,paid))).result,"applied");
 let ent=await getent(a);assert.equal(ent.action,"grant");assert.equal(Number(ent.expires_at),paid.activeUntil/1000);
 assert.equal(await getent(b),undefined);
 console.log("PASS paid Pro account projection and CAS");
 await assert.rejects(()=>role("service_role",()=>commit(b,false,0,begin(b,o,t))));
 assert.equal((await role("service_role",()=>read(b,false))).revision,0);
 const b2=begin(b,o2,t);
 await role("service_role",()=>commit(b,false,0,b2));
 const stolen=settle(b2,o2,t,false,"0.00","payment-"+o);
 await assert.rejects(()=>role("service_role",()=>commit(b,false,1,stolen)));
 assert.equal((await role("service_role",()=>read(b,false))).revision,1);
 assert.equal(await getent(b),undefined);
 console.log("PASS globally unique order/payment, cross-account rollback");
 const cancel=cancelRenewal(paid,{account:a,now:t+100});
 await role("service_role",()=>commit(a,false,2,cancel));
 assert.equal(Number((await getent(a)).expires_at),paid.activeUntil/1000);
 assert.equal((await role("service_role",()=>read(a,false))).state.renew,false);
 console.log("PASS cancellation preserves paid period");
 const revoked=settle(cancel,o,t,false,"249.00");
 await role("service_role",()=>commit(a,false,3,revoked));
 assert.equal((await getent(a)).action,"revoke");
 assert.equal((await role("service_role",()=>commit(a,false,3,paid))).result,"conflict");
 await assert.rejects(()=>role("service_role",()=>commit(a,false,4,paid)));
 assert.equal((await getent(a)).action,"revoke");
 console.log("PASS refund revocation; stale/modified history cannot regrant");
 await role("authenticated",async()=>{
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[a]);
  const v=(await db.query("select public.focuselle_pro_entitlement() x")).rows[0].x;assert.equal(v.status,"revoked");
 });
 console.log("PASS authenticated self entitlement read");
}finally{await db.close()}
