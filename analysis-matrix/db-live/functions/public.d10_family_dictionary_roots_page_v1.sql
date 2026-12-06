-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_limit integer
CREATE OR REPLACE FUNCTION public.d10_family_dictionary_roots_page_v1(p_job_id uuid, p_limit integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_roots jsonb;
  v_total integer;
BEGIN
  IF p_job_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_DICTIONARY_REQUEST';
  END IF;

  WITH verified_roots AS MATERIALIZED (
    SELECT DISTINCT l.id AS lexeme_id, l.lemma, l.pos::text AS pos,
      root_article.article_id::bigint AS article_id
    FROM public.lexeme_processing_items i
    JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos = 'verb'
    JOIN public.lexeme_source_checks sc ON sc.item_id = i.id
      AND sc.job_id = p_job_id AND sc.source = 'Ordbokene'
      AND sc.status = 'done' AND sc.found IS TRUE
      AND sc.registered_entry IS TRUE AND sc.whole_unit_match IS TRUE
      AND sc.query_type = 'token'
    CROSS JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN sc.evidence->'raw_preview'->'article_ids' ELSE '[]'::jsonb END
    ) AS root_article(article_id)
    WHERE i.job_id = p_job_id AND i.match_type = 'token'
      AND i.status = 'done' AND i.current_stage = 'semantic_audit'
      AND i.result_summary->>'promotion_status' = 'promoted'
      AND lower(btrim(i.normalized_lemma)) = lower(btrim(l.lemma))
      AND sc.evidence->'raw_preview'->>'dictionary_code' = 'bm'
      AND sc.evidence->'raw_preview'->>'pos' = l.pos
      AND lower(btrim(sc.evidence->'raw_preview'->>'canonical_lemma')) = lower(btrim(l.lemma))
      AND CASE WHEN jsonb_typeof(sc.evidence->'raw_preview'->'article_ids') = 'array'
        THEN jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') = 1
          OR (jsonb_array_length(sc.evidence->'raw_preview'->'article_ids') > 1
              AND sc.evidence->'raw_preview'->>'article_selection' = 'bound_lexeme_article_set')
        ELSE false END
      AND root_article.article_id ~ '^[0-9]+$'
  ), need AS (
    SELECT r.* FROM verified_roots r
    WHERE NOT EXISTS (SELECT 1 FROM private.lexeme360_expression_roots_v1 b
        WHERE b.root_lexeme_id = r.lexeme_id AND b.source_article_id = r.article_id
          AND b.dictionary_code = 'bm' AND b.source_kind = 'ordbokene_parent_article')
      AND NOT EXISTS (SELECT 1 FROM private.d10_family_dictionary_runs_v1 d
        WHERE d.root_lexeme_id = r.lexeme_id AND d.article_id = r.article_id
          AND (d.status IN ('done', 'failed')
               OR (d.status = 'retry' AND d.updated_at > now() - interval '2 minutes')))
  )
  SELECT (SELECT count(*) FROM need),
    coalesce((SELECT jsonb_agg(jsonb_build_object('lexeme_id', n.lexeme_id, 'lemma', n.lemma,
        'pos', n.pos, 'article_id', n.article_id) ORDER BY n.lemma, n.article_id)
      FROM (SELECT * FROM need ORDER BY lemma, article_id LIMIT p_limit) n), '[]'::jsonb)
  INTO v_total, v_roots;

  RETURN jsonb_build_object('ok', true, 'roots', v_roots,
    'remaining', greatest(v_total - jsonb_array_length(v_roots), 0));
END;
$function$
