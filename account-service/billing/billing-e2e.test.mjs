import {PGlite} from "../../.build/billing-db-test/node_modules/@electric-sql/pglite/dist/index.js";
import {readFile} from "node:fs/promises";
import assert from "node:assert/strict";
import {BillingService,billingHandler,webhookHandler} from "../telegram-broker/supabase/functions/_shared/billing-service.mjs";
import {TERMS} from "./subscription-core.mjs";
const db=new PGlite(),a="aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa",b="bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb",shop="12345";
const origin="https://abcdefghijklmnopqrst.supabase.co",actual=Date.now();
let now=actual,postCount=0,failOnce=false;
const payments=new Map(),idempotence=new Map();
const provider={shop,returnURL:"https://mrdisa.github.io/Focuselle/payment-return.html",create:async({idempotenceKey,body})=>{
 postCount++;
 if(idempotence.has(idempotenceKey))return structuredClone(payments.get(idempotence.get(idempotenceKey)));
 const payment={id:"pay-"+idempotenceKey,test:false,recipient:{account_id:shop},metadata:body.metadata,amount:body.amount,status:body.payment_method_id?"succeeded":"pending",paid:!!body.payment_method_id,captured_at:new Date(now).toISOString(),
 payment_method:{id:body.payment_method_id??"fake_bank_method",saved:!!body.save_payment_method||!!body.payment_method_id},confirmation:{confirmation_url:"https://yoomoney.ru/local-test-not-a-real-payment"}};
 payments.set(payment.id,payment);idempotence.set(idempotenceKey,payment.id);
 if(failOnce){failOnce=false;throw Error("simulated lost response")}
 return structuredClone(payment);
},get:async id=>structuredClone(payments.get(id))};
async function scalar(q,p=[]){return (await db.query(q,p)).rows[0]?.out}
const store={read:(account,test)=>scalar("select public.focuselle_billing_read($1,$2) out",[account,test]),
 commit:(account,test,rev,s)=>scalar("select public.focuselle_billing_commit($1,$2,$3,$4::jsonb) out",[account,test,rev,JSON.stringify(s)]),
 lookup:(t,o)=>scalar("select public.focuselle_billing_lookup($1,$2) out",[t,o]),
 pending:async(t,l)=>(await db.query("select public.focuselle_billing_pending($1,$2) out",[t,l])).rows.map(r=>r.out),
 due:async(t,l)=>(await db.query("select public.focuselle_billing_due($1,$2) out",[t,l])).rows.map(r=>r.out)};
const service=new BillingService({store,provider,test:false,enabled:true,clock:()=>now});
const handler=billingHandler({service,origin,publicKey:"fake_anon_key",send:async(url,opt)=>{
 assert.equal(url,origin+"/auth/v1/user");
 if(!["Bearer user_a","Bearer user_b"].includes(opt.headers.authorization))return new Response("",{status:401});
 return Response.json({id:opt.headers.authorization==="Bearer user_a"?a:b});
}});
const call=async(body,token="user_a")=>{
 const resp=await handler(new Request(origin+"/functions/v1/pro-billing",{method:"POST",headers:{authorization:"Bearer "+token},body:JSON.stringify(body)}));
 return{status:resp.status,...await resp.json()};
};
const webhook=webhookHandler({service,verifyIngress:async r=>r.headers.get("x-test-ingress")==="local"});
const notify=async(event,object)=>webhook(new Request(origin+"/test-webhook",{method:"POST",headers:{"x-test-ingress":"local"},body:JSON.stringify({type:"notification",event,object})}));
async function entitlement(account){
 await db.query("select set_config('request.jwt.claim.sub',$1,false)",[account]);
 await db.exec("set role authenticated");try{return await scalar("select public.focuselle_pro_entitlement() out")}finally{await db.exec("reset role")}
}
function confirm(payment){payment.status="succeeded";payment.paid=true;payment.payment_method.saved=true}
try{
 await db.exec("create schema auth;create table auth.users(id uuid primary key); create role anon;create role authenticated;create role service_role;create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;");
 await db.query("insert into auth.users values($1),($2)",[a,b]);
 for(const file of ["20261229110000_focuselle_pro.sql","20261230161000_focuselle_billing.sql"])await db.exec(await readFile(new URL("../telegram-broker/supabase/migrations/"+file,import.meta.url),"utf8"));
 assert.equal((await call({action:"status"},"wrong")).status,401);
 assert.equal((await entitlement(a)).status,"free");
 assert.equal((await entitlement(b)).status,"free");
 failOnce=true;
 assert.equal((await call({action:"checkout",consent:true,terms:TERMS})).status,503);
 assert.equal(payments.size,1);assert.equal((await entitlement(a)).status,"free");
 const recovered=await call({action:"refresh"});assert.equal(recovered.status,200);assert.equal(recovered.pending,true);
 assert.equal(payments.size,1);assert.equal(postCount,2);
 const first=[...payments.values()][0];
 await notify("payment.succeeded",{id:first.id,paid:true,amount:{value:"249.00",currency:"RUB"}});
 assert.equal((await entitlement(a)).status,"free");
 confirm(first);
 await notify("payment.succeeded",{id:first.id});
 assert.equal((await entitlement(a)).status,"active");assert.equal((await entitlement(b)).status,"free");
 const status=await call({action:"status"});assert.equal(status.autoRenew,true);assert.equal(status.active,true);
 const cancel=await call({action:"cancel"});assert.equal(cancel.autoRenew,false);assert.equal(cancel.expiresAt,status.expiresAt);
 assert.equal((await entitlement(a)).status,"active");
 console.log("PASS full flow: lost response, same payment, auth, untrusted notification, DB grant and cancel");
 // Second account buys in the past. The actual database clock makes this due.
 now=actual-35*86400000;
 await call({action:"checkout",consent:true,terms:TERMS},"user_b");
 const second=[...payments.values()][1];confirm(second);
 await notify("payment.succeeded",{id:second.id});
 const expired=await call({action:"status"},"user_b");
 assert.equal((await entitlement(b)).status,"expired");
 now=expired.expiresAt;
 const jobs=await service.runWorker();assert.equal(jobs.renewed,1);
 assert.equal(payments.size,3);
 assert.equal((await entitlement(b)).status,"active");assert.equal((await entitlement(a)).status,"active");
 const renewal=[...payments.values()][2];renewal.refunded_amount={value:"249.00",currency:"RUB"};
 await notify("refund.succeeded",{payment_id:renewal.id});
 assert.equal((await entitlement(b)).status,"expired");
 assert.equal((await entitlement(a)).status,"active");
 await notify("payment.succeeded",{id:renewal.id});assert.equal((await entitlement(b)).status,"expired");
 console.log("PASS full flow: closed app renewal via PostgreSQL due query, refund isolation, stale replay");
}finally{await db.close()}
