-- Disable new custom provider and Telegram webhook FIRST. This intentionally cannot delete Supabase accounts.
BEGIN;
DROP FUNCTION IF EXISTS public.focuselle_telegram_broker_step(text,jsonb);
DROP SCHEMA IF EXISTS focuselle_telegram_broker CASCADE;
COMMIT;
