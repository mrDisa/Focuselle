const tokenRe = /^[A-Za-z0-9_-]{43}$/;
const verifierRe = /^[A-Za-z0-9._~-]{43,128}$/;
const safeId = (id) => Number.isSafeInteger(id) && id > 0 && id < 2 ** 52;
const str = (v, re) => typeof v === "string" && re.test(v);
const enc = new TextEncoder();
const b64url = (v) => btoa(String.fromCharCode(...new Uint8Array(v))).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
const hex = (v) => [...new Uint8Array(v)].map(x=>x.toString(16).padStart(2,"0")).join("");
const sha = async v=>hex(await crypto.subtle.digest("SHA-256",enc.encode(v)));
const random = ()=>b64url(crypto.getRandomValues(new Uint8Array(32)));
const pin = ()=>{let n; do {n=crypto.getRandomValues(new Uint32Array(1))[0]} while(n>=4200000000);return String(n%100000000).padStart(8,"0")};
async function equal(a,b) {if(typeof a!=="string"||typeof b!=="string"||a.length>4096||b.length>4096)return false;const [x,y]=await Promise.all([sha(a),sha(b)]);let z=0;for(let i=0;i<x.length;i++)z|=x.charCodeAt(i)^y.charCodeAt(i);return z===0}
const hmac = async (k,v)=>hex(await crypto.subtle.sign("HMAC",await crypto.subtle.importKey("raw",enc.encode(k),{name:"HMAC",hash:"SHA-256"},false,["sign"]),enc.encode(v)));
const baseHeaders={"X-Focuselle-Broker-Revision":"confirm-message-v3","Cache-Control":"no-store","Pragma":"no-cache","X-Content-Type-Options":"nosniff","Referrer-Policy":"no-referrer","X-Frame-Options":"DENY","Content-Security-Policy":"default-src 'none'; frame-ancestors 'none'; base-uri 'none'"};
const response=(body,status=200,h={})=>new Response(body,{status,headers:{...baseHeaders,...h}});
const json=(body,status=200,h={})=>response(JSON.stringify(body),status,{"Content-Type":"application/json; charset=utf-8",...h});
const fault=(error,status=400)=>json({error},status,error==="invalid_client"?{"WWW-Authenticate":'Basic realm="Focuselle"'}:error==="invalid_token"?{"WWW-Authenticate":"Bearer"}:status===429?{"Retry-After":"60"}:{});
const deny=(r)=>r.error?fault(r.error==="rate"?"temporarily_unavailable":r.error,({rate:429,expired:404,not_ready:409,invalid_token:401})[r.error]||400):null;
const params=(p,keys)=>{const a=[...p.keys()];return a.length===keys.length&&keys.every(k=>p.getAll(k).length===1)};
const cookieName="__Secure-focuselle_telegram";
const cookie=(r)=>{const a=(r.headers.get("cookie")||"").split(";").map(v=>v.trim()).filter(v=>v.startsWith(cookieName+"="));const v=a.length===1?a[0].slice(cookieName.length+1):null;return str(v,tokenRe)?v:null};
async function readBody(req,limit=32768) {
  const size=req.headers.get("content-length");if(size!==null&&(!/^\d+$/.test(size)||Number(size)>limit))throw Error("body");
  if(!req.body)throw Error("body");const reader=req.body.getReader(), chunks=[];let total=0;
  try {while(true){const {done,value}=await reader.read();if(done)break;total+=value.length;if(total>limit){await reader.cancel();throw Error("body")}chunks.push(value)}}finally{reader.releaseLock()}
  if(!total)throw Error("body");const all=new Uint8Array(total);let i=0;for(const c of chunks){all.set(c,i);i+=c.length}return new TextDecoder("utf-8",{fatal:true}).decode(all)
}
function profile(u) {
  if(!u||!safeId(u.id)||u.is_bot!==false)return null;
  const id=String(u.id),name=[u.first_name,u.last_name].filter(x=>typeof x==="string").map(x=>x.trim()).join(" ").slice(0,256)||"Telegram";
  return {id:"tg-chat:"+id,sub:"tg-chat:"+id,telegram_id:id,name,...(str(u.username,/^[A-Za-z0-9_]{1,64}$/)?{preferred_username:u.username}:{})};
}
const privateChat=(c,p)=>c?.type==="private"&&safeId(c.id)&&String(c.id)===p.telegram_id;
const send=(uid,text,extra={})=>json({method:"sendMessage",chat_id:Number(uid),text,protect_content:true,...extra});
const answer=(id,text)=>json({method:"answerCallbackQuery",callback_query_id:id,text,show_alert:true});
// Only edit the bot's own authenticated private-chat confirmation message.
// A failed edit cannot prevent the server-side approval or callback response.
export function createConfirmationEditor(botToken,fetcher=fetch){
  if(!str(botToken,/^[0-9]{5,16}:[A-Za-z0-9_-]{20,128}$/))return async()=>{};
  return async(chatId,messageId,status)=>{
    if(!safeId(chatId)||!safeId(messageId)||!["approved","denied"].includes(status))return;
    const text=status==="approved"?"✅ <b>Вход в Focuselle подтверждён</b>\n\nFocuselle завершит авторизацию автоматически. Возвращаться на сайт не нужно.":"<b>Вход отменён</b>\n\nЕсли захотите, начните новый вход в Focuselle.";
    try{
      const r=await fetcher("https://api.telegram.org/bot"+botToken+"/editMessageText",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({chat_id:chatId,message_id:messageId,text,parse_mode:"HTML",reply_markup:{inline_keyboard:[]}}),redirect:"error",cache:"no-store",signal:AbortSignal.timeout(2000)});
      await r.body?.cancel();
    }catch{} // no token-bearing URL or response logs
  };
}
export function createHandler(config,rpc,editConfirmation=async(_chatId,_messageId,_status)=>{}) {
  const {clientId,clientSecret,redirectUri,botName,botId,webhookSecret,pinKey,origin,browserOrigin,browserPage,path}=config;
  if(!str(clientId,/^[A-Za-z0-9._~-]{1,128}$/)||!str(clientSecret,/^[A-Za-z0-9_-]{32,256}$/)||!str(webhookSecret,/^[A-Za-z0-9_-]{32,256}$/)||!str(pinKey,/^[A-Za-z0-9_-]{32,256}$/)||new Set([clientSecret,webhookSecret,pinKey]).size!==3||!str(botName,/^[A-Za-z0-9_]{5,32}$/)||!safeId(botId)||!str(origin,/^https:\/\/[a-z0-9]{20}\.supabase\.co$/)||!str(browserOrigin,/^https:\/\/[a-z0-9](?:[a-z0-9.-]{1,250})[a-z0-9]$/)||browserOrigin===origin||redirectUri!==origin+"/auth/v1/callback"||path!=="/functions/v1/telegram-broker")throw Error("Invalid broker config");
  let staticPage = null;
  if(browserPage){
    staticPage=new URL(browserPage);
    if(staticPage.origin!==browserOrigin||staticPage.protocol!=="https:"||staticPage.username||staticPage.password||staticPage.search||staticPage.hash||!staticPage.pathname.endsWith(".html"))throw Error("Invalid static browser page");
  }
  const cors={"Access-Control-Allow-Origin":browserOrigin,"Vary":"Origin","Access-Control-Allow-Headers":"Authorization, X-Focuselle-CSRF","Access-Control-Allow-Methods":"GET, POST, OPTIONS"};
  const setCookie=(value,ttl)=>cookieName+"="+value+"; Path="+path+"/; Secure; HttpOnly; SameSite=Lax; Max-Age="+ttl;
  return async req=>{
    try {
      const url=new URL(req.url);
      // Supabase's gateway may forward either public full prefix or function-relative path.
      // Never derive redirects or link origins from incoming headers.
      if(url.href.length>8192||url.hash)return fault("invalid_request");
      const route=url.pathname.startsWith(path+"/")?url.pathname.slice(path.length):url.pathname.startsWith("/telegram-broker/")?url.pathname.slice("/telegram-broker".length):url.pathname;
      const auth=req.headers.get("authorization");
      if(req.method==="GET"&&route==="/authorize"){
        const p=url.searchParams;
        // Hosted Supabase forwards the native redirect_to as an extra provider parameter.
        // Accept only documented app callbacks, once, and never use them as our redirect.
        const allowed=["client_id","redirect_uri","response_type","scope","state","code_challenge","code_challenge_method"];
        if(p.has("redirect_to")){
          if(p.getAll("redirect_to").length!==1||!["dev.focuselle.auth://signin/callback","https://mrdisa.github.io/Focuselle/mobile/"].includes(p.get("redirect_to")))return fault("invalid_request");
          allowed.push("redirect_to");
        }
        if(!params(p,allowed)||p.get("client_id")!==clientId||p.get("redirect_uri")!==redirectUri||p.get("response_type")!=="code"||p.get("scope")!=="profile"||p.get("code_challenge_method")!=="S256"||!str(p.get("code_challenge"),tokenRe)||!str(p.get("state"),/^[A-Za-z0-9._~-]{1,4096}$/))return fault("invalid_request");
        const id=random(),browser=random(),start=random(),code=pin(),nonce=random(),csrf=await hmac(pinKey,"csrf:"+browser);
        const r=await rpc("authorize",{id,browser_hash:await sha(browser),start_hash:await sha(start),pin_hash:await hmac(pinKey,"pin:"+code),state:p.get("state"),client_id:clientId,redirect_uri:redirectUri,challenge:p.get("code_challenge")});
        if(r.error)return deny(r);
        if(staticPage){
          const dest=new URL(staticPage.href);
          // Fragment is not transmitted to hosting service; static page strips before network.
          dest.hash=new URLSearchParams({browser,start,pin:code,csrf,api:origin+path,bot:botName}).toString();
          return response(null,303,{"Location":dest.href});
        }
        const page=`<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Войти в Focuselle</title><style nonce="${nonce}">*{box-sizing:border-box}body{margin:0;background:#f5f5f5;color:#181818;font-family:system-ui;min-height:100vh;display:grid;place-items:center;padding:18px}main{max-width:480px;background:#fff;border-radius:26px;padding:32px;text-align:center}p{line-height:1.55;color:#555}a{display:block;background:#111;color:white;border-radius:16px;padding:15px;text-decoration:none;font-weight:600}code{display:block;font:600 26px ui-monospace,monospace;letter-spacing:4px;margin:20px}</style><main><h1>Войти в Focuselle</h1><p>Откройте личный чат бота, нажмите Start, отправьте <b>свой</b> код из этого окна и подтвердите вход.</p><code>${code}</code><a href="https://t.me/${botName}?start=${start}" target="_blank" rel="noopener noreferrer">Открыть Telegram</a><p id="status" role="status">Ожидаем подтверждение (до 5 минут)</p><small>Не сообщайте код другим людям. Подтверждайте только вход, начатый вами.</small></main><script nonce="${nonce}">let n=0;async function poll(){if(++n>150)return;try{let r=await fetch("${path}/status",{credentials:"same-origin",cache:"no-store"});if(r.status===404){document.getElementById("status").textContent="Запрос истёк. Начните заново.";return}if(r.ok){let j=await r.json();if(j.status==="approved"||j.status==="denied"){let f=await fetch("${path}/finish",{method:"POST",headers:{"X-Focuselle-CSRF":"${csrf}"},credentials:"same-origin"});if(f.ok){let v=await f.json();location.replace(v.redirect);return}}if(j.status==="finished")return}}catch(e){}setTimeout(poll,2000)}poll()</script></html>`;
        return response(page,200,{"Content-Type":"text/html; charset=utf-8","Set-Cookie":setCookie(browser,300),"Content-Security-Policy":`default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'`});
      }
      if(url.search)return fault("invalid_request");
      if(staticPage&&req.method==="OPTIONS"&&["/status","/finish"].includes(route)){
        if(req.headers.get("origin")!==browserOrigin)return fault("forbidden",403);
        return response(null,204,cors);
      }
      if((route==="/status"&&req.method==="GET")||(route==="/finish"&&req.method==="POST")){
        if(staticPage&&req.headers.get("origin")!==browserOrigin)return fault("forbidden",403);
        const browser=staticPage?(auth?.startsWith("Bearer ")&&str(auth.slice(7),tokenRe)?auth.slice(7):null):cookie(req);
        if(!browser)return fault("expired",404);
        const wrap=(r)=>{if(!staticPage)return r;const headers=new Headers(r.headers);for(const [k,v] of Object.entries(cors))headers.set(k,v);return new Response(r.body,{status:r.status,headers})};
        if(route==="/status"){
          const r=await rpc("status",{browser_hash:await sha(browser)});return wrap(deny(r)||json(r));
        }
        if(req.headers.get("origin")!==browserOrigin||!(await equal(req.headers.get("x-focuselle-csrf"),await hmac(pinKey,"csrf:"+browser))))return wrap(fault("forbidden",403));
        const code=random(),r=await rpc("finish",{browser_hash:await sha(browser),code_hash:await sha(code)});if(r.error)return wrap(deny(r));
        if(r.redirect_uri!==redirectUri||!str(r.state,/^[A-Za-z0-9._~-]{1,4096}$/)||!["denied","issued"].includes(r.status))return fault("server_error",503);
        const target=new URL(redirectUri);target.searchParams.set("state",r.state);if(r.status==="denied")target.searchParams.set("error","access_denied");else target.searchParams.set("code",code);
        return wrap(json({redirect:target.href},200,staticPage?{}:{"Set-Cookie":setCookie("",0)}));
      }
      if(route==="/token"&&req.method==="POST"){
        if(req.headers.has("origin")||req.headers.get("content-type")?.split(";")[0]!=="application/x-www-form-urlencoded")return fault("invalid_request");
        const p=new URLSearchParams(await readBody(req,8192));let cid,secret;
        if(auth){if(!auth.startsWith("Basic ")||p.has("client_id")||p.has("client_secret"))return fault("invalid_client",401);try{const a=atob(auth.slice(6)),i=a.indexOf(":");if(i<1)return fault("invalid_client",401);cid=a.slice(0,i);secret=a.slice(i+1)}catch{return fault("invalid_client",401)}}
        else {if(p.getAll("client_id").length!==1||p.getAll("client_secret").length!==1)return fault("invalid_client",401);cid=p.get("client_id");secret=p.get("client_secret");p.delete("client_id");p.delete("client_secret")}
        if(!(await equal(cid,clientId))||!(await equal(secret,clientSecret)))return fault("invalid_client",401);
        if(!params(p,["grant_type","code","redirect_uri","code_verifier"])||p.get("grant_type")!=="authorization_code"||p.get("redirect_uri")!==redirectUri||!str(p.get("code"),tokenRe)||!str(p.get("code_verifier"),verifierRe))return fault("invalid_grant");
        const access=random(),r=await rpc("token",{code_hash:await sha(p.get("code")),client_id:clientId,redirect_uri:redirectUri,challenge:b64url(await crypto.subtle.digest("SHA-256",enc.encode(p.get("code_verifier")))),token_hash:await sha(access)});
        return deny(r)||json({access_token:access,token_type:"Bearer",expires_in:60,scope:"profile"});
      }
      if(route==="/userinfo"&&req.method==="GET"){
        if(!auth?.startsWith("Bearer ")||!str(auth.slice(7),tokenRe))return fault("invalid_token",401);
        const r=await rpc("userinfo",{token_hash:await sha(auth.slice(7))});return deny(r)||json(r.profile);
      }
      if(route==="/webhook"&&req.method==="POST"){
        if(req.headers.has("origin")||!(await equal(req.headers.get("x-telegram-bot-api-secret-token"),webhookSecret)))return fault("forbidden",403);
        if(req.headers.get("content-type")?.split(";")[0]!=="application/json")return fault("invalid_request");
        const u=JSON.parse(await readBody(req));if(!u||!safeId(u.update_id))return fault("invalid_request");
        const m=u.message,cb=u.callback_query;
        if(m&&!cb){
          const p=profile(m.from);if(!p||!privateChat(m.chat,p)||typeof m.text!=="string"||m.text.length>256)return json({});
          const start=/^\/start ([A-Za-z0-9_-]{43})$/.exec(m.text),code=/^(?:\/confirm )?([0-9]{8})$/.exec(m.text.trim());
          if(start){
            const r=await rpc("webhook",{action:"start",update_id:u.update_id,telegram_id:p.telegram_id,profile:p,start_hash:await sha(start[1])});
            if(r.status==="duplicate"||r.error==="rate")return json({});
            return r.status==="claimed"?send(p.telegram_id,"<b>Вход в Focuselle</b>\n\nОтправьте 8 цифр с экрана приложения.\nКод действует 5 минут.\n\nНе передавайте его другим людям.",{parse_mode:"HTML",reply_markup:{force_reply:true,input_field_placeholder:"8 цифр из Focuselle"}}):send(p.telegram_id,r.status==="busy"?"У вас уже есть незавершённый вход. Дождитесь окончания запроса.":"Запрос недействителен. Начните вход заново.");
          }
          if(code){
            const c=random(),r=await rpc("webhook",{action:"pin",update_id:u.update_id,telegram_id:p.telegram_id,pin_hash:await hmac(pinKey,"pin:"+code[1]),confirm_hash:await sha(c)});
            if(r.status==="duplicate"||r.error==="rate")return json({});
            return r.status==="paired"?send(p.telegram_id,"<b>Код подтверждён</b>\n\nВы входите в Focuselle на Mac. Подтвердите вход, только если начали его сами.",{parse_mode:"HTML",reply_markup:{inline_keyboard:[[{text:"Подтвердить вход",callback_data:"ok:"+c}],[{text:"Отменить",callback_data:"no:"+c}]]}}):r.status==="wrong_pin"?send(p.telegram_id,"<b>Код не совпал</b>\n\nПроверьте 8 цифр на экране Focuselle и попробуйте ещё раз.",{parse_mode:"HTML",reply_markup:{force_reply:true,input_field_placeholder:"8 цифр из Focuselle"}}):send(p.telegram_id,r.status==="denied"?"Запрос отменён.":"Активного запроса нет.");
          }
        }
        if(cb&&!m){
          const p=profile(cb.from),data=typeof cb.data==="string"?/^(ok|no):([A-Za-z0-9_-]{43})$/.exec(cb.data):null;
          if(!p||!privateChat(cb.message?.chat,p)||cb.message?.from?.id!==botId||cb.message?.from?.is_bot!==true||!str(cb.id,/^[A-Za-z0-9_-]{1,128}$/)||!data)return json({});
          const r=await rpc("webhook",{action:data[1]==="ok"?"approve":"deny",update_id:u.update_id,telegram_id:p.telegram_id,profile:p,confirm_hash:await sha(data[2])});
          if(r.status==="duplicate"||r.error==="rate")return json({});
          if((r.status==="approved"||r.status==="denied")&&safeId(cb.message?.message_id)){
            try{await editConfirmation(Number(p.telegram_id),cb.message.message_id,r.status)}catch{}
          }
          return answer(cb.id,r.status==="approved"?"Вход подтверждён. Focuselle завершит его автоматически.":r.status==="denied"?"Вход отменён.":"Запрос недействителен.");
        }
        return json({});
      }
      return fault("not_found",404);
    }catch(error){return fault(error instanceof SyntaxError||error.message==="body"?"invalid_request":"temporarily_unavailable",error instanceof SyntaxError||error.message==="body"?400:503)}
  };
}
