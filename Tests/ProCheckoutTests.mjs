import assert from "node:assert/strict";
import {checkout} from "../account-service/telegram-broker/supabase/functions/pro-checkout-test/handler.mjs";
const cfg = {origin:"https://abcdefghijklmnopqrst.supabase.co", publicKey:"fake", shop:"123",key:"test_fixture",returnURL:"https://example.invalid/done"};
const id = crypto.randomUUID(), order = crypto.randomUUID(), payment = crypto.randomUUID();
const p = {id:payment,test:true,amount:{value:"199.00",currency:"RUB"},metadata:{account:id,order,product:"mac_pro_test"},
           status:"pending", confirmation:{confirmation_url:"https://yoomoney.ru/checkout"}};
let createCount = 0;
const handler = checkout(cfg, async (url,opt) => {
  if (url.startsWith(cfg.origin)) return Response.json({id});
  if (opt.method === "POST") {
    createCount++;
    assert.equal(opt.headers["Idempotence-Key"], order);
    const body=JSON.parse(opt.body);
    assert.deepEqual(body.amount,p.amount);
    assert.deepEqual(body.metadata,p.metadata);
    assert.equal(body.save_payment_method,undefined);
  } else assert.equal(url,"https://api.yookassa.ru/v3/payments/"+payment);
  return Response.json(p);
});
const call=(body,token=true)=>handler(new Request("https://example.invalid/",{method:"POST",body:JSON.stringify(body),headers:token?{authorization:"Bearer dummy"}:{}}));
assert.throws(()=>checkout({...cfg,key:"live_fake"}));
assert.equal((await call({order},false)).status,401);
assert.equal((await call({order,amount:1})).status,400);
for(let i=0;i<2;i++) assert.equal((await (await call({order})).json()).url,p.confirmation.confirmation_url);
assert.equal(createCount,2);
p.confirmation.confirmation_url="https://yoomoney.ru.example.invalid/";
assert.equal((await call({order})).status,502);
const check=()=>call({order,payment});
p.status="succeeded";
assert.equal((await check()).status,409);
p.paid=true;
assert.equal((await (await check()).json()).status,"succeeded");
for (const patch of [{test:false},{amount:{value:"1.00",currency:"RUB"}},{metadata:{...p.metadata,account:crypto.randomUUID()}},{id:crypto.randomUUID()}]) {
 const original={...p};Object.assign(p,patch);assert.equal((await check()).status,409);Object.assign(p,original);
}
p.refunded_amount={value:"199.00"};
assert.equal((await (await check()).json()).status,"refunded");
p.status="canceled";
assert.equal((await (await check()).json()).status,"canceled");
console.log("PASS mock YooKassa checkout, account, amount, order, redirect, repeated key, success, cancellation, refund, live isolation");
