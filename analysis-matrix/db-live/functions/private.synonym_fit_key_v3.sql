-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sense_key text, p_pos text, p_text text, p_ctx jsonb, p_tr jsonb
CREATE OR REPLACE FUNCTION private.synonym_fit_key_v3(p_sense_key text, p_pos text, p_text text, p_ctx jsonb, p_tr jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
  SELECT md5(jsonb_build_array('fit-v3', 'sense_fit_v1', p_sense_key, lower(coalesce(p_pos, '')),
    lower(btrim(regexp_replace(coalesce(p_text, ''), '\\s+', ' ', 'g'))), coalesce(p_ctx, '[]'::jsonb), p_tr->'uk', p_tr->'en')::text);
$function$
