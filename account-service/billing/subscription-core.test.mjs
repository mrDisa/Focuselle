import test from "node:test";
import assert from "node:assert/strict";
import {empty,startCheckout,queueRenewal,claim,providerRequest,reconcile,cancelRenewal,customerStatus,plusMonth,TERMS} from "./subscription-core.mjs";
const account="11111111-1111-4111-8111-111111111111",other="22222222-2222-4222-8222-222222222222";
const first="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",second="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",third="cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const t=Date.UTC(2027,0,31,10),shop="12345",testMode=true;
const pay=(order,when,{status="succeeded",method="bank_method_123",refund="0.00",...extra}={})=>({...{id:"payment-"+order,recipient:{account_id:shop},test:testMode,metadata:{product:"focuselle_pro_monthly",order},amount:{value:"249.00",currency:"RUB"},status,paid:status==="succeeded",captured_at:new Date(when).toISOString(),payment_method:{id:method,saved:true},refunded_amount:{value:refund,currency:"RUB"}},...extra});
const settle=(s,order,payment,now)=>reconcile(s,{order,payment,shop,test:testMode,now});
const start=(s,order,now,auto=true)=>claim(startCheckout(s,{account,order,now,consent:auto?{accepted:true,terms:TERMS,at:now}:null}),{order,now});
const full=()=>settle(start(empty(account),first,t),first,pay(first,t),t);
const returnURL="https://mrdisa.github.io/Focuselle/payment-return.html";
test("calendar dates, leap year and anchor",()=>{
 assert.equal(plusMonth(t),Date.UTC(2027,1,28,10));
 assert.equal(plusMonth(plusMonth(t),31),Date.UTC(2027,2,31,10));
 assert.equal(plusMonth(Date.UTC(2028,0,31)),Date.UTC(2028,1,29));
});
test("checkout explicit and account-bound",()=>{
 assert.throws(()=>startCheckout(empty(account),{account:other,order:first,now:t,consent:null}));
 assert.throws(()=>startCheckout(empty(account),{account,order:first,now:t,consent:{accepted:true}}));
 const a=start(empty(account),first,t);
 assert.equal(providerRequest(a,{order:first,now:t,returnURL}).body.save_payment_method,true);
 assert.equal(providerRequest(start(empty(account),first,t,false),{order:first,now:t,returnURL}).body.save_payment_method,false);
 assert.throws(()=>providerRequest(a,{order:first,now:t,returnURL:"https://evil.invalid"}));
 assert.throws(()=>providerRequest(a,{order:first,now:t+23*3600000,returnURL}));
 assert.equal(customerStatus(a,{account,now:t}).active,false);
});
test("paid purchase activates and duplicate does not extend",()=>{
 const a=full(),b=settle(a,first,pay(first,t),t+1000);
 assert.equal(a.activeUntil,Date.UTC(2027,1,28,10));assert.equal(b.activeUntil,a.activeUntil);
 assert.equal(customerStatus(a,{account,now:t}).autoRenew,true);
 assert.throws(()=>customerStatus(a,{account:other,now:t}));
 assert.throws(()=>startCheckout(a,{account,order:second,now:t,consent:null}));
});
test("manual paid access without saved consent",()=>{
 const a=settle(start(empty(account),first,t,false),first,pay(first,t),t);
 assert.equal(customerStatus(a,{account,now:t}).active,true);assert.equal(a.renew,false);
 assert.throws(()=>queueRenewal(a,{order:second,now:a.activeUntil}));
});
test("one renewal after due, saved method and same idempotence",()=>{
 const a=full(),due=a.activeUntil;
 assert.throws(()=>queueRenewal(a,{order:second,now:due-1}));
 const b=claim(queueRenewal(a,{order:second,now:due}),{order:second,now:due});
 assert.throws(()=>queueRenewal(b,{order:third,now:due}));
 const req=providerRequest(b,{order:second,now:due,returnURL});
 assert.equal(req.body.payment_method_id,"bank_method_123");assert.equal(req.body.save_payment_method,undefined);
 assert.equal(req.body.confirmation,undefined);assert.equal(req.idempotenceKey,second);
 assert.equal(settle(b,second,pay(second,due),due).activeUntil,Date.UTC(2027,2,31,10));
});
test("cancel prevents queued debit and leaves paid time",()=>{
 const a=full(),due=a.activeUntil;
 const canceled=cancelRenewal(queueRenewal(a,{order:second,now:due}),{account,now:due});
 assert.throws(()=>claim(canceled,{order:second,now:due}));
 assert.throws(()=>queueRenewal(canceled,{order:third,now:due}));
 assert.equal(canceled.activeUntil,due);
 const early=cancelRenewal(a,{account,now:t+1});
 assert.equal(customerStatus(early,{account,now:t+1}).active,true);assert.equal(early.method,null);
});
test("cancel during first payment and already submitted renewal",()=>{
 const a=settle(cancelRenewal(start(empty(account),first,t),{account,now:t}),first,pay(first,t),t);
 assert.equal(a.renew,false);assert.ok(a.activeUntil);
 const b=full(),due=b.activeUntil;
 const c=claim(queueRenewal(b,{order:second,now:due}),{order:second,now:due});
 const d=settle(cancelRenewal(c,{account,now:due}),second,pay(second,due),due);
 assert.ok(d.activeUntil>due);assert.equal(d.renew,false);
});
test("failed renewal stops charging",()=>{
 const a=full(),due=a.activeUntil;
 const b=claim(queueRenewal(a,{order:second,now:due}),{order:second,now:due});
 const c=settle(b,second,pay(second,due,{status:"canceled"}),due);
 assert.equal(c.activeUntil,due);assert.equal(c.renew,false);
});
test("refund old period preserves newer; stale event cannot regrant",()=>{
 const a=full(),due=a.activeUntil;
 const b=settle(claim(queueRenewal(a,{order:second,now:due}),{order:second,now:due}),second,pay(second,due),due);
 const c=settle(b,first,pay(first,t,{refund:"249.00"}),due);
 assert.equal(c.activeUntil,b.activeUntil);assert.equal(c.renew,false);
 const d=settle(c,second,pay(second,due,{refund:"249.00"}),due);
 assert.equal(d.activeUntil,null);assert.equal(settle(d,second,pay(second,due),due).activeUntil,null);
});
test("wrong payment, test flag, merchant, amount, order, capture and method denied",()=>{
 const a=start(empty(account),first,t);
 for(const p of [pay(first,t,{test:false}),pay(first,t,{recipient:{account_id:"999"}}),pay(first,t,{amount:{value:"1.00",currency:"RUB"}}),pay(first,t,{metadata:{order:second,product:"focuselle_pro_monthly"}}),pay(first,t,{paid:false}),pay(first,t,{captured_at:"bad"})])assert.throws(()=>settle(a,first,p,t));
 const b=full(),due=b.activeUntil;
 const c=claim(queueRenewal(b,{order:second,now:due}),{order:second,now:due});
 assert.throws(()=>settle(c,second,pay(second,due,{method:"wrong_method_123"}),due));
});
test("late renewal crossing month boundary starts one month from capture",()=>{
 const a=full(),due=a.activeUntil,captured=Date.UTC(2027,2,1,1);
 const b=claim(queueRenewal(a,{order:second,now:due}),{order:second,now:due});
 assert.equal(settle(b,second,pay(second,captured),captured).activeUntil,Date.UTC(2027,3,1,1));
});
test("duplicate old refund does not cancel later explicit consent",()=>{
 const a=full(),due=a.activeUntil;
 const b=settle(a,first,pay(first,t,{refund:"249.00"}),due);
 const c=settle(start(b,second,due),second,pay(second,due),due);
 const d=settle(c,first,pay(first,t,{refund:"249.00"}),due);
 assert.equal(d.renew,true);assert.equal(d.activeUntil,c.activeUntil);
});
