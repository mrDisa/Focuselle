-- Disposable DB only; assertions roll back.
BEGIN;
DO $$
DECLARE
  i integer;
  u uuid := 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
BEGIN
  IF has_function_privilege('anon','public.focuselle_telegram_avatar_rate(uuid)','EXECUTE') OR has_function_privilege('authenticated','public.focuselle_telegram_avatar_rate(uuid)','EXECUTE') OR NOT has_function_privilege('service_role','public.focuselle_telegram_avatar_rate(uuid)','EXECUTE') THEN RAISE EXCEPTION 'RPC privilege leak'; END IF;
  IF has_schema_privilege('anon','focuselle_telegram_avatar','USAGE') OR has_schema_privilege('authenticated','focuselle_telegram_avatar','USAGE') OR has_schema_privilege('service_role','focuselle_telegram_avatar','USAGE') THEN RAISE EXCEPTION 'schema privilege leak'; END IF;
  IF public.focuselle_telegram_avatar_rate(NULL) THEN RAISE EXCEPTION 'null user'; END IF;
  FOR i IN 1..6 LOOP
    IF NOT public.focuselle_telegram_avatar_rate(u) THEN RAISE EXCEPTION 'per user quota'; END IF;
  END LOOP;
  IF public.focuselle_telegram_avatar_rate(u) THEN RAISE EXCEPTION 'rate bypass'; END IF;
  FOR i IN 8..180 LOOP
    IF NOT public.focuselle_telegram_avatar_rate(('aaaaaaaa-bbbb-cccc-dddd-'||lpad(i::text,12,'0'))::uuid) THEN RAISE EXCEPTION 'global quota'; END IF;
  END LOOP;
  IF public.focuselle_telegram_avatar_rate('aaaaaaaa-bbbb-cccc-dddd-ffffffffffff') THEN RAISE EXCEPTION 'global bypass'; END IF;
  UPDATE focuselle_telegram_avatar.rates SET minute=minute-3;
  IF NOT public.focuselle_telegram_avatar_rate(u) THEN RAISE EXCEPTION 'quota not renewed'; END IF;
  IF EXISTS(SELECT 1 FROM focuselle_telegram_avatar.rates WHERE minute<floor(extract(epoch from clock_timestamp())/60)-1) THEN RAISE EXCEPTION 'stale buckets'; END IF;
END $$;
ROLLBACK;
