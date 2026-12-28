const MAX_BYTES=1*1024*1024;
const MAX_DIM=1024;
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SUBJECT=/^tg-chat:([1-9][0-9]{0,15})$/;
const JWT=/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const TOKEN=/^[0-9]{5,16}:[A-Za-z0-9_-]{20,128}$/;
const FILE_ID=/^[A-Za-z0-9_-]{1,512}$/;
const FILE_PATH=/^(?:[A-Za-z0-9_-]{1,128}\/){1,4}[A-Za-z0-9_-]{1,128}\.(?:jpg|jpeg|png|webp)$/i;
const MIME_TYPES=new Set(["image/jpeg","image/png","image/webp"]);
const HEADERS={"Cache-Control":"private, no-store, max-age=0","Pragma":"no-cache","X-Content-Type-Options":"nosniff","Referrer-Policy":"no-referrer","X-Frame-Options":"DENY","Content-Security-Policy":"default-src 'none'; frame-ancestors 'none'","Vary":"Authorization"};
const response=(body,status,headers={})=>new Response(body,{status,headers:{...HEADERS,...headers}});
const err=(status,error)=>response(JSON.stringify({error}),status,{"Content-Type":"application/json; charset=utf-8",...(status===401?{"WWW-Authenticate":"Bearer"}:status===429?{"Retry-After":"60"}:{})});
function checkDim(w,h){return Number.isSafeInteger(w)&&Number.isSafeInteger(h)&&w>0&&h>0&&w<=MAX_DIM&&h<=MAX_DIM}
function bytesEqual(b,off,seq){return seq.every((v,i)=>b[off+i]===v)}
function le24(b,o){return b[o]+(b[o+1]<<8)+(b[o+2]<<16)}
function le32(b,o){return (b[o]+(b[o+1]<<8)+(b[o+2]<<16)+b[o+3]*16777216)>>>0}
function be32(b,o){return ((b[o]*16777216)+(b[o+1]<<16)+(b[o+2]<<8)+b[o+3])>>>0}
function jpegSize(b){
  if(b.length<12||!bytesEqual(b,0,[255,216])||!bytesEqual(b,b.length-2,[255,217]))return null;
  let i=2;
  while(i<b.length-4){
    if(b[i++]!==255)return null;
    while(b[i]===255)i++;
    const m=b[i++];
    if(m===0xda||m===0xd9)return null;
    if(m===0xd8||m===0||m===1||m>=0xd0&&m<=0xd7)return null;
    const n=(b[i]<<8)+b[i+1];if(n<2||i+n>b.length)return null;
    if([0xc0,0xc1,0xc2].includes(m)){
      if(n<8)return null;
      const h=(b[i+3]<<8)+b[i+4],w=(b[i+5]<<8)+b[i+6];
      return checkDim(w,h)?{mime:"image/jpeg",w,h}:null;
    }
    i+=n;
  }
  return null;
}
function pngSize(b){
  if(b.length<45||!bytesEqual(b,0,[137,80,78,71,13,10,26,10])||be32(b,8)!==13||!bytesEqual(b,12,[73,72,68,82]))return null;
  if(!bytesEqual(b,b.length-12,[0,0,0,0,73,69,78,68,174,66,96,130]))return null;
  const w=be32(b,16),h=be32(b,20);if(!checkDim(w,h))return null;
  let i=8,found=false;
  while(i+12<=b.length){
    const len=be32(b,i);if(len>b.length-i-12)return null;
    if(bytesEqual(b,i+4,[97,99,84,76]))return null; // no animated PNG
    if(bytesEqual(b,i+4,[73,68,65,84]))found=true;
    if(bytesEqual(b,i+4,[73,69,78,68]))return found&&len===0&&i+12===b.length?{mime:"image/png",w,h}:null;
    i+=len+12;
  }
  return null;
}
function webpSize(b){
  if(b.length<30||!bytesEqual(b,0,[82,73,70,70])||le32(b,4)+8!==b.length||!bytesEqual(b,8,[87,69,66,80]))return null;
  const chunk=String.fromCharCode(...b.slice(12,16)),len=le32(b,16);
  if(len>b.length-20)return null;
  let w,h;
  if(chunk==="VP8X"){
    if(len!==10||b[20]&2)return null; // animated WebP not allowed
    w=le24(b,24)+1;h=le24(b,27)+1;
  }else if(chunk==="VP8L"){
    if(len<5||b[20]!==0x2f)return null;
    const bits=le32(b,21);w=(bits&0x3fff)+1;h=((bits>>>14)&0x3fff)+1;
  }else if(chunk==="VP8 "){
    if(len<10||!bytesEqual(b,23,[157,1,42]))return null;
    w=(b[26]+(b[27]<<8))&0x3fff;h=(b[28]+(b[29]<<8))&0x3fff;
  }else return null;
  return checkDim(w,h)?{mime:"image/webp",w,h}:null;
}
function imageInfo(b){return jpegSize(b)||pngSize(b)||webpSize(b)}
async function bounded(r,limit) {
  const claimed=r.headers.get("content-length");
  if(claimed!==null&&(!/^\d+$/.test(claimed)||Number(claimed)>limit))throw Error("upstream");
  if(!r.body)throw Error("upstream");
  const reader=r.body.getReader(), chunks=[];let total=0;
  try {while(true){const {done,value}=await reader.read();if(done)break;total+=value.length;if(total>limit){await reader.cancel();throw Error("upstream")}chunks.push(value)}}
  finally{reader.releaseLock()}
  if(!total)throw Error("upstream");
  const out=new Uint8Array(total);let i=0;for(const c of chunks){out.set(c,i);i+=c.length}return out;
}
async function asJSON(r){return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(await bounded(r,128*1024)))}
// Never read caller-editable user_metadata, profile ID query, headers or body.
function verifiedTelegram(user){
  if(!user||typeof user.id!=="string"||!UUID.test(user.id)||!Array.isArray(user.identities))return {error:true};
  const identities=user.identities.filter(x=>x?.provider==="custom:telegram-bot");
  if(identities.length===0)return {uid:user.id};
  if(identities.length!==1)return {error:true};
  const data=identities[0].identity_data;
  if(!data||typeof data!=="object"||Array.isArray(data))return {error:true};
  const subject=data.sub??data.id;
  if(typeof subject!=="string"||data.sub!==undefined&&data.sub!==subject||data.id!==undefined&&data.id!==subject)return {error:true};
  const m=SUBJECT.exec(subject);
  if(!m||Number(m[1])>=2**52)return {error:true};
  // This attribute is advisory; if present, must agree with the verified subject.
  if(data.telegram_id!==undefined&&String(data.telegram_id)!==m[1])return {error:true};
  return {uid:user.id,telegramId:m[1]};
}
function photoCandidate(x){
  if(!x||typeof x.file_id!=="string"||!FILE_ID.test(x.file_id)||!checkDim(x.width,x.height))return false;
  return x.file_size===undefined||Number.isSafeInteger(x.file_size)&&x.file_size>0&&x.file_size<=MAX_BYTES;
}
function choose(photos){
  if(!photos||!Number.isSafeInteger(photos.total_count)||photos.total_count<0||!Array.isArray(photos.photos)||photos.photos.length>1)throw Error("upstream");
  if(!photos.total_count||!photos.photos.length)return null;
  const sizes=photos.photos[0];if(!Array.isArray(sizes)||sizes.length>4)throw Error("upstream");
  const valid=sizes.filter(photoCandidate).sort((a,b)=>a.width*a.height-b.width*b.height);
  if(!valid.length)throw Error("upstream");
  return valid.find(p=>Math.max(p.width,p.height)>=320)||valid.at(-1);
}
export function createAvatarHandler(config,fetcher=fetch){
  const {origin,serviceKey,botToken}=config;
  if(!/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(origin)||typeof serviceKey!=="string"||serviceKey.length<32||!TOKEN.test(botToken))throw Error("Invalid avatar config");
  const request=(url,options,signal)=>fetcher(url,{...options,signal,redirect:"error",cache:"no-store"});
  const bot=(method,body,signal)=>request("https://api.telegram.org/bot"+botToken+"/"+method,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)},signal);
  return async req=>{
    const route=new URL(req.url);
    if(req.method!=="GET")return err(405,"method_not_allowed");
    if(route.search||route.hash||!["/functions/v1/telegram-avatar","/telegram-avatar","/"].includes(route.pathname)||req.headers.has("origin"))return err(400,"invalid_request");
    const a=req.headers.get("authorization");
    if(!a?.startsWith("Bearer ")||a.length>8192||!JWT.test(a.slice(7)))return err(401,"unauthorized");
    const signal=AbortSignal.timeout(12000);
    try{
      // Fixed Supabase auth server authenticates this user's JWT; the service key
      // is only the project's API key, never the bearer credential here.
      const userResp=await request(origin+"/auth/v1/user",{headers:{apikey:serviceKey,Authorization:a}},signal);
      if(userResp.status===401||userResp.status===403)return err(401,"unauthorized");
      if(!userResp.ok)return err(503,"unavailable");
      const identity=verifiedTelegram(await asJSON(userResp));
      if(identity.error)return err(403,"identity_unverified");
      if(!identity.telegramId)return response(null,204);

      const rate=await request(origin+"/rest/v1/rpc/focuselle_telegram_avatar_rate",{method:"POST",headers:{apikey:serviceKey,Authorization:"Bearer "+serviceKey,"Content-Type":"application/json"},body:JSON.stringify({uid:identity.uid})},signal);
      if(!rate.ok)return err(503,"unavailable");
      const permitted=await asJSON(rate);
      if(permitted===false)return err(429,"rate_limited");
      if(permitted!==true)return err(503,"unavailable");

      const photos=await bot("getUserProfilePhotos",{user_id:Number(identity.telegramId),offset:0,limit:1},signal);
      if(!photos.ok)return err(502,"avatar_unavailable");
      const result=await asJSON(photos);
      if(result?.ok!==true)return err(502,"avatar_unavailable");
      const selected=choose(result.result);
      if(!selected)return response(null,204);

      const file=await bot("getFile",{file_id:selected.file_id},signal);
      if(!file.ok)return err(502,"avatar_unavailable");
      const info=await asJSON(file);
      if(info?.ok!==true||info.result?.file_id!==selected.file_id||typeof info.result?.file_path!=="string"||!FILE_PATH.test(info.result.file_path)||info.result.file_size!==undefined&&(!Number.isSafeInteger(info.result.file_size)||info.result.file_size<=0||info.result.file_size>MAX_BYTES))return err(502,"avatar_unavailable");
      const image=await request("https://api.telegram.org/file/bot"+botToken+"/"+info.result.file_path,{method:"GET",headers:{Accept:"image/jpeg, image/png, image/webp, application/octet-stream"}},signal);
      if(!image.ok)return err(502,"avatar_unavailable");
      const declared=(image.headers.get("content-type")||"").split(";")[0].trim().toLowerCase();
      if(declared&&!MIME_TYPES.has(declared)&&declared!=="application/octet-stream")return err(502,"avatar_unavailable");
      const data=await bounded(image,MAX_BYTES), format=imageInfo(data);
      if(!format||MIME_TYPES.has(declared)&&declared!==format.mime)return err(502,"avatar_unavailable");
      // File URLs (containing token), original metadata, IDs and bot replies never leave Edge.
      return response(data,200,{"Content-Type":format.mime,"Content-Length":String(data.byteLength)});
    }catch{
      // Do not log errors containing fetch URLs or response bodies; credentials may be embedded.
      return err(502,"avatar_unavailable");
    }
  };
}
