-- live definition (pg_get_functiondef), overloads: 1

-- args: p_band text, p_steps integer
CREATE OR REPLACE FUNCTION private.d10_band_shift_v1(p_band text, p_steps integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE WHEN p_band IS NULL OR p_band = 'unknown' THEN p_band
    ELSE 'F' || greatest(1, least(7, substr(p_band, 2)::integer - p_steps))::text END
$function$
