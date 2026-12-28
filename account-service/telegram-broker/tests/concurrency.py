"""Run ONLY against disposable PostgreSQL. PSQL/PGHOST/PGPORT/PGDATABASE set by harness.
Assume migration exists, no prior active flows. Creates synthetic flow rows.
"""
import concurrent.futures
import json
import os
import subprocess
import time
import uuid

if os.environ.get("FOCUSELLE_BROKER_DISPOSABLE")!="1" or os.environ.get("PGHOST")!="127.0.0.1" or os.environ.get("PGDATABASE")!="focuselle_broker_test":
    raise SystemExit("refusing non-disposable database; use a new local focuselle_broker_test database")
PSQL=os.environ.get("PSQL","psql")
base=[PSQL,"-v","ON_ERROR_STOP=1","-Atq"]
def run(sql):
    r=subprocess.run(base+["-c",sql],capture_output=True,text=True,check=True)
    return r.stdout.strip()

def step(op,x):
    data=json.dumps(x,separators=(",",":")).replace("'","''")
    return json.loads(run(f"SET ROLE service_role; SELECT public.focuselle_telegram_broker_step('{op}','{data}'::jsonb);").splitlines()[-1])

# SQL role privileges also checked in state.sql.
run("TRUNCATE focuselle_telegram_broker.flows,focuselle_telegram_broker.tokens,focuselle_telegram_broker.updates,focuselle_telegram_broker.rates")
for i in range(8):
    id=uuid.uuid4().hex; p={"id":"tg-chat:"+str(700+i),"telegram_id":str(700+i),"sub":"tg-chat:"+str(700+i),"name":"Test"}
    obj=dict(id=id,browser_hash="b"+id,start_hash="s"+id,pin_hash="p"+id,state="x",client_id="client",redirect_uri="callback",challenge="challenge")
    assert step("authorize",obj)["status"]=="pending"
    assert step("webhook",dict(update_id=1000+i*4,action="start",telegram_id=p["telegram_id"],profile=p,start_hash="s"+id))["status"]=="claimed"
    assert step("webhook",dict(update_id=1001+i*4,action="pin",telegram_id=p["telegram_id"],pin_hash="p"+id,confirm_hash="q"+id))["status"]=="paired"
    assert step("webhook",dict(update_id=1002+i*4,action="approve",telegram_id=p["telegram_id"],profile=p,confirm_hash="q"+id))["status"]=="approved"
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        answers=list(ex.map(lambda n:step("finish",dict(browser_hash="b"+id,code_hash="c"+id+str(n))),range(4)))
    assert sum(v.get("status")=="issued" for v in answers)==1,answers
    idx=next(j for j,v in enumerate(answers) if v.get("status")=="issued")
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        answers=list(ex.map(lambda n:step("token",dict(code_hash="c"+id+str(idx),token_hash="t"+id+str(n),client_id="client",redirect_uri="callback",challenge="challenge")),range(4)))
    assert sum(v.get("status")=="issued" for v in answers)==1,answers
    assert sum(v.get("error")=="invalid_grant" for v in answers)==3,answers
assert run("SELECT count(*) FROM focuselle_telegram_broker.tokens")=="8"
print("PASS: 8 flows, 32 concurrent finish and 32 concurrent token exchanges; exactly one success per operation/flow.")

# Deliberately queue a finish behind the broker lock. The flow expires while the
# requesting transaction waits. Test fails if TTL is evaluated before acquiring lock.
holder=subprocess.Popen(base+["-c","BEGIN; SELECT pg_advisory_xact_lock(832173801,20261228); SELECT pg_sleep(3); COMMIT;"],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,text=True)
try:
    deadline=time.monotonic()+2
    while time.monotonic()<deadline:
        if run("SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND classid=832173801 AND objid=20261228 AND granted")=="1":break
        time.sleep(0.02)
    else: raise AssertionError("lock holder not ready")
    run("INSERT INTO focuselle_telegram_broker.flows(id,browser_hash,start_hash,pin_hash,state,client_id,redirect_uri,challenge,expires,status) VALUES('delay','delay-b','delay-s','delay-p','x','client','callback','pkce',clock_timestamp()+interval '1 second','approved')")
    assert run("SELECT count(*) FROM focuselle_telegram_broker.flows WHERE id='delay' AND expires>clock_timestamp()")=="1"
    before=time.monotonic();result=step("finish",dict(browser_hash="delay-b",code_hash="delay-c"))
    assert time.monotonic()-before>1, "test didn't wait until expiry"
    assert result.get("error")=="expired",result
    print("PASS: request queued behind advisory lock rejected after TTL elapsed.")
finally:
    if holder.poll() is None:holder.wait(timeout=5)
    if holder.returncode:raise RuntimeError(holder.stderr.read())

# Verify two simultaneous claims from one Telegram account cannot both become active.
uid="9999"; profile=dict(id="tg-chat:"+uid,sub="tg-chat:"+uid,telegram_id=uid,name="Test")
for i in range(2):
    assert step("authorize",dict(id="claim"+str(i),browser_hash="claim-b"+str(i),start_hash="claim-s"+str(i),pin_hash="claim-p"+str(i),state="x",client_id="client",redirect_uri="callback",challenge="pkce"))["status"]=="pending"
with concurrent.futures.ThreadPoolExecutor(2) as ex:
    result=list(ex.map(lambda i:step("webhook",dict(update_id=2000+i,action="start",telegram_id=uid,profile=profile,start_hash="claim-s"+str(i))),range(2)))
assert sorted(x["status"] for x in result)==["busy","claimed"],result
print("PASS: same Telegram account cannot claim two flows simultaneously.")
