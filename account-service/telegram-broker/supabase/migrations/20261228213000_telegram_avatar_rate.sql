-- Only server-verified authenticated user UUIDs reach this dedicated limiter.
CREATE SCHEMA focuselle_telegram_avatar;
REVOKE ALL ON SCHEMA focuselle_telegram_avatar FROM PUBLIC, anon, authenticated, service_role;
CREATE TABLE focuselle_telegram_avatar.rates (
  bucket text NOT NULL, minute bigint NOT NULL, hits integer NOT NULL,
  PRIMARY KEY(bucket,minute)
);
ALTER TABLE focuselle_telegram_avatar.rates ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA focuselle_telegram_avatar FROM PUBLIC, anon, authenticated, service_role;
CREATE FUNCTION public.focuselle_telegram_avatar_rate(uid uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, focuselle_telegram_avatar AS $$
DECLARE
  w bigint;
  n integer;
BEGIN
  IF uid IS NULL THEN RETURN false; END IF;
  PERFORM pg_advisory_xact_lock(832173801, 20261229);
  w := floor(extract(epoch from clock_timestamp())/60);
  DELETE FROM rates WHERE minute<w-1;
  INSERT INTO rates VALUES ('global',w,1)
  ON CONFLICT(bucket,minute) DO UPDATE SET hits=least(rates.hits+1, 1000000)
  RETURNING hits INTO n;
  IF n>180 THEN RETURN false; END IF;
  INSERT INTO rates VALUES ('user:'||uid::text,w,1)
  ON CONFLICT(bucket,minute) DO UPDATE SET hits=least(rates.hits+1, 1000000)
  RETURNING hits INTO n;
  RETURN n<=6;
END $$;
REVOKE ALL ON FUNCTION public.focuselle_telegram_avatar_rate(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.focuselle_telegram_avatar_rate(uuid) TO service_role;
