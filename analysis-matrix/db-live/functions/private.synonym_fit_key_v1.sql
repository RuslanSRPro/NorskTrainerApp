-- live definition (pg_get_functiondef), overloads: 1

-- args: p_type text, p_id uuid, p_sense text, p_tr jsonb
CREATE OR REPLACE FUNCTION private.synonym_fit_key_v1(p_type text, p_id uuid, p_sense text, p_tr jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT md5(jsonb_build_array('fit-v1', p_type, p_id, lower(btrim(regexp_replace(coalesce(p_sense, ''), '\\s+', ' ', 'g'))),
                               p_tr->'uk', p_tr->'en')::text);
$function$
