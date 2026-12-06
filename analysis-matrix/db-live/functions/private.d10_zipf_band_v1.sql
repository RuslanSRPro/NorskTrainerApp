-- live definition (pg_get_functiondef), overloads: 1

-- args: p_zipf numeric
CREATE OR REPLACE FUNCTION private.d10_zipf_band_v1(p_zipf numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE WHEN p_zipf IS NULL THEN NULL
    WHEN p_zipf >= 4.4 THEN 'F1' WHEN p_zipf >= 4.15 THEN 'F2' WHEN p_zipf >= 3.95 THEN 'F3'
    WHEN p_zipf >= 3.5 THEN 'F4' WHEN p_zipf >= 3.0 THEN 'F5' WHEN p_zipf >= 2.0 THEN 'F6' ELSE 'F7' END
$function$
