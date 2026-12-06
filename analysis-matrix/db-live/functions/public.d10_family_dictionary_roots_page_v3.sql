-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_limit integer
CREATE OR REPLACE FUNCTION public.d10_family_dictionary_roots_page_v3(p_job_id uuid, p_limit integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_roots jsonb;
  v_total integer;
  v_started timestamptz;
BEGIN
  IF p_job_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 10 THEN
    RAISE EXCEPTION 'INVALID_FAMILY_DICTIONARY_REQUEST';
  END IF;
  -- C-1113-11: start of this analysis (rule D15); only journal rows written after it count as done
  SELECT j.created_at INTO v_started FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF v_started IS NULL THEN RAISE EXCEPTION 'FAMILY_DICTIONARY_JOB_NOT_FOUND'; END IF;

  WITH verified_roots AS MATERIALIZED (
    SELECT DISTINCT l.id AS lexeme_id, l.lemma, l.pos::text AS pos,
      root_article.article_id::bigint AS article_id
    FROM public.lexeme_processing_items i
    -- C-1117-11: noun roots too (their family is filtered at injection)
    JOIN public.lexemes l ON l.id = i.lexeme_id AND l.pos IN ('verb', 'noun', 'adjective') /* C-1201-18 */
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
      -- C-1114-05 (decided 14.11): not for stage-2 items (synonyms / family 360 added in stage 2; depth 1)
      AND NOT public.d10_item_stage2_v1(i.id)
  ), flagged AS (
    SELECT r.*,
      -- C-1113-11: existing bindings no longer skip the root; done / failed count only within this analysis
      (NOT EXISTS (SELECT 1 FROM private.d10_family_dictionary_runs_v1 d
          WHERE d.root_lexeme_id = r.lexeme_id AND d.article_id = r.article_id
            AND ((d.status IN ('done', 'failed') AND d.updated_at >= v_started)
                 OR (d.status = 'retry' AND d.updated_at > now() - interval '2 minutes')))) AS need_ordbokene,
      (NOT EXISTS (SELECT 1 FROM private.d10_family_naob_runs_v1 n
          WHERE n.root_lexeme_id = r.lexeme_id
            AND ((n.status IN ('done', 'failed') AND n.updated_at >= v_started)
                 OR (n.status = 'retry' AND n.updated_at > now() - interval '2 minutes')))) AS need_naob
    FROM verified_roots r
  ), need AS (
    -- NAOB is per verb, not per article: one row per verb carries it
    SELECT f.lexeme_id, f.lemma, f.pos, f.article_id, f.need_ordbokene,
      f.need_naob AND f.article_id = min(f.article_id) OVER (PARTITION BY f.lexeme_id) AS need_naob
    FROM flagged f
  ), todo AS (
    SELECT * FROM need WHERE need_ordbokene OR need_naob
  )
  SELECT (SELECT count(*) FROM todo),
    coalesce((SELECT jsonb_agg(jsonb_build_object('lexeme_id', t.lexeme_id, 'lemma', t.lemma, 'pos', t.pos,
        'article_id', t.article_id, 'need_ordbokene', t.need_ordbokene, 'need_naob', t.need_naob)
        ORDER BY t.lemma, t.article_id)
      FROM (SELECT * FROM todo ORDER BY lemma, article_id LIMIT p_limit) t), '[]'::jsonb)
  INTO v_total, v_roots;

  RETURN jsonb_build_object('ok', true, 'roots', v_roots,
    'remaining', greatest(v_total - jsonb_array_length(v_roots), 0),
    'job_started_at', v_started);
END;
$function$
