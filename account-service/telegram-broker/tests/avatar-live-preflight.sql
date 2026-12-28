-- Read-only administrator check. Only counts, never return any IDs or JSON.
WITH identities AS (
 SELECT provider_id,
        identity_data->>'sub' AS sub,
        identity_data->>'id' AS claimed_id,
        COALESCE(identity_data->>'sub',identity_data->>'id') AS subject,
        identity_data->>'telegram_id' AS telegram_id
 FROM auth.identities
 WHERE provider='custom:telegram-bot'
), checks AS (
 SELECT *,
        subject ~ '^tg-chat:[1-9][0-9]{0,15}$' AS subject_valid,
        CASE WHEN subject ~ '^tg-chat:[1-9][0-9]{0,15}$'
             THEN substring(subject from 9)::numeric < 4503599627370496
             ELSE false END AS id_in_range
 FROM identities
)
SELECT count(*) AS matching_identities,
       count(*) FILTER (WHERE provider_id ~ '^tg-chat:[1-9][0-9]{0,15}$') AS provider_id_valid_count,
       count(*) FILTER (WHERE subject_valid AND id_in_range) AS subject_valid_count,
       count(*) FILTER (WHERE provider_id=subject) AS provider_id_matches_subject_count,
       count(*) FILTER (WHERE sub IS NULL OR claimed_id IS NULL OR sub=claimed_id) AS sub_id_consistent_count,
       count(*) FILTER (WHERE telegram_id IS NULL OR telegram_id=substring(subject from 9)) AS telegram_id_consistent_count
FROM checks;
