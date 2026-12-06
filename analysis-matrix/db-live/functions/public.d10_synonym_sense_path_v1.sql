-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article_id bigint, p_text text
CREATE OR REPLACE FUNCTION public.d10_synonym_sense_path_v1(p_article_id bigint, p_text text)
 RETURNS TABLE(sense_path text, def_ord integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT x.sense_path, x.def_ord
  FROM (SELECT k.payload FROM public.ordbokene_article_cache k
        WHERE p_article_id IS NOT NULL AND k.article_id = p_article_id AND lower(k.dictionary_code) = 'bm'
        ORDER BY k.updated_at DESC LIMIT 1) a
  CROSS JOIN LATERAL public.d10_synonym_target_paths_v1(a.payload) x
  WHERE x.txt = btrim(p_text)
  ORDER BY x.def_ord LIMIT 1;
$function$
