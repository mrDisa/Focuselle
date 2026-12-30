import test from "node:test";
import assert from "node:assert/strict";
import {BillingService,billingHandler,yooProvider,webhookHandler} from "../telegram-broker/supabase/functions/_shared/billing-service.mjs";
import {TERMS} from "./subscription-core.mjs";
const account="11111111-1111-4111-8111-111111111111",other="22222222-2222-4222-8222-222222222222",shop="12345";
const origin="https://abcdefghijklmnopqrst.supabase.co",date=Date.UTC(2027,0,31,10);
function fixture({enabled=true}={}){
 let now=date,write=0,read=0,create=0,gets=0;
 const db=new Map(),payments=new Map(),orders=new Map();
 const store={read:async(a,t)=>structuredClone(db.get(a+":"+t)??{revision:0,state:null}),commit:async(a,t,r,s)=>{
 const before=db.get(a+":"+t)?.revision??0;if(r!==before)return{result:"conflict",revision:before};
 write++;db.set(a+":"+t,structuredClone({revision:r+1,state:s}));return{result:"applied",revision:r+1};
 },lookup:async(t,o)=>[...db.values()].find(x=>x.state.orders.some(v=>v.order===o))?.state.account??null,pending:async()=>[...db.values()].filter(x=>x.state.orders.some(o=>["queued","submitted","pending"].includes(o.status))).map(x=>x.state.account),due:async()=>[...db.values()].filter(x=>x.state.renew&&x.state.activeUntil<=now&&!x.state.orders.some(o=>["queued","submitted","pending"].includes(o.status))).map(x=>x.state.account)};
 const provider={shop,returnURL:"https://mrdisa.github.io/Focuselle/payment-return.html",create:async({idempotenceKey,body})=>{
 create++;if(orders.has(idempotenceKey))return structuredClone(payments.get(orders.get(idempotenceKey)));
 const payment={id:"payment-"+idempotenceKey,test:true,recipient:{account_id:shop},metadata:body.metadata,amount:body.amount,status:body.payment_method_id?"succeeded":"pending",paid:!!body.payment_method_id,captured_at:new Date(now).toISOString(),
 payment_method:{id:body.payment_method_id??"saved_method_test",saved:!!body.save_payment_method||!!body.payment_method_id},confirmation:{confirmation_url:"https://yoomoney.ru/test-checkout"}};
 payments.set(payment.id,payment);orders.set(idempotenceKey,payment.id);return structuredClone(payment);
 },get:async(id)=>{gets++;return structuredClone(payments.get(id))}};
 const service=new BillingService({store,provider,test:true,enabled,clock:()=>now});
 const handler=billingHandler({service,origin,publicKey:"anon",send:async(url,opt)=>{
 assert.equal(url,origin+"/auth/v1/user");return Response.json({id:opt.headers.authorization==="Bearer user_b"?other:account});
 }});
 const call=async(body,token="user_a")=>{const r=await handler(new Request(origin+"/functions/v1/pro-billing",{method:"POST",headers:{authorization:"Bearer "+token},body:JSON.stringify(body)}));return{status:r.status,...await r.json()}};
 return {service,call,store,payments,orders,setNow:x=>now=x,counts:()=>({create,gets,write}),markPaid:()=>{
 const p=[...payments.values()][0];p.status="succeeded";p.paid=true;p.payment_method.saved=true;
 }};
}
test("authenticated checkout and saved method, idempotent concurrent checkout",async()=>{
 const f=fixture();assert.equal((await f.call({action:"status"})).active,false);
 assert.equal((await f.call({action:"checkout",consent:true,terms:TERMS,account:other})).status,400);
 const posts=await Promise.all([f.call({action:"checkout",consent:true,terms:TERMS}),f.call({action:"checkout",consent:true,terms:TERMS})]);
 assert.ok(posts.every(v=>v.status===200));assert.equal(f.orders.size,1);
 assert.equal(posts[0].checkoutURL,"https://yoomoney.ru/test-checkout");
 assert.equal(posts[0].test,true);assert.equal(posts[0].active,false);
 assert.equal((await f.call({action:"status"},"user_b")).active,false);
 f.markPaid();
 const status=await f.call({action:"refresh"});assert.equal(status.active,true);assert.equal(status.autoRenew,true);assert.equal(status.account,account);
 assert.equal((await f.call({action:"status"},"user_b")).active,false);
 assert.ok(f.counts().gets>=1);
});
test("renewal at due, cancellation retains already paid interval",async()=>{
 const f=fixture();await f.call({action:"checkout",consent:true,terms:TERMS});f.markPaid();let s=await f.call({action:"refresh"});
 f.setNow(s.expiresAt);
 s=await f.service.renew(account);assert.equal(s.active,true);assert.ok(s.expiresAt>Date.UTC(2027,1,28,10));
 assert.equal(f.orders.size,2);
 const c=await f.call({action:"cancel"});assert.equal(c.autoRenew,false);assert.equal(c.active,true);assert.equal(c.expiresAt,s.expiresAt);
 f.setNow(c.expiresAt);await f.service.renew(account);assert.equal(f.orders.size,2);
});
test("disabled checkout and unauthorized worker action",async()=>{
 const f=fixture({enabled:false});
 assert.equal((await f.call({action:"checkout",consent:true,terms:TERMS})).status,409);
 assert.equal((await f.call({action:"renew"})).status,400);
 assert.equal((await f.call({action:"cancel"})).status,200);
 assert.equal(f.orders.size,0);
});
test("provider strict test/live key separation and validated store",async()=>{
 assert.throws(()=>yooProvider({shop,key:"live_fake_key_____________",test:true,returnURL:"https://example.invalid"}));
 const provider=yooProvider({shop,key:"test_fake_key_____________",test:true,returnURL:"https://example.invalid",send:async()=>Response.json({test:false,recipient:{account_id:shop}})});
 await assert.rejects(()=>provider.get("payment-0000000000"));
});
test("webhook uses API GET instead of trusting forged payment fields",async()=>{
 const f=fixture();await f.call({action:"checkout",consent:true,terms:TERMS});
 const paymentID=[...f.payments.keys()][0];
 const handler=webhookHandler({service:f.service,verifyIngress:async r=>r.headers.get("x-test-ingress")==="yes"});
 const notify=async(event,object,ingress="yes")=>handler(new Request("https://example.invalid/webhook",{method:"POST",headers:{"x-test-ingress":ingress},body:JSON.stringify({type:"notification",event,object})}));
 assert.equal((await notify("payment.succeeded",{id:paymentID,paid:true},"no")).status,403);
 assert.equal((await notify("payment.succeeded",{id:paymentID,paid:true,amount:{value:"249.00",currency:"RUB"}})).status,200);
 assert.equal((await f.call({action:"status"})).active,false);
 f.markPaid();
 assert.equal((await notify("payment.succeeded",{id:paymentID})).status,200);
 assert.equal((await f.call({action:"status"})).active,true);
 const writes=f.counts().write;
 await notify("payment.succeeded",{id:paymentID});assert.equal(f.counts().write,writes);
 f.payments.get(paymentID).refunded_amount={value:"249.00",currency:"RUB"};
 assert.equal((await notify("refund.succeeded",{payment_id:paymentID})).status,200);
 assert.equal((await f.call({action:"status"})).active,false);
});
test("worker recovers closed app, renews due, never charges after missed day",async()=>{
 const f=fixture();await f.call({action:"checkout",consent:true,terms:TERMS});f.markPaid();
 const r=await f.service.runWorker();assert.equal(r.reconciled,1);let state=await f.call({action:"status"});assert.equal(state.active,true);
 f.setNow(state.expiresAt);await f.service.runWorker();state=await f.call({action:"status"});assert.equal(f.orders.size,2);
 f.setNow(state.expiresAt+86400001);await f.service.runWorker();state=await f.call({action:"status"});
 assert.equal(state.autoRenew,false);assert.equal(f.orders.size,2);
});
