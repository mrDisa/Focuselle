// Local, deterministic billing policy. Not a payment endpoint. Caller must
// persist transitions transactionally, authenticate account, verify the
// authoritative YooKassa response and keep API credentials strictly server-side.
export const PRICE = "249.00", CURRENCY = "RUB", TERMS = "focuselle_pro_monthly_v2";
const DAY=86400000;
const id=/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i, providerID=/^[a-zA-Z0-9_-]{10,100}$/;
const check=(v,m)=>{if(!v)throw Error(m)};
const copy=v=>structuredClone(v);
const time=t=>Number.isSafeInteger(t)&&t>=Date.UTC(2020,0,1)&&t<Date.UTC(2200,0,1);
export function plusMonth(t,anchor=new Date(t).getUTCDate()){
 check(time(t)&&Number.isInteger(anchor)&&anchor>=1&&anchor<=31,"invalid date");
 const d=new Date(t),last=new Date(Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+2,0)).getUTCDate();
 return Date.UTC(d.getUTCFullYear(),d.getUTCMonth()+1,Math.min(anchor,last),d.getUTCHours(),d.getUTCMinutes(),d.getUTCSeconds(),d.getUTCMilliseconds());
}
export function empty(account){
 check(id.test(account),"invalid account");
 return {account,renew:false,method:null,consent:null,activeUntil:null,anchor:null,orders:[]};
}
const own=(s,account)=>check(s.account===account&&id.test(account),"wrong account");
const unsettled=s=>s.orders.some(o=>["queued","submitted","pending"].includes(o.status));
const find=(s,order)=>{let o=s.orders.find(v=>v.order===order);check(o,"unknown order");return o};
const unique=(s,order)=>check(id.test(order)&&!s.orders.some(o=>o.order===order),"invalid/repeated order");
const append=(s,order,kind,now,method=null)=>s.orders.push({order,kind,createdAt:now,method,status:"queued",payment:null,periodStart:null,periodEnd:null,submittedAt:null,consent:s.consent,refund:"0.00"});
export function startCheckout(s,{account,order,now,consent}){
 own(s,account);unique(s,order);check(time(now),"invalid time");check(!unsettled(s),"order pending");
 check(!s.activeUntil||s.activeUntil<=now,"already active");
 check(consent===null||(consent?.terms===TERMS&&consent?.accepted===true&&consent?.at===now),"invalid consent");
 const n=copy(s);n.renew=false;n.method=null;n.consent=consent;append(n,order,"first",now);return n;
}
export function queueRenewal(s,{order,now}){
 unique(s,order);check(time(now),"invalid time");
 check(s.renew&&s.consent?.terms===TERMS&&providerID.test(s.method??"")&&time(s.activeUntil),"renewal disabled");
 check(now>=s.activeUntil&&now<s.activeUntil+DAY,"not due or missed scheduled window");
 check(!unsettled(s),"order pending");
 const n=copy(s);append(n,order,"renewal",now,s.method);return n;
}
export function cancelRenewal(s,{account,now}){
 own(s,account);check(time(now),"invalid time");
 const n=copy(s);n.renew=false;n.method=null;n.consent=null;
 for(const o of n.orders)if(o.status==="queued"){
  if(o.kind==="renewal")o.status="canceled";else o.consent=null;
 }
 return n;
}
export function claim(s,{order,now}){
 check(time(now),"invalid time");const n=copy(s),o=find(n,order);
 check(o.status==="queued","not queued");
 if(o.kind==="renewal")check(n.renew&&n.method===o.method&&n.consent?.terms===TERMS,"renewal canceled");
 check(now>=o.createdAt&&now<o.createdAt+DAY,"order expired");
 o.status="submitted";o.submittedAt=now;return n;
}
export function providerRequest(s,{order,now,returnURL}){
 const o=find(s,order);
 check(time(now)&&o.status==="submitted"&&time(o.submittedAt)&&now>=o.submittedAt&&now-o.submittedAt<23*3600000,"not eligible for debit retry");
 const body={amount:{value:PRICE,currency:CURRENCY},capture:true,description:"Focuselle Pro — 1 месяц",metadata:{product:"focuselle_pro_monthly",order:o.order}};
 if(o.kind==="first"){
  const url=new URL(returnURL);check(url.protocol==="https:"&&url.hostname==="mrdisa.github.io"&&url.pathname==="/Focuselle/payment-return.html"&&!url.search&&!url.hash&&!url.username&&!url.password,"invalid checkout return");
  body.confirmation={type:"redirect",return_url:url.href};body.save_payment_method=o.consent?.terms===TERMS;
 }else{check(providerID.test(o.method??""),"invalid stored method");body.payment_method_id=o.method}
 return {idempotenceKey:o.order,body};
}
export function verifyPayment(s,{order,payment:p,shop,test,now}){
 const o=find(s,order);
 check(typeof test==="boolean"&&typeof shop==="string"&&/^\d+$/.test(shop)&&time(now),"bad configuration");
 check(p&&p.test===test&&String(p.recipient?.account_id)===shop&&providerID.test(p.id??""),"wrong payment/store");
 check(!o.payment||o.payment===p.id,"payment changed");
 check(p.metadata?.order===o.order&&p.metadata?.product==="focuselle_pro_monthly","wrong order");
 check(p.amount?.value===PRICE&&p.amount?.currency===CURRENCY,"wrong amount");
 check(["pending","succeeded","canceled"].includes(p.status),"unexpected status");
 const refund=p.refunded_amount?.value??"0.00";
 check((p.refunded_amount===undefined||p.refunded_amount?.currency===CURRENCY)&&/^\d+\.\d{2}$/.test(refund)&&Number(refund)<=Number(PRICE),"invalid refund");
 if(p.status==="succeeded"){
  const captured=Date.parse(p.captured_at);
  check(p.paid===true&&time(captured)&&captured>=o.createdAt-300000&&captured<=now+300000,"invalid capture");
  if(o.kind==="renewal")check(p.payment_method?.id===o.method,"wrong saved method");
  if(p.payment_method?.saved===true)check(providerID.test(p.payment_method?.id??""),"invalid method");
 }else check(refund==="0.00","unexpected refund");
 return {payment:p.id,status:p.status,refund,captured:p.status==="succeeded"?Date.parse(p.captured_at):null,
 saved:p.payment_method?.saved===true&&providerID.test(p.payment_method?.id??"")?p.payment_method.id:null};
}
export function reconcile(s,{order,payment,shop,test,now}){
 const v=verifyPayment(s,{order,payment,shop,test,now});
 const n=copy(s),o=find(n,order);
 check(["submitted","pending","succeeded","canceled","refunded","review"].includes(o.status),"not submitted");
 if(o.status==="canceled"){check(v.status==="canceled","canceled payment changed status");return n}
 if(["succeeded","refunded","review"].includes(o.status)&&v.status!=="succeeded")return n;
 o.payment=v.payment;
 if(v.status==="pending"){o.status="pending";return n}
 if(v.status==="canceled"){o.status="canceled";if(o.kind==="renewal"){n.renew=false;n.method=null;n.consent=null}return n}
 if(o.periodEnd===null){
  o.periodStart=v.captured;
  const capturedDate=new Date(v.captured),dueDate=new Date(n.activeUntil??v.captured);
  const sameMonth=capturedDate.getUTCFullYear()===dueDate.getUTCFullYear()&&capturedDate.getUTCMonth()===dueDate.getUTCMonth();
  const anchor=o.kind==="renewal"&&sameMonth?n.anchor:capturedDate.getUTCDate();
  n.anchor=anchor;o.periodEnd=plusMonth(o.periodStart,anchor);
 }
 if(Number(v.refund)<Number(o.refund))return n;
 const newSuccess=o.status!=="succeeded";
 o.refund=v.refund;
 o.status=v.refund==="0.00"?"succeeded":v.refund===PRICE?"refunded":"review";
 n.activeUntil=Math.max(0,...n.orders.filter(v=>v.status==="succeeded").map(v=>v.periodEnd))||null;
 if(o.status!=="succeeded"){
  // A refund from an older subscription must not cancel a later explicit opt-in.
  if(n.consent?.at===o.consent?.at){n.renew=false;n.method=null;n.consent=null}
  return n;
 }
 if(newSuccess&&o.kind==="first"&&o.consent?.terms===TERMS&&n.consent&&n.consent.at===o.consent.at&&v.saved){
  n.renew=true;n.method=v.saved;
 }
 if(newSuccess&&o.kind==="renewal"&&n.renew&&!v.saved){n.renew=false;n.method=null;n.consent=null}
 return n;
}
export function customerStatus(s,{account,now}){
 own(s,account);check(time(now),"invalid time");
 return {active:!!s.activeUntil&&s.activeUntil>now,expiresAt:s.activeUntil,autoRenew:s.renew,nextCharge:s.renew?s.activeUntil:null,amount:PRICE,currency:CURRENCY,terms:TERMS};
}
