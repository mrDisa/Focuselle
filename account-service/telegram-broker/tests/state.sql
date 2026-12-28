-- Run after migration in disposable database with Supabase anon/authenticated/service_role roles.
-- Entire test rolls back. Never run on production traffic.
BEGIN;
DO $$
DECLARE
  v jsonb;
  p jsonb := '{"sub":"tg-chat:99","id":"tg-chat:99","telegram_id":"99","name":"Test"}';
  f jsonb := '{"id":"flow_test","browser_hash":"b","start_hash":"s","pin_hash":"p","state":"state","client_id":"client","redirect_uri":"https://abcdefghijklmnopqrst.supabase.co/auth/v1/callback","challenge":"pkce"}';
BEGIN
  IF has_function_privilege('anon','public.focuselle_telegram_broker_step(text,jsonb)','EXECUTE') OR has_function_privilege('authenticated','public.focuselle_telegram_broker_step(text,jsonb)','EXECUTE') OR NOT has_function_privilege('service_role','public.focuselle_telegram_broker_step(text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'RPC privilege leak'; END IF;
  IF has_schema_privilege('anon','focuselle_telegram_broker','USAGE') OR has_schema_privilege('authenticated','focuselle_telegram_broker','USAGE') THEN RAISE EXCEPTION 'schema privilege leak'; END IF;
  v:=public.focuselle_telegram_broker_step('authorize',f);
  IF v->>'status' IS DISTINCT FROM 'pending' THEN RAISE EXCEPTION 'authorize'; END IF;
  v:=public.focuselle_telegram_broker_step('finish','{"browser_hash":"b","code_hash":"c"}');
  IF v->>'error' IS DISTINCT FROM 'not_ready' THEN RAISE EXCEPTION 'premature finish'; END IF;
  v:=public.focuselle_telegram_broker_step('webhook',jsonb_build_object('update_id',1,'action','start','telegram_id','99','start_hash','s','profile',p));
  IF v->>'status' IS DISTINCT FROM 'claimed' THEN RAISE EXCEPTION 'claim'; END IF;
  v:=public.focuselle_telegram_broker_step('webhook','{"update_id":1,"action":"pin","telegram_id":"99","pin_hash":"p","confirm_hash":"q"}');
  IF v->>'status' IS DISTINCT FROM 'duplicate' THEN RAISE EXCEPTION 'update replay'; END IF;
  v:=public.focuselle_telegram_broker_step('webhook','{"update_id":2,"action":"pin","telegram_id":"99","pin_hash":"wrong","confirm_hash":"q"}');
  IF v->>'status' IS DISTINCT FROM 'wrong_pin' THEN RAISE EXCEPTION 'wrong pin'; END IF;
  v:=public.focuselle_telegram_broker_step('webhook','{"update_id":3,"action":"pin","telegram_id":"99","pin_hash":"p","confirm_hash":"q"}');
  IF v->>'status' IS DISTINCT FROM 'paired' THEN RAISE EXCEPTION 'pair'; END IF;
  v:=public.focuselle_telegram_broker_step('webhook','{"update_id":4,"action":"approve","telegram_id":"100","confirm_hash":"q"}');
  IF v->>'status' IS DISTINCT FROM 'expired' THEN RAISE EXCEPTION 'actor crossover'; END IF;
  v:=public.focuselle_telegram_broker_step('webhook',jsonb_build_object('update_id',5,'action','approve','telegram_id','99','confirm_hash','q','profile',p));
  IF v->>'status' IS DISTINCT FROM 'approved' THEN RAISE EXCEPTION 'approve'; END IF;
  v:=public.focuselle_telegram_broker_step('finish','{"browser_hash":"b","code_hash":"c"}');
  IF v->>'status' IS DISTINCT FROM 'issued' THEN RAISE EXCEPTION 'issue'; END IF;
  v:=public.focuselle_telegram_broker_step('finish','{"browser_hash":"b","code_hash":"c2"}');
  IF v->>'error' IS DISTINCT FROM 'not_ready' THEN RAISE EXCEPTION 'finish replay'; END IF;
  v:=public.focuselle_telegram_broker_step('token','{"code_hash":"c","token_hash":"token","client_id":"client","redirect_uri":"https://abcdefghijklmnopqrst.supabase.co/auth/v1/callback","challenge":"wrong"}');
  IF v->>'error' IS DISTINCT FROM 'invalid_grant' THEN RAISE EXCEPTION 'PKCE'; END IF;
  v:=public.focuselle_telegram_broker_step('token','{"code_hash":"c","token_hash":"token","client_id":"client","redirect_uri":"https://abcdefghijklmnopqrst.supabase.co/auth/v1/callback","challenge":"pkce"}');
  IF v->>'status' IS DISTINCT FROM 'issued' THEN RAISE EXCEPTION 'exchange'; END IF;
  v:=public.focuselle_telegram_broker_step('token','{"code_hash":"c","token_hash":"token2","client_id":"client","redirect_uri":"https://abcdefghijklmnopqrst.supabase.co/auth/v1/callback","challenge":"pkce"}');
  IF v->>'error' IS DISTINCT FROM 'invalid_grant' THEN RAISE EXCEPTION 'code replay'; END IF;
  v:=public.focuselle_telegram_broker_step('userinfo','{"token_hash":"token"}');
  IF v->'profile' IS DISTINCT FROM p THEN RAISE EXCEPTION 'profile mismatch'; END IF;
  UPDATE focuselle_telegram_broker.tokens SET expires=clock_timestamp()-interval '1 second' WHERE hash='token';
  v:=public.focuselle_telegram_broker_step('userinfo','{"token_hash":"token"}');
  IF v->>'error' IS DISTINCT FROM 'invalid_token' THEN RAISE EXCEPTION 'token expiry'; END IF;
END $$;
ROLLBACK;
