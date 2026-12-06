-- live definition (pg_get_functiondef), overloads: 1

-- args: p_query text, p_lang text, p_include_eng boolean, p_fresh_since timestamp with time zone
CREATE OR REPLACE FUNCTION public.d10_lexin_cache_get_v1(p_query text, p_lang text, p_include_eng boolean, p_fresh_since timestamp with time zone)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$
  SELECT c.response FROM private.d10_lexin_response_cache_v1 c
  WHERE c.query_key = lower(btrim(p_query)) AND c.lang = btrim(p_lang) AND c.include_eng = p_include_eng
    AND p_fresh_since IS NOT NULL AND c.fetched_at >= p_fresh_since
$function$
