-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article bigint, p_text text
CREATE OR REPLACE FUNCTION private.synonym_sense_group_v1(p_article bigint, p_text text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH a AS (SELECT k.payload FROM public.ordbokene_article_cache k
             WHERE p_article IS NOT NULL AND k.article_id = p_article AND lower(k.dictionary_code) = 'bm'
             ORDER BY k.updated_at DESC LIMIT 1),
  paths AS (SELECT x.sense_path, x.def_ord, x.txt FROM a CROSS JOIN LATERAL public.d10_synonym_target_paths_v1(a.payload) x),
  me AS (SELECT sense_path FROM paths WHERE txt = btrim(p_text) ORDER BY def_ord LIMIT 1)
  SELECT CASE WHEN EXISTS (SELECT 1 FROM me) THEN
    (SELECT coalesce(jsonb_agg(p.txt ORDER BY p.def_ord), '[]'::jsonb) FROM paths p, me WHERE p.sense_path IS NOT DISTINCT FROM me.sense_path)
  END;
$function$
