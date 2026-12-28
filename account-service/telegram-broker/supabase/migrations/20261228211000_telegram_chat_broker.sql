-- Dedicated, server-only broker state. Never add this schema to PostgREST exposed schemas.
CREATE SCHEMA focuselle_telegram_broker;
REVOKE ALL ON SCHEMA focuselle_telegram_broker FROM PUBLIC, anon, authenticated;
CREATE TABLE focuselle_telegram_broker.flows (
  id text PRIMARY KEY, browser_hash text UNIQUE NOT NULL, start_hash text UNIQUE NOT NULL,
  pin_hash text NOT NULL, state text NOT NULL, client_id text NOT NULL, redirect_uri text NOT NULL,
  challenge text NOT NULL, expires timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','claimed','paired','approved','denied','issued','finished')),
  telegram_id text, profile jsonb, attempts integer NOT NULL DEFAULT 0,
  confirm_hash text UNIQUE, code_hash text UNIQUE, code_expires timestamptz
);
CREATE INDEX ON focuselle_telegram_broker.flows (expires);
CREATE INDEX ON focuselle_telegram_broker.flows (telegram_id);
CREATE TABLE focuselle_telegram_broker.tokens (hash text PRIMARY KEY, profile jsonb NOT NULL, expires timestamptz NOT NULL);
CREATE INDEX ON focuselle_telegram_broker.tokens(expires);
CREATE TABLE focuselle_telegram_broker.updates (id bigint PRIMARY KEY, expires timestamptz NOT NULL);
CREATE INDEX ON focuselle_telegram_broker.updates(expires);
CREATE TABLE focuselle_telegram_broker.rates (bucket text NOT NULL, minute bigint NOT NULL, hits integer NOT NULL, PRIMARY KEY(bucket,minute));
ALTER TABLE focuselle_telegram_broker.flows ENABLE ROW LEVEL SECURITY;
ALTER TABLE focuselle_telegram_broker.tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE focuselle_telegram_broker.updates ENABLE ROW LEVEL SECURITY;
ALTER TABLE focuselle_telegram_broker.rates ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA focuselle_telegram_broker FROM PUBLIC, anon, authenticated, service_role;
-- Call exclusively from Edge Runtime's service_role. Transaction holds a global advisory lock:
-- bounded traffic, single atomic state transitions, and one live pairing per Telegram identity.
CREATE FUNCTION public.focuselle_telegram_broker_step(op text, x jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, focuselle_telegram_broker AS $$
DECLARE
  t timestamptz;
  w bigint;
  cap integer;
  n integer;
  r focuselle_telegram_broker.flows%ROWTYPE;
  prof jsonb;
  result_status text;
BEGIN
  cap := CASE op WHEN 'authorize' THEN 30 WHEN 'status' THEN 900 WHEN 'finish' THEN 60 WHEN 'token' THEN 60 WHEN 'userinfo' THEN 120 WHEN 'webhook' THEN 300 ELSE 0 END;
  IF cap = 0 OR jsonb_typeof(x) <> 'object' THEN RETURN '{"error":"invalid_request"}'; END IF;
  PERFORM pg_advisory_xact_lock(832173801, 20261228);
  -- Requests may have queued behind another transaction; evaluate TTL only after lock.
  t := clock_timestamp();
  w := floor(extract(epoch from t)/60);
  DELETE FROM rates WHERE minute < w-1;
  INSERT INTO rates VALUES (op,w,1) ON CONFLICT(bucket,minute) DO UPDATE SET hits=least(rates.hits+1, 1000000) RETURNING hits INTO n;
  IF n > cap THEN RETURN '{"error":"rate"}'; END IF;
  DELETE FROM flows WHERE expires <= t;
  DELETE FROM tokens WHERE expires <= t;
  DELETE FROM updates WHERE expires <= t;

  IF op = 'authorize' THEN
    INSERT INTO flows(id,browser_hash,start_hash,pin_hash,state,client_id,redirect_uri,challenge,expires)
      VALUES (x->>'id',x->>'browser_hash',x->>'start_hash',x->>'pin_hash',x->>'state',x->>'client_id',x->>'redirect_uri',x->>'challenge',t+interval '5 minutes');
    RETURN '{"status":"pending"}';
  ELSIF op IN ('status','finish') THEN
    SELECT * INTO r FROM flows WHERE browser_hash=x->>'browser_hash';
    IF NOT FOUND THEN RETURN '{"error":"expired"}'; END IF;
    INSERT INTO rates VALUES ('browser:'||r.id,w,1) ON CONFLICT(bucket,minute) DO UPDATE SET hits=least(rates.hits+1,1000000) RETURNING hits INTO n;
    IF n > 40 THEN RETURN '{"error":"rate"}'; END IF;
    IF op='status' THEN
      RETURN jsonb_build_object('status',CASE WHEN r.status IN ('approved','denied') THEN r.status WHEN r.status IN ('pending','claimed','paired') THEN 'pending' ELSE 'finished' END);
    END IF;
    IF r.status='denied' THEN
      UPDATE flows SET status='finished', profile=NULL,pin_hash='',confirm_hash=NULL WHERE id=r.id;
      RETURN jsonb_build_object('status','denied','redirect_uri',r.redirect_uri,'state',r.state);
    ELSIF r.status='approved' THEN
      UPDATE flows SET status='issued',code_hash=x->>'code_hash',code_expires=least(t+interval '60 seconds',r.expires),pin_hash='',confirm_hash=NULL WHERE id=r.id;
      RETURN jsonb_build_object('status','issued','redirect_uri',r.redirect_uri,'state',r.state);
    END IF;
    RETURN '{"error":"not_ready"}';
  ELSIF op='token' THEN
    SELECT * INTO r FROM flows WHERE code_hash=x->>'code_hash' AND status='issued' AND code_expires>t AND client_id=x->>'client_id' AND redirect_uri=x->>'redirect_uri' AND challenge=x->>'challenge';
    IF NOT FOUND THEN RETURN '{"error":"invalid_grant"}'; END IF;
    INSERT INTO tokens VALUES(x->>'token_hash',r.profile,t+interval '60 seconds');
    UPDATE flows SET status='finished',profile=NULL,telegram_id=NULL,code_hash=NULL WHERE id=r.id;
    RETURN '{"status":"issued"}';
  ELSIF op='userinfo' THEN
    SELECT profile INTO prof FROM tokens WHERE hash=x->>'token_hash';
    IF NOT FOUND THEN RETURN '{"error":"invalid_token"}'; END IF;
    RETURN jsonb_build_object('profile',prof);
  ELSIF op='webhook' THEN
    INSERT INTO updates VALUES((x->>'update_id')::bigint,t+interval '15 minutes') ON CONFLICT DO NOTHING;
    IF NOT FOUND THEN RETURN '{"status":"duplicate"}'; END IF;
    INSERT INTO rates VALUES ('telegram:'||(x->>'telegram_id'),w,1) ON CONFLICT(bucket,minute) DO UPDATE SET hits=least(rates.hits+1,1000000) RETURNING hits INTO n;
    IF n > 20 THEN RETURN '{"error":"rate"}'; END IF;
    CASE x->>'action'
      WHEN 'start' THEN
        SELECT * INTO r FROM flows WHERE start_hash=x->>'start_hash' AND status='pending';
        IF NOT FOUND THEN RETURN '{"status":"expired"}'; END IF;
        IF EXISTS(SELECT 1 FROM flows WHERE telegram_id=x->>'telegram_id' AND status IN ('claimed','paired')) THEN RETURN '{"status":"busy"}'; END IF;
        UPDATE flows SET status='claimed', telegram_id=x->>'telegram_id',profile=x->'profile' WHERE id=r.id;
        RETURN '{"status":"claimed"}';
      WHEN 'pin' THEN
        SELECT * INTO r FROM flows WHERE telegram_id=x->>'telegram_id' AND status='claimed';
        IF NOT FOUND THEN RETURN '{"status":"expired"}'; END IF;
        IF r.pin_hash IS DISTINCT FROM x->>'pin_hash' THEN
          UPDATE flows SET attempts=attempts+1,status=CASE WHEN attempts+1>=5 THEN 'denied' ELSE 'claimed' END WHERE id=r.id;
          RETURN jsonb_build_object('status',CASE WHEN r.attempts+1>=5 THEN 'denied' ELSE 'wrong_pin' END);
        END IF;
        UPDATE flows SET status='paired',confirm_hash=x->>'confirm_hash',pin_hash='' WHERE id=r.id;
        RETURN '{"status":"paired"}';
      WHEN 'approve', 'deny' THEN
        SELECT * INTO r FROM flows WHERE telegram_id=x->>'telegram_id' AND confirm_hash=x->>'confirm_hash' AND status='paired';
        IF NOT FOUND THEN RETURN '{"status":"expired"}'; END IF;
        result_status := CASE WHEN x->>'action'='approve' THEN 'approved' ELSE 'denied' END;
        UPDATE flows SET status=result_status,confirm_hash=NULL,profile=CASE WHEN result_status='approved' THEN x->'profile' ELSE NULL END WHERE id=r.id;
        RETURN jsonb_build_object('status',result_status);
      ELSE RETURN '{"error":"invalid_request"}';
    END CASE;
  END IF;
  RETURN '{"error":"invalid_request"}';
END $$;
REVOKE ALL ON FUNCTION public.focuselle_telegram_broker_step(text,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.focuselle_telegram_broker_step(text,jsonb) TO service_role;
