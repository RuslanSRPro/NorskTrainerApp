-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article bigint, p_sense text
CREATE OR REPLACE FUNCTION private.synonym_sibling_context_v1(p_article bigint, p_sense text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH a AS (SELECT k.payload FROM public.ordbokene_article_cache k
             WHERE p_article IS NOT NULL AND k.article_id = p_article AND lower(k.dictionary_code) = 'bm'
             ORDER BY k.updated_at DESC LIMIT 1),
  paths AS (SELECT x.sense_path, x.def_ord, x.txt FROM a CROSS JOIN LATERAL public.d10_synonym_target_paths_v1(a.payload) x),
  me AS (SELECT sense_path FROM paths WHERE lower(btrim(txt)) = lower(btrim(p_sense)) ORDER BY def_ord LIMIT 1)
  SELECT coalesce((SELECT jsonb_build_object('article_id', p_article, 'sense_path', coalesce(me.sense_path, ''),
      'focus_gloss', btrim(p_sense),
      'group_definitions', (SELECT coalesce(jsonb_agg(p.txt ORDER BY p.def_ord), '[]'::jsonb) FROM paths p WHERE p.sense_path IS NOT DISTINCT FROM me.sense_path),
      'examples_nb', private.synonym_sense_examples_v1(p_article, coalesce(me.sense_path, '')),
      'by', 'sibling_own_article')
    FROM me), '{}'::jsonb);
$function$
