// Reviewed local code; no deployed endpoint or scheduler yet.
import {empty,startCheckout,queueRenewal,claim,providerRequest,reconcile,cancelRenewal,customerStatus,TERMS} from "./subscription-core.mjs";
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const payid=/^[A-Za-z0-9_-]{10,100}$/;
const check=(v,m)=>{if(!v)throw Error(m)};
const pending=s=>s.orders.find(o=>["queued","submitted","pending"].includes(o.status));
const copy=v=>structuredClone(v);

export class BillingService {
 constructor({store,provider,test,enabled=false,clock=()=>Date.now(),random=()=>crypto.randomUUID()}){
  check(typeof test==="boolean","instance isolation");
  this.store=store;this.provider=provider;this.test=test;this.enabled=enabled;this.clock=clock;this.random=random;
 }
 async read(account){
  check(uuid.test(account),"invalid account");
  const e=await this.store.read(account,this.test);
  check(Number.isSafeInteger(e.revision)&&e.revision>=0,"invalid revision");
  return {revision:e.revision,state:e.state??empty(account)};
 }
 async mutate(account,transform){
  for(let i=0;i<5;i++){
   const before=await this.read(account);
   const state=transform(copy(before.state));
   if(state===null||JSON.stringify(state)===JSON.stringify(before.state))return before.state;
   const result=await this.store.commit(account,this.test,before.revision,state);
   if(result.result==="applied")return state;
   check(result.result==="conflict","commit failed");
  }
  throw Error("concurrent update");
 }
 publicState(s,extra={}){
  const summary=customerStatus(s,{account:s.account,now:this.clock()});
  return {...summary,account:s.account,test:this.test,checkoutAvailable:this.enabled,pending:!!pending(s),...extra};
 }
 async status(account){return this.publicState((await this.read(account)).state)}
 async cancel(account){
  // Cancellation is always available, even when new purchases are disabled.
  return this.publicState(await this.mutate(account,s=>cancelRenewal(s,{account,now:this.clock()})));
 }
 async create(account,{consent,terms}){
  check(this.enabled&&terms===TERMS&&typeof consent==="boolean","checkout unavailable or consent missing");
  const order=this.random(),now=this.clock();
  const state=await this.mutate(account,s=>{
   if(pending(s))return null;
   return startCheckout(s,{account,order,now,consent:consent?{accepted:true,terms:TERMS,at:now}:null});
  });
  const o=pending(state);
  return o?this.process(account,o.order):this.publicState(state);
 }
 async refresh(account){
  const {state}=await this.read(account),o=pending(state);
  // A read/poll is safe even if new purchases are disabled; no new POST then.
  return o?this.process(account,o.order,{allowCreate:this.enabled}):this.publicState(state);
 }
 async process(account,order,{allowCreate=this.enabled}={}){
  let s=(await this.read(account)).state,o=s.orders.find(v=>v.order===order);
  check(o,"unknown order");
  if(o.status==="queued"){
   if(!allowCreate)return this.publicState(s);
   s=await this.mutate(account,x=>{
    const current=x.orders.find(v=>v.order===order);
    return current?.status==="queued"?claim(x,{order,now:this.clock()}):null;
   });o=s.orders.find(v=>v.order===order);
  }
  if(!["submitted","pending"].includes(o.status))return this.publicState(s);
  let p;
  if(o.payment){
   p=await this.provider.get(o.payment);
  }else{
   if(!allowCreate||o.status!=="submitted")return this.publicState(s);
   // A canceled submitted renewal with unknown outcome needs reconciliation,
   // not another POST that might create a debit after cancellation.
   if((o.kind==="renewal"&&!s.renew)||this.clock()-o.submittedAt>=23*3600000)return this.publicState(s,{reconciliationRequired:true});
   const req=providerRequest(s,{order,now:this.clock(),returnURL:this.provider.returnURL});
   p=await this.provider.create(req);
  }
  // Defense-in-depth: never grant on POST response alone, even if succeeded.
  check(payid.test(p.id??""),"missing provider payment id");
  if(p.status==="succeeded"){ const expected=p.id;p=await this.provider.get(expected);check(p.id===expected,"payment response mismatch") }
  const updated=await this.mutate(account,x=>reconcile(x,{order,payment:p,shop:this.provider.shop,test:this.test,now:this.clock()}));
  let checkoutURL;
  if(p.status==="pending"&&o.kind==="first"&&updated.orders.find(v=>v.order===order)?.status==="pending"){
   const raw=p.confirmation?.confirmation_url;
   if(raw){
    const u=new URL(raw);check(u.protocol==="https:"&&["yoomoney.ru","yookassa.ru"].includes(u.hostname)&&!u.username&&!u.password&&!u.port,"invalid checkout URL");
    checkoutURL=u.href;
   }
  }
  return this.publicState(updated,checkoutURL?{checkoutURL}:{});
 }
 async renew(account){
  check(this.enabled,"billing disabled");
  const now=this.clock(),order=this.random();
  const state=await this.mutate(account,s=>{
   if(pending(s)||!s.renew||!s.activeUntil||s.activeUntil>now)return null;
   if(now>=s.activeUntil+86400000)return cancelRenewal(s,{account,now});
   return queueRenewal(s,{order,now});
  });
  const o=pending(state);
  return o?this.process(account,o.order):this.publicState(state);
 }
 async reconcilePayment(paymentID) {
  check(payid.test(paymentID),"invalid payment id");
  // Webhook body is never used for identity, amount, capture, or refund state.
  const payment=await this.provider.get(paymentID);
  check(payment.id===paymentID&&payment.test===this.test&&String(payment.recipient?.account_id)===this.provider.shop,"provider identity mismatch");
  const order=payment.metadata?.order;
  if(payment.metadata?.product!=="focuselle_pro_monthly"||!uuid.test(order??""))return {matched:false};
  const account=await this.store.lookup(this.test,order);
  if(!account)return {matched:false};
  await this.mutate(account,s=>reconcile(s,{order,payment,shop:this.provider.shop,test:this.test,now:this.clock()}));
  return {matched:true};
 }
 async runWorker({limit=50}={}) {
  check(Number.isInteger(limit)&&limit>0&&limit<=100,"worker batch limit");
  const totals={reconciled:0,renewed:0,failed:0};
  const pendingAccounts=await this.store.pending(this.test,limit);
  for(const account of pendingAccounts){
   try{await this.refresh(account);totals.reconciled++}catch{totals.failed++}
  }
  if(this.enabled){
   const dueAccounts=await this.store.due(this.test,limit);
   for(const account of dueAccounts){
    try{await this.renew(account);totals.renewed++}catch{totals.failed++}
   }
  }
  return totals;
 }
}

// Wire only behind a verified, rate-limited provider ingress in production.
// Even authenticated notifications are hints; API GET is authoritative.
export function webhookHandler({service,verifyIngress}){
 check(typeof verifyIngress==="function","webhook ingress policy required");
 const reply=(status,data)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
 return async request=>{
  if(request.method!=="POST")return reply(405,{error:"method"});
  if(!await verifyIngress(request))return reply(403,{error:"ingress"});
  try{
   const raw=await request.text();if(raw.length>65536)return reply(413,{error:"size"});
   const data=JSON.parse(raw);
   if(data?.type!=="notification"||!["payment.succeeded","payment.canceled","refund.succeeded"].includes(data.event))return reply(200,{ignored:true});
   const paymentID=data.event==="refund.succeeded"?data.object?.payment_id:data.object?.id;
   if(!payid.test(paymentID??""))return reply(400,{error:"payment"});
   await service.reconcilePayment(paymentID);
   return reply(200,{received:true});
  }catch{return reply(503,{error:"reconciliation_unavailable"})}
 };
}

export function yooProvider({shop,key,test,returnURL,send=fetch}){
 check(/^\d+$/.test(shop)&&typeof test==="boolean"&&(test?/^test_[A-Za-z0-9_-]{20,}$/:/^live_[A-Za-z0-9_-]{20,}$/).test(key),"wrong shop key mode");
 const auth="Basic "+btoa(shop+":"+key);
 async function request(path,options={}){
  const r=await send("https://api.yookassa.ru/v3/payments"+path,{...options,headers:{Authorization:auth,...options.headers},redirect:"error",signal:AbortSignal.timeout(15000)});
  check(r.ok,"provider error");
  const length=Number(r.headers.get("content-length")||0);
  check(length<=65536,"provider reply too large");
  const raw=await r.text();check(raw.length<=65536,"provider reply too large");
  const p=JSON.parse(raw);
  check(p.test===test&&String(p.recipient?.account_id)===shop,"incorrect provider store");
  return p;
 }
 return {shop,returnURL,create:({idempotenceKey,body})=>{
  check(uuid.test(idempotenceKey),"invalid idempotence key");
  return request("",{method:"POST",headers:{"Content-Type":"application/json","Idempotence-Key":idempotenceKey},body:JSON.stringify(body)});
 },get:id=>{check(payid.test(id),"invalid payment id");return request("/"+id)}};
}

export function supabaseBillingStore({origin,key,send=fetch}){
 check(/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(origin)&&typeof key==="string"&&key.length>=30,"invalid server DB config");
 async function rpc(name,body){
  const r=await send(origin+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json","Cache-Control":"no-store"},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(15000)});
  check(r.ok,"billing DB failure");return r.json();
 }
 return {read:(account,test)=>rpc("focuselle_billing_read",{p_account:account,p_test:test}),
 commit:(account,test,revision,state)=>rpc("focuselle_billing_commit",{p_account:account,p_test:test,p_expected:revision,p_state:state}),
 due:(test,limit)=>rpc("focuselle_billing_due",{p_test:test,p_limit:limit}),
 pending:(test,limit)=>rpc("focuselle_billing_pending",{p_test:test,p_limit:limit}),
 lookup:(test,order)=>rpc("focuselle_billing_lookup",{p_test:test,p_order:order})};
}

// This surface is customer-only. Payee, amount, order IDs and payment methods
// are selected on the server. No worker or administrative action is exposed.
export function billingHandler({service,origin,publicKey,send=fetch}){
 check(/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(origin)&&publicKey,"invalid auth config");
 const reply=(status,data)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
 return async request=>{
  if(request.method!=="POST")return reply(405,{error:"method"});
  const authorization=request.headers.get("authorization");
  if(!authorization?.startsWith("Bearer ")||authorization.length>32768)return reply(401,{error:"auth"});
  try{
   const bodyText=await request.text();if(bodyText.length>4096)return reply(413,{error:"request"});
   const body=JSON.parse(bodyText);
   if(!body||typeof body!=="object"||Array.isArray(body)||!["status","checkout","cancel","refresh"].includes(body.action))return reply(400,{error:"request"});
   const accepted=body.action==="checkout"?["action","consent","terms"]:["action"];
   if(Object.keys(body).some(k=>!accepted.includes(k)))return reply(400,{error:"request"});
   const auth=await send(origin+"/auth/v1/user",{headers:{authorization,apikey:publicKey},redirect:"error",signal:AbortSignal.timeout(6000)});
   if(!auth.ok)return reply(401,{error:"auth"});
   const user=await auth.json();if(!uuid.test(user.id??""))return reply(401,{error:"auth"});
   const account=user.id.toLowerCase();
   if(body.action==="checkout"&&(typeof body.consent!=="boolean"||body.terms!==TERMS))return reply(400,{error:"consent"});
   if(body.action==="checkout"&&!service.enabled)return reply(409,{error:"checkout_disabled"});
   const result=body.action==="status"?await service.status(account):body.action==="cancel"?await service.cancel(account):body.action==="refresh"?await service.refresh(account):await service.create(account,body);
   return reply(200,result);
  }catch{return reply(503,{error:"billing_unavailable"})}
 };
}
