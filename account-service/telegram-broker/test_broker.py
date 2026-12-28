import base64
import concurrent.futures
import http.client
import json
from pathlib import Path
import re
import sqlite3
import tempfile
import threading
import unittest
from urllib.parse import parse_qs, urlencode, urlsplit
from broker import Broker, Config, FLOW_TTL, CODE_TTL, TOKEN_TTL, pkce, make_server


class HTTPFlow(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = Path(self.tmp.name) / 'fake.sqlite'
        self.now = 1800000000
        self.config = Config('test-client','test-secret-but-not-an-actual-secret-'+'x'*16,
                             'https://abcdefghijklmnopqrst.supabase.co/auth/v1/callback',
                             'FocuselleTestBot', 123400, 'w'*43, b'p'*32)
        self.broker = Broker(self.path, self.config, now=lambda:self.now)
        self.server = make_server(self.broker)
        self.thread = threading.Thread(target=self.server.serve_forever,daemon=True); self.thread.start()
        self.port = self.server.server_port
        self.update_id = 100
        self.verifier = 'a'*43
        self.defaults={'client_id':self.config.client_id,'redirect_uri':self.config.redirect_uri,'response_type':'code',
                       'scope':'profile','state':'outer-supabase-state','code_challenge':pkce(self.verifier),'code_challenge_method':'S256'}

    def tearDown(self):
        self.server.shutdown(); self.server.server_close(); self.thread.join(); self.tmp.cleanup()

    def req(self, method, path, body=None, headers=None):
        conn = http.client.HTTPConnection('127.0.0.1',self.port,timeout=5)
        try:
            conn.request(method,path,body,headers or {})
            r=conn.getresponse(); raw=r.read(); h=dict(r.getheaders())
            data=json.loads(raw) if raw and h['Content-Type'].startswith('application/json') else raw.decode()
            self.assertEqual(h['Cache-Control'],'no-store')
            return r.status,h,data
        finally: conn.close()

    def authorize(self, **kw):
        return self.req('GET','/authorize?'+urlencode(self.defaults|kw))

    def open_flow(self):
        code,header,body=self.authorize(); self.assertEqual(code,200)
        cookie=header['Set-Cookie'].split(';')[0]
        self.assertIn('HttpOnly',header['Set-Cookie']); self.assertIn('SameSite=Strict',header['Set-Cookie'])
        self.assertIn("frame-ancestors 'none'",header['Content-Security-Policy'])
        start=re.search(r'start=([A-Za-z0-9_-]{43})',body).group(1)
        pin=re.search(r'id="pin">([0-9]{8})<',body).group(1)
        return cookie,start,pin

    def user(self,id=777,username='original'):
        return {'id':id,'is_bot':False,'first_name':'Test','last_name':'User','username':username}

    def message(self,text,id=777,chat_type='private',chat_id=None,username='original'):
        self.update_id+=1
        return {'update_id':self.update_id,'message':{'chat':{'id':chat_id if chat_id is not None else id,'type':chat_type},'from':self.user(id,username),'text':text}}

    def callback(self,data,id=777,bot_id=None,chat_type='private'):
        self.update_id+=1
        return {'update_id':self.update_id,'callback_query':{'id':str(self.update_id),'from':self.user(id),'data':data,
                 'message':{'chat':{'id':id,'type':chat_type},'from':{'id':bot_id if bot_id is not None else self.config.bot_id,'is_bot':True}}}}

    def hook(self,u,secret=None):
        return self.req('POST','/webhook',json.dumps(u),{'Content-Type':'application/json','X-Telegram-Bot-Api-Secret-Token':self.config.webhook_secret if secret is None else secret})

    def status(self,cookie): return self.req('GET','/status',headers={'Cookie':cookie})
    def finish(self,cookie): return self.req('GET','/finish',headers={'Cookie':cookie})

    def pair(self,start,pin,id=777,username='original'):
        s,_,reply=self.hook(self.message('/start '+start,id,username=username));self.assertEqual(s,200);self.assertEqual(reply['method'],'sendMessage')
        s,_,reply=self.hook(self.message('/confirm '+pin,id));self.assertEqual(s,200)
        return reply['reply_markup']['inline_keyboard'][0]

    def complete(self,cookie,ok,id=777):
        self.assertEqual(self.hook(self.callback(ok,id))[2]['method'],'answerCallbackQuery')
        s,h,_=self.finish(cookie);self.assertEqual(s,303)
        parsed=urlsplit(h['Location']);self.assertEqual(parsed.scheme+'://'+parsed.netloc+parsed.path,self.config.redirect_uri)
        values=parse_qs(parsed.query);self.assertEqual(values['state'],[self.defaults['state']]);return values['code'][0]

    def exchange(self,code,**kw):
        p={'grant_type':'authorization_code','code':code,'redirect_uri':self.config.redirect_uri,'code_verifier':self.verifier}|kw
        auth=base64.b64encode((self.config.client_id+':'+self.config.client_secret).encode()).decode()
        return self.req('POST','/token',urlencode(p),{'Content-Type':'application/x-www-form-urlencoded','Authorization':'Basic '+auth})

    def profile(self,token):return self.req('GET','/userinfo',headers={'Authorization':'Bearer '+token})

    def test_http_success_and_atomic_code_consumption(self):
        browser,start,pin=self.open_flow()
        self.assertEqual(self.status(browser)[2],{'status':'pending'})
        self.assertEqual(self.finish(browser)[0],409)
        self.assertEqual(self.status('focuselle_broker_dev='+'z'*43)[0],404)
        forged=self.message('/start '+start)
        self.assertEqual(self.hook(forged,'wrong')[0],403)
        self.assertEqual(self.hook(self.message('/start '+start,chat_type='group'))[2],{})
        self.assertEqual(self.hook(self.message('/start '+start,chat_id=9))[2],{})
        ok,no=self.pair(start,pin)
        msg=self.callback(ok['callback_data'],id=999); self.hook(msg)
        self.assertEqual(self.status(browser)[2],{'status':'pending'})
        self.assertEqual(self.hook(self.callback(ok['callback_data'],bot_id=102))[2],{})
        self.assertEqual(self.status(browser)[2],{'status':'pending'})
        code=self.complete(browser,ok['callback_data'])
        self.assertEqual(self.finish(browser)[0],409)
        self.assertEqual(self.exchange(code,code_verifier='b'*43)[0],400)
        self.assertEqual(self.exchange(code,redirect_uri='https://evil.invalid')[0],400)
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            results=list(pool.map(lambda _: self.exchange(code),range(2)))
        self.assertEqual(sorted(x[0] for x in results),[200,400]);token=next(x[2]['access_token'] for x in results if x[0]==200)
        p=self.profile(token)[2];self.assertEqual(p['id'],'tg-chat:777');self.assertEqual(p['sub'],'tg-chat:777');self.assertEqual(p['telegram_id'],'777')
        self.assertNotIn('email',p);self.assertNotIn('phone',p)
        self.assertEqual(self.profile('invalid')[0],401)
        with sqlite3.connect(self.path) as conn:
            dump='\n'.join(conn.iterdump())
        for raw in [browser.split('=',1)[1],start,pin,code,token,ok['callback_data'][3:]]:
            self.assertNotIn(raw,dump)
        self.now+=TOKEN_TTL+1;self.assertEqual(self.profile(token)[0],401)

    def test_invalid_authorization_request(self):
        for p in ({'redirect_uri':'https://evil.invalid/cb'},{'client_id':'other'},{'code_challenge_method':'plain'}, {'state':''},{'scope':'profile email'},{'response_type':'token'}):
            self.assertEqual(self.authorize(**p)[0],400)
        self.assertEqual(self.req('GET','/authorize?'+urlencode(self.defaults)+'&state=duplicate')[0],400)
        self.assertEqual(self.req('GET','/status',headers={'Host':'evil.invalid'})[0],403)
        self.assertEqual(self.req('POST','/webhook','{}',{'Content-Type':'application/json','Origin':'https://evil.invalid'})[0],403)

    def test_wrong_pin_duplicate_and_expiry(self):
        browser,start,pin=self.open_flow()
        self.hook(self.message('/start '+start))
        self.assertNotIn('reply_markup',self.hook(self.message('/confirm '+pin,id=999))[2])
        wrong='11111111' if pin!='11111111' else '22222222'
        repeated=self.message('/confirm '+wrong)
        for _ in range(10): self.hook(repeated)
        self.assertEqual(self.status(browser)[2],{'status':'pending'})
        for _ in range(4):self.hook(self.message('/confirm '+wrong))
        self.assertEqual(self.status(browser)[2],{'status':'denied'})
        s,h,_=self.finish(browser);self.assertEqual(s,303);self.assertEqual(parse_qs(urlsplit(h['Location']).query)['error'],['access_denied'])
        self.assertEqual(self.finish(browser)[0],409)
        browser,start,pin=self.open_flow()
        self.now+=FLOW_TTL+1
        self.assertEqual(self.status(browser)[0],404);self.assertNotIn('reply_markup',self.hook(self.message('/confirm '+pin))[2]);self.assertEqual(self.finish(browser)[0],409)

    def test_deny_and_stable_identifier(self):
        cookie,start,pin=self.open_flow();ok,no=self.pair(start,pin)
        self.hook(self.callback(no['callback_data']));self.hook(self.callback(ok['callback_data']))
        self.assertEqual(self.status(cookie)[2],{'status':'denied'})
        self.assertEqual(self.finish(cookie)[0],303)
        users=[]
        for username in ['oldname','newname']:
            cookie,start,pin=self.open_flow();ok,no=self.pair(start,pin,username=username)
            code=self.complete(cookie,ok['callback_data']);token=self.exchange(code)[2]['access_token'];users.append(self.profile(token)[2])
        self.assertEqual(users[0]['sub'],users[1]['sub']);self.assertEqual(users[1]['preferred_username'],'newname')
        self.assertNotEqual(users[0]['preferred_username'],users[1]['preferred_username'])

    def test_code_expires_before_flow_and_browser_denial(self):
        cookie,start,pin=self.open_flow();ok,no=self.pair(start,pin)
        code=self.complete(cookie,ok['callback_data']);self.now+=CODE_TTL+1
        self.assertEqual(self.exchange(code)[0],400)
        cookie,start,pin=self.open_flow();ok,no=self.pair(start,pin)
        self.hook(self.callback(no['callback_data']))
        status,header,_=self.finish(cookie);self.assertEqual(status,303)
        params=parse_qs(urlsplit(header['Location']).query)
        self.assertEqual(params['error'],['access_denied']);self.assertNotIn('code',params)
        self.assertEqual(params['state'],[self.defaults['state']])

    def test_confidential_exchange_and_throttle(self):
        cookie,start,pin=self.open_flow();ok,no=self.pair(start,pin);code=self.complete(cookie,ok['callback_data'])
        body=urlencode({'grant_type':'authorization_code','code':code,'redirect_uri':self.config.redirect_uri,'code_verifier':self.verifier,'client_id':self.config.client_id,'client_secret':'wrong'})
        self.assertEqual(self.req('POST','/token',body,{'Content-Type':'application/x-www-form-urlencoded'})[0],401)
        self.assertEqual(self.exchange(code,client_id=self.config.client_id)[0],401)
        self.assertEqual(self.exchange(code)[0],200)
        for _ in range(19): self.assertEqual(self.authorize()[0],200)
        self.assertEqual(self.authorize()[0],429)

if __name__=='__main__': unittest.main(verbosity=2)
