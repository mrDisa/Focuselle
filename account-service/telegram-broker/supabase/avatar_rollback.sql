-- Disable only telegram-avatar edge function before running.
BEGIN;
DROP FUNCTION IF EXISTS public.focuselle_telegram_avatar_rate(uuid);
DROP SCHEMA IF EXISTS focuselle_telegram_avatar CASCADE;
COMMIT;
