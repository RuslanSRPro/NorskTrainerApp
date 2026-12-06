-- live definition (pg_get_functiondef), overloads: 1

-- args: p_query text, p_lang text, p_include_eng boolean, p_response jsonb
CREATE OR REPLACE FUNCTION public.d10_lexin_cache_put_v1(p_query text, p_lang text, p_include_eng boolean, p_response jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'private'
AS $function$
BEGIN
  IF nullif(btrim(p_query), '') IS NULL OR nullif(btrim(p_lang), '') IS NULL OR p_include_eng IS NULL
     OR p_response IS NULL OR jsonb_typeof(p_response) <> 'object' OR pg_column_size(p_response) > 2000000 THEN
    RETURN;
  END IF;
  INSERT INTO private.d10_lexin_response_cache_v1 (query_key, lang, include_eng, response, fetched_at)
  VALUES (lower(btrim(p_query)), btrim(p_lang), p_include_eng, p_response, now())
  ON CONFLICT (query_key, lang, include_eng) DO UPDATE SET response = excluded.response, fetched_at = now();
  DELETE FROM private.d10_lexin_response_cache_v1 WHERE fetched_at < now() - interval '3 days';
END $function$
