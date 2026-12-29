import test from "node:test";
import assert from "node:assert/strict";
import {createHandler,createConfirmationEditor} from "../supabase/functions/telegram-broker/handler.mjs";
const origin="https://abcdefghijklmnopqrst.supabase.co", browserOrigin="https://sample.github.io",path="/functions/v1/telegram-broker",redirectUri=origin+"/auth/v1/callback";
const conf={origin,browserOrigin,path,redirectUri,browserPage:browserOrigin+"/Focuselle/telegram-login.html",clientId:"focuselle",clientSecret:"a".repeat(40),webhookSecret:"b".repeat(40),pinKey:"c".repeat(40),botName:"focuselle_bot",botId:1234};
const valid={client_id:"focuselle",redirect_uri:redirectUri,response_type:"code",scope:"profile",state:"a-state",code_challenge:"d".repeat(43),code_challenge_method:"S256"};
const make=(stub)=>createHandler(conf,stub);
const req=(p,options)=>new Request(origin+path+p,options);
const authorize=(h,p=valid)=>h(req("/authorize?"+new URLSearchParams(p)));
const start=async h=>{let r=await authorize(h);assert.equal(r.status,303);const u=new URL(r.headers.get("location"));assert.equal(u.origin,browserOrigin);assert.equal(u.search,"");return new URLSearchParams(u.hash.slice(1))};
const post=(h,p,body,headers)=>h(req(p,{method:"POST",body,headers}));
const tg=(h,u,s=conf.webhookSecret)=>post(h,"/webhook",JSON.stringify(u),{"Content-Type":"application/json","X-Telegram-Bot-Api-Secret-Token":s});
const human={id:99,is_bot:false,first_name:"Test"};
const chat={id:99,type:"private"};
test("authorize exact client callback/PKCE, rejects duplicate and extra scope",async()=>{
 let calls=[];const h=make(async(op,x)=>{calls.push([op,x]);return {status:"pending"}});
 for(const p of [{...valid,redirect_uri:redirectUri+"?evil=1"},{...valid,code_challenge_method:"plain"},{...valid,scope:"profile email"},{...valid,client_id:"wrong"}])assert.equal((await authorize(h,p)).status,400);
 assert.equal((await h(req("/authorize?"+new URLSearchParams(valid)+"&client_id=bad"))).status,400);
 const v=await start(h);assert.equal(calls.length,1);assert.equal(v.get("browser").length,43);assert.equal(v.get("pin").length,8);
 assert.notEqual(calls[0][1].browser_hash,v.get("browser"));assert.notEqual(calls[0][1].pin_hash,v.get("pin"));assert.ok(!JSON.stringify(calls).includes(v.get("start")));
});
test("hosted Supabase forwards only the exact native and PWA redirect_to, never changes broker callback",async()=>{
 let calls=[];const h=make(async(op,x)=>{calls.push([op,x]);return {status:"pending"}});
 const native="dev.focuselle.auth://signin/callback";
 const r=await authorize(h,{...valid,redirect_to:native});assert.equal(r.status,303);assert.equal(calls[0][1].redirect_uri,redirectUri);assert.equal(new URL(r.headers.get("location")).origin,browserOrigin);
 const mobile="https://mrdisa.github.io/Focuselle/mobile/";
 const w=await authorize(h,{...valid,redirect_to:mobile});assert.equal(w.status,303);assert.equal(calls[1][1].redirect_uri,redirectUri);
 for(const v of ["https://evil.test",native+"?evil=1",native+"/",mobile+"?evil=1",mobile+"../", ""])assert.equal((await authorize(h,{...valid,redirect_to:v})).status,400);
 assert.equal((await h(req("/authorize?"+new URLSearchParams({...valid,redirect_to:native})+"&redirect_to="+encodeURIComponent(native)))).status,400);
 assert.equal((await authorize(h,{...valid,redirect_to:native,extra:"no"})).status,400);
 assert.equal(calls.length,2);
});
test("browser strict CORS, token from fragment, CSRF, exact redirect, no cookie in static mode",async()=>{
 let calls=[];const h=make(async(op,x)=>{calls.push([op,x]);return op==="finish"?{status:"issued",redirect_uri:redirectUri,state:"a-state"}:{status:"approved"}});
 const v=await start(h),headers={Authorization:"Bearer "+v.get("browser"),Origin:browserOrigin};
 assert.equal((await h(req("/status",{headers:{...headers,Origin:"https://evil.test"}}))).status,403);
 assert.equal((await h(req("/status",{headers:{Origin:browserOrigin}}))).status,404);
 const pre=await h(req("/status",{method:"OPTIONS",headers:{Origin:browserOrigin}}));assert.equal(pre.status,204);assert.equal(pre.headers.get("access-control-allow-origin"),browserOrigin);
 let r=await h(req("/status",{headers}));assert.equal((await r.json()).status,"approved");assert.equal(r.headers.get("access-control-allow-origin"),browserOrigin);
 assert.equal((await h(req("/finish",{method:"POST",headers}))).status,403);
 r=await h(req("/finish",{method:"POST",headers:{...headers,"X-Focuselle-CSRF":v.get("csrf")}}));assert.equal(r.status,200);assert.equal(r.headers.get("set-cookie"),null);
 assert.equal(new URL((await r.json()).redirect).origin,origin);assert.equal(calls.filter(([op])=>op==="finish").length,1);
});
test("webhook secret/private actor/one allowed schema, confirmation payload",async()=>{
 let actions=[];const h=make(async(op,x)=>{actions.push(x);return {status:{start:"claimed",pin:"paired",approve:"approved"}[x.action]??"pending"}});
 const u={update_id:1,message:{from:human,chat,text:"/start "+"z".repeat(43)}};
 assert.equal((await tg(h,u,"bad")).status,403);assert.equal(actions.length,0);
 await tg(h,{...u,message:{...u.message,chat:{...chat,type:"group"}}});assert.equal(actions.length,0);
 const started=await (await tg(h,u)).json();assert.equal(actions[0].profile.sub,"tg-chat:99");assert.equal(started.reply_markup.force_reply,true);assert.equal((await h(req("/userinfo"))).headers.get("X-Focuselle-Broker-Revision"),"confirm-message-v3");assert.equal(started.parse_mode,"HTML");assert.equal(started.reply_markup.input_field_placeholder,"8 цифр из Focuselle");
 const r=await tg(h,{update_id:2,message:{from:human,chat,text:"00001234"}});const j=await r.json();const data=j.reply_markup.inline_keyboard[0][0].callback_data;
 assert.equal(data.length,46);assert.notEqual(actions[1].pin_hash,"00001234");
 const cb={update_id:3,callback_query:{id:"abc",from:human,message:{from:{id:1234,is_bot:true},chat},data}};
 const fake={...cb,callback_query:{...cb.callback_query,message:{...cb.callback_query.message,from:{id:1235,is_bot:true}}}};
 await tg(h,fake);assert.equal(actions.length,2);
 assert.equal((await (await tg(h,cb)).json()).method,"answerCallbackQuery");assert.equal(actions[2].action,"approve");
});
test("only a successful authenticated private callback edits its own message and removes buttons",async()=>{
 let edits=[],outcome="approved";const h=createHandler(conf,async()=>({status:outcome}),async(...args)=>{edits.push(args)});
 const cb={update_id:30,callback_query:{id:"abc",from:human,message:{message_id:501,from:{id:1234,is_bot:true},chat},data:"ok:"+"c".repeat(43)}};
 assert.equal((await tg(h,cb,"bad")).status,403);assert.equal(edits.length,0);
 await tg(h,{...cb,callback_query:{...cb.callback_query,message:{...cb.callback_query.message,chat:{id:100,type:"private"}}}});assert.equal(edits.length,0);
 assert.equal((await (await tg(h,cb)).json()).method,"answerCallbackQuery");assert.deepEqual(edits,[[99,501,"approved"]]);
 outcome="duplicate";await tg(h,cb);assert.equal(edits.length,1);
 outcome="expired";await tg(h,cb);assert.equal(edits.length,1);
 outcome="denied";await tg(h,cb);assert.deepEqual(edits[1],[99,501,"denied"]);
 const calls=[];const fakeToken="00000:"+"x".repeat(32);
 const edit=createConfirmationEditor(fakeToken,async(url,opts)=>{calls.push({url,opts,body:JSON.parse(opts.body)});return new Response(null,{status:200})});
 await edit(99,501,"approved");assert.equal(calls.length,1);assert.equal(calls[0].url,"https://api.telegram.org/bot"+fakeToken+"/editMessageText");assert.equal(calls[0].opts.redirect,"error");assert.deepEqual(calls[0].body.reply_markup,{inline_keyboard:[]});assert.match(calls[0].body.text,/Вход в Focuselle подтверждён/);
 await edit(99,501,"denied");assert.match(calls[1].body.text,/Вход отменён/);
 await edit(99,0,"approved");await edit(99,501,"expired");assert.equal(calls.length,2);
 const errorEditor=createConfirmationEditor(fakeToken,async()=>{throw Error("test network failure")});await errorEditor(99,501,"approved");
});
test("bare PIN and legacy command use the same guarded action; wrong PIN prompts again",async()=>{
 let calls=[];const h=make(async(op,x)=>{calls.push(x);return {status:"wrong_pin"}});
 for(const [update_id,text] of [[11,"00123456"],[12,"/confirm 00123456"]]){
  const r=await (await tg(h,{update_id,message:{from:human,chat,text}})).json();assert.equal(r.reply_markup.force_reply,true);assert.equal(r.parse_mode,"HTML");
 }
 assert.equal(calls.length,2);assert.equal(calls[0].action,"pin");assert.equal(calls[0].pin_hash,calls[1].pin_hash);
 for(const text of ["1234","123456789","code 00123456"]){await tg(h,{update_id:13,message:{from:human,chat,text}});}
 assert.equal(calls.length,2);
});
test("token auth confidential and PKCE syntax, no external CORS on userinfo",async()=>{
 let calls=[];const h=make(async(op,x)=>{calls.push([op,x]);return op==="userinfo"?{profile:{sub:"tg-chat:99"}}:{status:"issued"}});
 const form={grant_type:"authorization_code",code:"v".repeat(43),redirect_uri:redirectUri,code_verifier:"a".repeat(43),client_id:conf.clientId,client_secret:conf.clientSecret};
 const headers={"Content-Type":"application/x-www-form-urlencoded"};
 for(const [p,status] of [[{...form,client_secret:"wrong"},401],[{...form,code_verifier:"short"},400],[{...form,redirect_uri:"https://evil.test"},400]])assert.equal((await post(h,"/token",new URLSearchParams(p).toString(),headers)).status,status);
 assert.equal(calls.length,0);
 const r=await post(h,"/token",new URLSearchParams(form).toString(),headers);const token=await r.json();assert.equal(r.status,200);assert.equal(token.scope,"profile");assert.notEqual(calls[0][1].token_hash,token.access_token);
 const u=await h(req("/userinfo",{headers:{Authorization:"Bearer "+token.access_token}}));assert.equal(u.headers.get("access-control-allow-origin"),null);assert.equal((await u.json()).sub,"tg-chat:99");
});
test("cookie mode uses Secure HttpOnly SameSite Lax and strict origin",async()=>{
 const h=createHandler({...conf,browserOrigin:"https://auth.example.com",browserPage:undefined},async()=>({status:"pending"}));
 const r=await authorize(h);assert.equal(r.status,200);
 assert.match(r.headers.get("set-cookie"),/Secure; HttpOnly; SameSite=Lax/);
 assert.match(r.headers.get("content-security-policy"),/frame-ancestors 'none'/);
});
