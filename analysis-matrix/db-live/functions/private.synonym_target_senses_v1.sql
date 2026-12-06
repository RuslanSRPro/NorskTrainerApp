-- live definition (pg_get_functiondef), overloads: 1

-- args: p_article bigint, p_defs jsonb
CREATE OR REPLACE FUNCTION private.synonym_target_senses_v1(p_article bigint, p_defs jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  WITH a AS (SELECT k.payload FROM public.ordbokene_article_cache k
             WHERE p_article IS NOT NULL AND k.article_id = p_article AND lower(k.dictionary_code) = 'bm'
             ORDER BY k.updated_at DESC LIMIT 1),
  paths AS (SELECT x.sense_path, x.def_ord, x.txt FROM a CROSS JOIN LATERAL public.d10_synonym_target_paths_v1(a.payload) x),
  defs AS (SELECT (o - 1)::int AS n, btrim(d) AS txt FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_defs) = 'array' THEN p_defs ELSE '[]'::jsonb END) WITH ORDINALITY t(d, o)),
  m AS (SELECT d.n, d.txt, (SELECT p.sense_path FROM paths p WHERE p.txt = d.txt ORDER BY p.def_ord LIMIT 1) AS path FROM defs d)
  SELECT coalesce(jsonb_agg(jsonb_build_object('n', m.n, 'text', m.txt, 'path', m.path,
    'group', CASE WHEN m.path IS NULL THEN '[]'::jsonb ELSE (SELECT coalesce(jsonb_agg(p.txt ORDER BY p.def_ord), '[]'::jsonb) FROM paths p WHERE p.sense_path = m.path) END,
    'examples', CASE WHEN m.path IS NULL THEN '[]'::jsonb ELSE private.synonym_sense_examples_v1(p_article, m.path) END) ORDER BY m.n), '[]'::jsonb)
  FROM m;
$function$
