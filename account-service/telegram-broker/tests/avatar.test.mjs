import test from "node:test";
import assert from "node:assert/strict";
import {createAvatarHandler} from "../supabase/functions/telegram-avatar/handler.mjs";
const origin="https://abcdefghijklmnopqrst.supabase.co",serviceKey="s".repeat(40),botToken="123456789:"+"b".repeat(35),token="xxx.yyy.zzz";
const uid="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee";
const fakeUser={id:uid,identities:[{provider:"custom:telegram-bot",identity_data:{sub:"tg-chat:99",id:"tg-chat:99",telegram_id:"99"}}]};
const png=Uint8Array.from(atob("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a0uUAAAAASUVORK5CYII="),c=>c.charCodeAt(0));
const j=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json"}});
function setup(changes={}){
 let calls=[];
 const h=createAvatarHandler({origin,serviceKey,botToken},async (url,options)=>{
   calls.push({url,options});assert.equal(options.redirect,"error");assert.equal(options.cache,"no-store");
   if(url===origin+"/auth/v1/user")return changes.userResponse??j(changes.user??fakeUser);
   if(url.endsWith("/focuselle_telegram_avatar_rate"))return j(changes.rate??true);
   if(url.endsWith("/getUserProfilePhotos"))return changes.photosResponse??j({ok:true,result:{total_count:1,photos:[[{file_id:"small",width:160,height:160,file_size:100},{file_id:"medium",width:320,height:320,file_size:1000},{file_id:"large",width:640,height:640,file_size:4000}]]}});
   if(url.endsWith("/getFile"))return changes.fileResponse??j({ok:true,result:{file_id:"medium",file_path:"photos/file_0.png",file_size:png.length}});
   if(url.endsWith("/photos/file_0.png"))return changes.imageResponse??new Response(png,{headers:{"Content-Type":"image/png"}});
   throw Error("unexpected network");
 });
 const req=(options={},query="")=>h(new Request(origin+"/functions/v1/telegram-avatar"+query,{headers:{Authorization:"Bearer "+token},...options}));
 return {calls,req};
}
test("authenticated current avatar, fixed Telegram user from trusted identity, no secrets exposed",async()=>{
 const {calls,req}=setup();const r=await req();
 assert.equal(r.status,200);assert.equal(r.headers.get("content-type"),"image/png");assert.match(r.headers.get("cache-control"),/private, no-store/);assert.deepEqual(new Uint8Array(await r.arrayBuffer()),png);
 assert.equal(calls.length,5);assert.equal(calls[0].options.headers.Authorization,"Bearer "+token);assert.equal(calls[0].options.headers.apikey,serviceKey);
 assert.deepEqual(JSON.parse(calls[1].options.body),{uid});assert.equal(calls[1].options.headers.Authorization,"Bearer "+serviceKey);
 assert.deepEqual(JSON.parse(calls[2].options.body),{user_id:99,offset:0,limit:1});assert.deepEqual(JSON.parse(calls[3].options.body),{file_id:"medium"});
 assert.ok(calls.slice(2).every(c=>!c.options.headers.Authorization&&!c.options.headers.apikey));
 assert.equal(r.headers.get("location"),null);assert.ok(!JSON.stringify([...r.headers]).includes(botToken));
});
test("no JWT, malformed JWT, browser Origin, caller-supplied ID and wrong method rejected before network",async()=>{
 const {calls,req}=setup();
 assert.equal((await req({headers:{}})).status,401);
 assert.equal((await req({headers:{Authorization:"Bearer not-a-jwt"}})).status,401);
 assert.equal((await req({},"?telegram_id=2")).status,400);
 assert.equal((await req({method:"POST"})).status,405);
 assert.equal((await req({headers:{Authorization:"Bearer "+token,Origin:"https://evil.test"}})).status,400);
 assert.equal(calls.length,0);
});
test("invalid Supabase auth and metadata spoofing cannot obtain avatar",async()=>{
 let t=setup({userResponse:j({error:"rejected"},401)});assert.equal((await t.req()).status,401);assert.equal(t.calls.length,1);
 t=setup({user:{id:uid,identities:[{provider:"email"}],user_metadata:{sub:"tg-chat:99",telegram_id:"99"}}});assert.equal((await t.req()).status,204);assert.equal(t.calls.length,1);
 for(const identity_data of [{sub:"tg-chat:99",id:"tg-chat:100"},{sub:"tg-chat:99",telegram_id:"100"},{sub:"99"},{sub:"tg-chat:0"},{sub:"tg-chat:9999999999999999"}]){
   t=setup({user:{id:uid,identities:[{provider:"custom:telegram-bot",identity_data}]}});
   assert.equal((await t.req()).status,403);assert.equal(t.calls.length,1);
 }
 t=setup({user:{id:uid,identities:[...fakeUser.identities,...fakeUser.identities]}});assert.equal((await t.req()).status,403);
});
test("rate limited, no avatar, API failure; stop before getFile",async()=>{
 let t=setup({rate:false});const r=await t.req();assert.equal(r.status,429);assert.equal(r.headers.get("retry-after"),"60");assert.equal(t.calls.length,2);
 t=setup({photosResponse:j({ok:true,result:{total_count:0,photos:[]}})});assert.equal((await t.req()).status,204);assert.equal(t.calls.length,3);
 t=setup({photosResponse:j({ok:false,description:"sensitive detail"},400)});const f=await t.req();assert.equal(f.status,502);assert.deepEqual(await f.json(),{error:"avatar_unavailable"});assert.equal(t.calls.length,3);
});
test("getFile path traversal, external URL and sizes rejected before download",async()=>{
 for(const file_path of ["https://evil.test/file.png","photos/../file.png","photos/%2e%2e/file.png","//evil.test/file.png","photos/file.png?x=1"]){
  const t=setup({fileResponse:j({ok:true,result:{file_id:"medium",file_path}})});assert.equal((await t.req()).status,502);assert.equal(t.calls.length,4);
 }
 const t=setup({fileResponse:j({ok:true,result:{file_id:"medium",file_path:"photos/file_0.png",file_size:3000000}})});assert.equal((await t.req()).status,502);assert.equal(t.calls.length,4);
});
test("file redirects rejected, MIME spoofing, large advertised/streamed body, invalid magic and dimensions",async()=>{
 for(const imageResponse of [
  new Response(null,{status:302,headers:{Location:"https://evil.test/file.png"}}),
  new Response(png,{headers:{"Content-Type":"image/svg+xml"}}),
  new Response(png,{headers:{"Content-Type":"image/jpeg"}}),
  new Response(png,{headers:{"Content-Type":"image/png","Content-Length":"3000000"}}),
  new Response(new Uint8Array(1*1024*1024+1),{headers:{"Content-Type":"image/png"}}),
  new Response("not a photo",{headers:{"Content-Type":"image/png"}}),
  new Response(Uint8Array.from(png,(v,i)=>i===17?255:v),{headers:{"Content-Type":"image/png"}}),
 ]){
  const t=setup({imageResponse});const r=await t.req();assert.equal(r.status,502);assert.equal(t.calls.length,5);assert.equal(r.headers.get("location"),null);assert.deepEqual(await r.json(),{error:"avatar_unavailable"});
 }
 const t=setup({imageResponse:new Response(png,{headers:{"Content-Type":"application/octet-stream"}})});assert.equal((await t.req()).headers.get("content-type"),"image/png");
});
