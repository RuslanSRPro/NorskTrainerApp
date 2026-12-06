-- live definition (pg_get_functiondef), overloads: 1

-- args: p_query text, p_pos text
CREATE OR REPLACE FUNCTION public.d10_last_ordbokene_search_v1(p_query text, p_pos text)
 RETURNS TABLE(article_ids text[], checked_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT ids.article_ids, c.checked_at
  FROM public.source_lookup_cache c
  CROSS JOIN LATERAL (
    SELECT array_agg(DISTINCT x ORDER BY x) AS article_ids
    FROM (
      SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(c.result_json->'evidence'->'raw_preview'->'article_ids') = 'array'
               THEN c.result_json->'evidence'->'raw_preview'->'article_ids' ELSE '[]'::jsonb END) AS x
      UNION
      SELECT jsonb_array_elements_text(CASE WHEN jsonb_typeof(c.result_json->'evidence'->'raw_preview'->'candidate_article_ids') = 'array'
               THEN c.result_json->'evidence'->'raw_preview'->'candidate_article_ids' ELSE '[]'::jsonb END)
    ) s
    WHERE x ~ '^[1-9][0-9]*$'
  ) ids
  WHERE c.source = 'Ordbokene'
    AND c.query_type = 'token'
    AND c.normalized_query = lower(btrim(p_query))
    AND c.adapter_version = 'lexical-worker-ordbokene-bm-pos-v1:' || coalesce(p_pos, 'unknown')
    AND c.status IN ('done', 'partial')
    AND c.result_json->'evidence'->'raw_preview'->>'dictionary_code' = 'bm'
    AND c.result_json->'evidence'->'raw_preview'->>'lookup_scope' = 'e'
    AND coalesce(c.result_json->'evidence'->'raw_preview'->>'lookup_fallback', '') = ''
    AND cardinality(ids.article_ids) > 0
  ORDER BY c.checked_at DESC
  LIMIT 1;
$function$
