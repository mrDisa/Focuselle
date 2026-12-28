"""Local integration proof: Telegram chat -> OAuth2 broker -> Supabase (future).

No network beyond loopback. A Telegram webhook reply is a Bot API method payload;
this module never needs a bot token. Never expose the development HTTP server.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import html
import json
import re
import secrets
import sqlite3
import time
from contextlib import contextmanager
from dataclasses import dataclass
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlsplit

FLOW_TTL = 300
CODE_TTL = 60
TOKEN_TTL = 60
MAX_PIN_ATTEMPTS = 5
COOKIE = 'focuselle_broker_dev'
TOKEN_RE = re.compile(r'[A-Za-z0-9_-]{43}\Z')
VERIFIER_RE = re.compile(r'[A-Za-z0-9._~-]{43,128}\Z')
STATE_RE = re.compile(r'[A-Za-z0-9._~-]{1,4096}\Z')


def random_token():
    return secrets.token_urlsafe(32)


def digest(value):
    return hashlib.sha256(value.encode('ascii')).hexdigest()


def pkce(verifier):
    return base64.urlsafe_b64encode(hashlib.sha256(verifier.encode('ascii')).digest()).decode('ascii').rstrip('=')


def same(a, b):
    return isinstance(a, str) and isinstance(b, str) and hmac.compare_digest(a.encode(), b.encode())


class Fault(Exception):
    def __init__(self, status=400, error='invalid_request'):
        self.status, self.error = status, error


@dataclass(frozen=True)
class Config:
    client_id: str
    client_secret: str
    redirect_uri: str
    bot_username: str
    bot_id: int
    webhook_secret: str
    pin_key: bytes

    def __post_init__(self):
        u = urlsplit(self.redirect_uri)
        if not (u.scheme == 'https' and re.fullmatch(r'[a-z0-9]{20}\.supabase\.co', u.netloc)
                and u.path == '/auth/v1/callback' and not u.query and not u.fragment):
            raise ValueError('pin the exact Supabase project HTTPS callback')
        if not re.fullmatch(r'[A-Za-z0-9_]{5,32}', self.bot_username) or not valid_id(self.bot_id):
            raise ValueError('invalid bot identity')
        if not re.fullmatch(r'[A-Za-z0-9._~-]{1,128}', self.client_id) or len(self.client_secret) < 32 or not re.fullmatch(r'[A-Za-z0-9_-]{32,256}', self.webhook_secret) or len(self.pin_key) < 32:
            raise ValueError('use separate random secrets')


def valid_id(v):
    return type(v) is int and 0 < v < 2**52


def telegram_profile(obj):
    if not isinstance(obj, dict) or not valid_id(obj.get('id')) or obj.get('is_bot') is not False:
        return None
    uid = str(obj['id'])
    first = obj.get('first_name') if isinstance(obj.get('first_name'), str) else ''
    last = obj.get('last_name') if isinstance(obj.get('last_name'), str) else ''
    name = ' '.join((first.strip(), last.strip())).strip()[:256] or 'Telegram'
    # The independent provider has its own identity namespace. Never use username as identity.
    profile = {'sub': 'tg-chat:' + uid, 'id': 'tg-chat:' + uid, 'telegram_id': uid, 'name': name}
    if isinstance(obj.get('username'), str) and re.fullmatch(r'[A-Za-z0-9_]{1,64}', obj['username']):
        profile['preferred_username'] = obj['username']
    return profile


class Broker:
    def __init__(self, database, config, now=time.time):
        self.database, self.config, self.now = database, config, now
        with self.transaction() as con:
            con.executescript('''
            CREATE TABLE IF NOT EXISTS flows (
                id TEXT PRIMARY KEY, browser_hash TEXT UNIQUE NOT NULL, start_hash TEXT UNIQUE NOT NULL,
                pin_hash TEXT NOT NULL, state TEXT NOT NULL, client_id TEXT NOT NULL, redirect_uri TEXT NOT NULL,
                challenge TEXT NOT NULL, scope TEXT NOT NULL, expires INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending', telegram_id TEXT, profile TEXT, attempts INTEGER NOT NULL DEFAULT 0,
                confirm_hash TEXT UNIQUE, code_hash TEXT UNIQUE, code_expires INTEGER
            );
            CREATE TABLE IF NOT EXISTS access_tokens (hash TEXT PRIMARY KEY, profile TEXT NOT NULL, expires INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS seen_updates (update_id INTEGER PRIMARY KEY, expires INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS rate (bucket TEXT NOT NULL, window INTEGER NOT NULL, count INTEGER NOT NULL, PRIMARY KEY(bucket,window));
            ''')

    @contextmanager
    def transaction(self):
        con = sqlite3.connect(self.database, timeout=5, isolation_level=None)
        con.row_factory = sqlite3.Row
        try:
            con.execute('BEGIN IMMEDIATE')
            yield con
            if con.in_transaction:
                con.commit()
        except BaseException:
            if con.in_transaction:
                con.rollback()
            raise
        finally:
            con.close()

    def tick(self):
        return int(self.now())

    def pin_hash(self, flow_id, pin):
        return hmac.new(self.config.pin_key, (flow_id + ':' + pin).encode('ascii'), hashlib.sha256).hexdigest()

    def clean(self, con, now):
        con.execute('DELETE FROM flows WHERE expires <= ?', (now,))
        con.execute('DELETE FROM access_tokens WHERE expires <= ?', (now,))
        con.execute('DELETE FROM seen_updates WHERE expires <= ?', (now,))
        con.execute('DELETE FROM rate WHERE window < ?', (now//60 - 1,))

    def rate(self, bucket, limit):
        # Fixed, bounded time buckets. Global by endpoint: a conservative local PoC.
        now = self.tick()
        with self.transaction() as con:
            self.clean(con, now)
            con.execute('INSERT INTO rate VALUES(?,?,1) ON CONFLICT(bucket,window) DO UPDATE SET count=count+1', (bucket, now//60))
            count = con.execute('SELECT count FROM rate WHERE bucket=? AND window=?', (bucket, now//60)).fetchone()[0]
        if count > limit:
            raise Fault(429, 'temporarily_unavailable')

    def authorize(self, p):
        self.rate('authorize', 20)
        if set(p) != {'client_id','redirect_uri','response_type','scope','state','code_challenge','code_challenge_method'}:
            raise Fault()
        if not (p['client_id'] == self.config.client_id and p['redirect_uri'] == self.config.redirect_uri
                and p['response_type'] == 'code' and p['code_challenge_method'] == 'S256'
                and TOKEN_RE.fullmatch(p['code_challenge']) and STATE_RE.fullmatch(p['state'])
                and set(p['scope'].split()) == {'profile'}):
            raise Fault()
        flow_id, browser, start = random_token(), random_token(), random_token()
        pin = f'{secrets.randbelow(10**8):08d}'
        now = self.tick()
        with self.transaction() as con:
            self.clean(con, now)
            con.execute('INSERT INTO flows(id,browser_hash,start_hash,pin_hash,state,client_id,redirect_uri,challenge,scope,expires) VALUES (?,?,?,?,?,?,?,?,?,?)',
                        (flow_id,digest(browser),digest(start),self.pin_hash(flow_id,pin),p['state'],p['client_id'],p['redirect_uri'],p['code_challenge'],'profile',now+FLOW_TTL))
        return browser, start, pin

    def browser_row(self, con, browser, now):
        if not isinstance(browser, str) or not TOKEN_RE.fullmatch(browser):
            return None
        return con.execute('SELECT * FROM flows WHERE browser_hash=? AND expires>?', (digest(browser),now)).fetchone()

    def status(self, browser):
        self.rate('status', 600)
        with self.transaction() as con:
            row = self.browser_row(con,browser,self.tick())
            if not row:
                raise Fault(404, 'expired')
            return {'status': row['status'] if row['status'] in {'approved','denied'} else 'pending' if row['status'] in {'pending','claimed','paired'} else 'finished'}

    def finish(self, browser):
        self.rate('finish', 40)
        now = self.tick()
        with self.transaction() as con:
            row = self.browser_row(con,browser,now)
            if not row or row['status'] not in {'approved','denied'}:
                raise Fault(409, 'not_ready')
            if row['status'] == 'denied':
                con.execute("UPDATE flows SET status='finished' WHERE id=?", (row['id'],))
                return row['redirect_uri'] + '?' + urlencode({'error':'access_denied','state':row['state']})
            code = random_token()
            con.execute("UPDATE flows SET status='issued', code_hash=?, code_expires=? WHERE id=?", (digest(code),min(now+CODE_TTL,row['expires']),row['id']))
            return row['redirect_uri'] + '?' + urlencode({'code':code,'state':row['state']})

    def token(self,p,auth):
        self.rate('token', 60)
        # OAuth2 token request allows client_secret_basic OR client_secret_post, never both.
        if auth is not None:
            if not auth.startswith('Basic ') or 'client_id' in p or 'client_secret' in p:
                raise Fault(401, 'invalid_client')
            try:
                client, secret = base64.b64decode(auth[6:],validate=True).decode('utf-8').split(':',1)
            except (ValueError, UnicodeError):
                raise Fault(401,'invalid_client') from None
        else:
            p = dict(p)
            client, secret = p.pop('client_id',None), p.pop('client_secret',None)
        if not same(client,self.config.client_id) or not same(secret,self.config.client_secret):
            raise Fault(401,'invalid_client')
        if set(p) != {'grant_type','code','redirect_uri','code_verifier'} or p['grant_type'] != 'authorization_code' or not TOKEN_RE.fullmatch(p['code']) or not VERIFIER_RE.fullmatch(p['code_verifier']):
            raise Fault(400,'invalid_grant')
        now = self.tick()
        with self.transaction() as con:
            row = con.execute("SELECT * FROM flows WHERE code_hash=? AND status='issued' AND code_expires>? AND expires>?",(digest(p['code']),now,now)).fetchone()
            if not row or row['client_id'] != client or row['redirect_uri'] != p['redirect_uri'] or not same(pkce(p['code_verifier']),row['challenge']):
                raise Fault(400,'invalid_grant')
            token = random_token()
            con.execute("UPDATE flows SET status='finished', profile=NULL, pin_hash='', confirm_hash=NULL, code_hash=NULL WHERE id=?",(row['id'],))
            con.execute('INSERT INTO access_tokens VALUES(?,?,?)',(digest(token),row['profile'],now+TOKEN_TTL))
            return {'access_token':token,'token_type':'Bearer','expires_in':TOKEN_TTL,'scope':'profile'}

    def userinfo(self, auth):
        self.rate('userinfo',120)
        if not isinstance(auth,str) or not auth.startswith('Bearer ') or not TOKEN_RE.fullmatch(auth[7:]):
            raise Fault(401,'invalid_token')
        with self.transaction() as con:
            row = con.execute('SELECT profile FROM access_tokens WHERE hash=? AND expires>?',(digest(auth[7:]),self.tick())).fetchone()
            if not row:
                raise Fault(401,'invalid_token')
            return json.loads(row['profile'])

    def webhook(self, update, secret):
        if not same(secret,self.config.webhook_secret):
            raise Fault(403,'forbidden')
        self.rate('webhook', 240)
        if not isinstance(update,dict) or not valid_id(update.get('update_id')):
            raise Fault()
        now = self.tick()
        with self.transaction() as con:
            self.clean(con,now)
            if not con.execute('INSERT OR IGNORE INTO seen_updates VALUES(?,?)',(update['update_id'],now+FLOW_TTL*2)).rowcount:
                return {}
            msg = update.get('message')
            cb = update.get('callback_query')
            if isinstance(msg,dict) and cb is None:
                profile = telegram_profile(msg.get('from'))
                chat = msg.get('chat')
                if not profile or not isinstance(chat,dict) or chat.get('type') != 'private' or not valid_id(chat.get('id')) or str(chat['id']) != profile['telegram_id']:
                    return {}
                command = msg.get('text')
                if not isinstance(command,str) or len(command)>256:
                    return {}
                uid = profile['telegram_id']
                start = re.fullmatch(r'/start ([A-Za-z0-9_-]{43})',command)
                if start:
                    row = con.execute("SELECT * FROM flows WHERE start_hash=? AND expires>? AND status='pending'",(digest(start[1]),now)).fetchone()
                    if not row:
                        return send(uid,'Запрос недействителен или уже использован. Начните вход в Focuselle заново.')
                    if con.execute("SELECT 1 FROM flows WHERE telegram_id=? AND status IN ('claimed','paired') AND expires>?",(uid,now)).fetchone():
                        return send(uid,'У вас уже есть незавершённый вход. Используйте его или дождитесь истечения запроса.')
                    con.execute("UPDATE flows SET status='claimed', telegram_id=?, profile=? WHERE id=?",(uid,json.dumps(profile),row['id']))
                    return send(uid,'Вход в Focuselle. Введите восьмизначный код из окна входа командой /confirm 12345678 (только ваш код). Если вы не начинали вход сами, ничего не подтверждайте.')
                pin = re.fullmatch(r'/confirm ([0-9]{8})',command)
                if pin:
                    row = con.execute("SELECT * FROM flows WHERE telegram_id=? AND status='claimed' AND expires>?",(uid,now)).fetchone()
                    if not row:
                        return send(uid,'Активного запроса нет. Начните вход в Focuselle.')
                    if not same(self.pin_hash(row['id'],pin[1]),row['pin_hash']):
                        attempts = row['attempts']+1
                        con.execute('UPDATE flows SET attempts=?, status=? WHERE id=?',(attempts,'denied' if attempts>=MAX_PIN_ATTEMPTS else 'claimed',row['id']))
                        return send(uid,'Код неверный или запрос истёк.' if attempts<MAX_PIN_ATTEMPTS else 'Запрос отменён. Начните вход заново.')
                    confirm = random_token()
                    con.execute("UPDATE flows SET status='paired', confirm_hash=? WHERE id=?",(digest(confirm),row['id']))
                    reply = send(uid,'Код совпал. Подтвердите вход в Focuselle только если вы сами его начали.')
                    reply['reply_markup']={'inline_keyboard':[[{'text':'Подтвердить вход','callback_data':'ok:'+confirm},{'text':'Отмена','callback_data':'no:'+confirm}]]}
                    return reply
                return {}
            if isinstance(cb,dict) and msg is None:
                profile = telegram_profile(cb.get('from'))
                message = cb.get('message')
                chat = message.get('chat') if isinstance(message,dict) else None
                sender = message.get('from') if isinstance(message,dict) else None
                callback_id = cb.get('id')
                if not profile or not isinstance(chat,dict) or chat.get('type')!='private' or not valid_id(chat.get('id')) or str(chat['id'])!=profile['telegram_id'] or not isinstance(sender,dict) or sender.get('id')!=self.config.bot_id or sender.get('is_bot') is not True or not isinstance(callback_id,str) or not 1<=len(callback_id)<=128:
                    return {}
                data = cb.get('data')
                match = re.fullmatch(r'(ok|no):([A-Za-z0-9_-]{43})',data) if isinstance(data,str) else None
                if not match:
                    return {}
                row = con.execute("SELECT * FROM flows WHERE confirm_hash=? AND telegram_id=? AND status='paired' AND expires>?",(digest(match[2]),profile['telegram_id'],now)).fetchone()
                if not row:
                    return answer(callback_id,'Запрос недействителен или уже завершён.')
                approved = match[1]=='ok'
                con.execute('UPDATE flows SET status=?, confirm_hash=NULL WHERE id=?',('approved' if approved else 'denied',row['id']))
                return answer(callback_id,'Вход подтверждён. Вернитесь в окно Focuselle.' if approved else 'Вход отменён.')
            return {}


def send(uid,text):
    # Telegram accepts a Bot API method as a webhook response. No outbound token needed here.
    return {'method':'sendMessage','chat_id':int(uid),'text':text,'protect_content':True}


def answer(callback_id,text):
    return {'method':'answerCallbackQuery','callback_query_id':callback_id,'text':text,'show_alert':True}


def parameters(query):
    try:
        parsed = parse_qs(query,strict_parsing=True,keep_blank_values=True,max_num_fields=12)
    except ValueError:
        raise Fault() from None
    if any(len(v)!=1 for v in parsed.values()):
        raise Fault()
    return {k:v[0] for k,v in parsed.items()}


def page(config,start,pin,nonce):
    href = html.escape('https://t.me/'+config.bot_username+'?start='+start,quote=True)
    return f'''<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Войти в Focuselle</title><style nonce="{nonce}">
    *{{box-sizing:border-box}}body{{margin:0;background:#f5f5f5;color:#171717;font-family:system-ui;min-height:100vh;display:grid;place-items:center;padding:18px}}main{{max-width:480px;background:#fff;border-radius:26px;padding:32px;text-align:center}}h1{{font-size:30px}}p{{line-height:1.55;color:#555}}a{{display:block;background:#111;color:white;border-radius:16px;padding:15px;text-decoration:none;font-weight:600}}code{{display:block;font:600 26px ui-monospace,monospace;letter-spacing:4px;margin:20px}}small{{color:#666}}</style>
    <main><h1>Войти в Focuselle</h1><p>Откройте личный чат бота, нажмите Start, отправьте <b>свой</b> код из этого окна и подтвердите вход.</p><code id="pin">{pin}</code><a href="{href}" target="_blank" rel="noopener noreferrer">Открыть Telegram</a><p id="status" role="status">Ожидаем подтверждение (до 5 минут)</p><small>Не сообщайте код другим людям. Подтверждайте только вход, начатый вами.</small></main>
    <script nonce="{nonce}">let n=0;async function poll(){{if(++n>150)return;try{{let r=await fetch('/status',{{credentials:'same-origin',cache:'no-store'}});if(r.status===404){{document.getElementById('status').textContent='Запрос истёк. Начните заново.';return}}if(r.ok){{let j=await r.json();if(j.status==='approved'||j.status==='denied'){{location.replace('/finish');return}}if(j.status==='finished')return}}}}catch(e){{}}setTimeout(poll,2000)}}poll()</script></html>'''


def make_server(broker,port=0):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self,*_):
            pass  # request URI, form, cookies, headers and Telegram records are never logged
        def setup(self):
            super().setup()
            self.connection.settimeout(8)
        def send_bytes(self,status,body=b'',content='application/json; charset=utf-8',headers=None):
            self.send_response(status)
            self.send_header('Content-Type',content)
            self.send_header('Content-Length',str(len(body)))
            self.send_header('Cache-Control','no-store')
            self.send_header('Pragma','no-cache')
            self.send_header('X-Content-Type-Options','nosniff')
            self.send_header('Referrer-Policy','no-referrer')
            self.send_header('X-Frame-Options','DENY')
            self.send_header('Connection','close')
            self.send_header('Content-Security-Policy',"default-src 'none'; frame-ancestors 'none'; base-uri 'none'" if not headers or 'Content-Security-Policy' not in headers else headers.pop('Content-Security-Policy'))
            for k,v in (headers or {}).items(): self.send_header(k,v)
            self.end_headers(); self.wfile.write(body); self.close_connection=True
        def js(self,status,obj,headers=None):
            self.send_bytes(status,json.dumps(obj,separators=(',',':'),ensure_ascii=False).encode(),headers=headers)
        def browser(self):
            try:
                cookie=SimpleCookie(self.headers.get('Cookie',''))
                return cookie[COOKIE].value if COOKIE in cookie else None
            except (ValueError,KeyError):
                return None
        def dispatch(self):
            try:
                if self.headers.get('Host') != f'127.0.0.1:{self.server.server_port}':
                    raise Fault(403,'forbidden')
                # This development listener is loopback-only; ignore forged forwarded headers.
                u=urlsplit(self.path)
                if u.scheme or u.netloc or u.fragment or len(self.path)>8192: raise Fault()
                if self.command=='GET':
                    if u.path=='/authorize':
                        browser,start,pin=broker.authorize(parameters(u.query)); nonce=random_token()
                        self.send_bytes(200,page(broker.config,start,pin,nonce).encode(),'text/html; charset=utf-8',{
                            'Set-Cookie':f'{COOKIE}={browser}; Path=/; HttpOnly; SameSite=Strict; Max-Age={FLOW_TTL}',
                            'Content-Security-Policy':f"default-src 'none'; script-src 'nonce-{nonce}'; style-src 'nonce-{nonce}'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"})
                        return
                    if u.query: raise Fault()
                    if u.path=='/status': self.js(200,broker.status(self.browser()));return
                    if u.path=='/finish':
                        self.send_bytes(303,headers={'Location':broker.finish(self.browser()),'Set-Cookie':f'{COOKIE}=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0'});return
                    if u.path=='/userinfo': self.js(200,broker.userinfo(self.headers.get('Authorization')));return
                elif self.command=='POST' and not u.query and u.path in ('/token','/webhook'):
                    if self.headers.get('Origin') or self.headers.get('Transfer-Encoding'): raise Fault(403,'forbidden')
                    size=int(self.headers.get('Content-Length','0'))
                    if not 0<size<=32768: raise Fault(413,'invalid_request')
                    if u.path=='/webhook' and not same(self.headers.get('X-Telegram-Bot-Api-Secret-Token'),broker.config.webhook_secret): raise Fault(403,'forbidden')
                    raw=self.rfile.read(size)
                    if u.path=='/token' and self.headers.get_content_type()=='application/x-www-form-urlencoded':
                        self.js(200,broker.token(parameters(raw.decode('utf-8')),self.headers.get('Authorization')));return
                    if u.path=='/webhook' and self.headers.get_content_type()=='application/json':
                        self.js(200,broker.webhook(json.loads(raw),self.headers.get('X-Telegram-Bot-Api-Secret-Token')));return
                    raise Fault(415,'invalid_request')
                raise Fault(404,'not_found')
            except Fault as e:
                challenge = 'Basic realm="Focuselle Telegram broker"' if e.error == 'invalid_client' else 'Bearer' if e.error == 'invalid_token' else None
                self.js(e.status,{'error':e.error},{'WWW-Authenticate':challenge} if challenge else None)
            except (ValueError,UnicodeError,TypeError,TimeoutError): self.js(400,{'error':'invalid_request'})
            except sqlite3.Error: self.js(503,{'error':'temporarily_unavailable'})
        do_GET=dispatch
        do_POST=dispatch
    return ThreadingHTTPServer(('127.0.0.1',port),Handler)
