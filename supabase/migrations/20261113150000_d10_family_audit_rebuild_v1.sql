-- 20261113150000_d10_family_audit_rebuild_v1.sql
-- D10 13.11.2026, C-1113-11 (вопрос 3, «Аудит = полная перезапись», D16; правило D15 «один раз за анализ»).
-- Аудит пересобирает семейство слова:
--   * d10_family_dictionary_roots_page_v3: корень считается обработанным, только если журнал семейства
--     (Ordbøkene / NAOB) записан ПОСЛЕ начала текущей задачи; наличие привязок больше не отсекает Ordbøkene;
--     возвращает job_started_at (fresh_since для naob-family-expressions-worker).
--   * d10_family_dictionary_record_v1 / d10_family_naob_record_v1: новая задача начинает попытки
--     (и частичные проходы NAOB) заново — сбои старых задач не делают корень сразу failed.
-- v2 остаётся (без вызовов из кода после деплоя job-orchestrator), удалить позже.
-- Пара: job-orchestrator (v3, force_refresh: true, fresh_since), naob-family-expressions-worker (fresh_since).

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
$function$;

CREATE OR REPLACE FUNCTION public.d10_family_dictionary_record_v1(p_job_id uuid, p_root_lexeme_id uuid, p_article_id bigint, p_ok boolean, p_detail jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_row private.d10_family_dictionary_runs_v1;
BEGIN
  IF p_root_lexeme_id IS NULL OR p_article_id IS NULL OR p_ok IS NULL THEN
    RAISE EXCEPTION 'INVALID_FAMILY_DICTIONARY_RECORD';
  END IF;
  INSERT INTO private.d10_family_dictionary_runs_v1 AS d
    (root_lexeme_id, article_id, status, attempts, last_job_id, detail)
  VALUES (p_root_lexeme_id, p_article_id, CASE WHEN p_ok THEN 'done' ELSE 'retry' END, 1, p_job_id,
    coalesce(p_detail, '{}'::jsonb))
  ON CONFLICT (root_lexeme_id, article_id) DO UPDATE
    -- C-1113-11: a new analysis starts its attempts again (attempts of older jobs do not count)
    SET attempts = CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 1 ELSE d.attempts + 1 END,
        status = CASE WHEN p_ok THEN 'done'
          WHEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 1 ELSE d.attempts + 1 END) >= 3 THEN 'failed'
          ELSE 'retry' END,
        last_job_id = p_job_id, detail = coalesce(p_detail, '{}'::jsonb), updated_at = now()
  RETURNING * INTO v_row;
  RETURN jsonb_build_object('ok', true, 'status', v_row.status, 'attempts', v_row.attempts);
END;
$function$;

CREATE OR REPLACE FUNCTION public.d10_family_naob_record_v1(p_job_id uuid, p_root_lexeme_id uuid, p_ok boolean, p_slugs text[] DEFAULT '{}'::text[], p_detail jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
DECLARE
  v_row private.d10_family_naob_runs_v1;
  v_partial boolean := p_ok AND coalesce(p_detail->>'status', '') = 'partial';
  v_cap constant integer := 12;
BEGIN
  IF p_root_lexeme_id IS NULL OR p_ok IS NULL THEN RAISE EXCEPTION 'INVALID_FAMILY_NAOB_RECORD'; END IF;
  INSERT INTO private.d10_family_naob_runs_v1 AS d (root_lexeme_id, status, attempts, slugs, last_job_id, detail,
    updated_at, partial_passes)
  VALUES (p_root_lexeme_id, CASE WHEN v_partial THEN 'retry' WHEN p_ok THEN 'done' ELSE 'retry' END,
    CASE WHEN v_partial THEN 0 ELSE 1 END, coalesce(p_slugs, '{}'), p_job_id, coalesce(p_detail, '{}'::jsonb),
    CASE WHEN v_partial THEN now() - interval '3 minutes' ELSE now() END, CASE WHEN v_partial THEN 1 ELSE 0 END)
  -- C-1113-11: a new analysis (other last_job_id) starts attempts and partial passes again
  ON CONFLICT (root_lexeme_id) DO UPDATE
    SET attempts = CASE WHEN v_partial THEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.attempts END)
          ELSE (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.attempts END) + 1 END,
        partial_passes = CASE WHEN v_partial THEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1
          WHEN p_ok THEN 0
          ELSE (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) END,
        status = CASE
          WHEN v_partial AND (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1 >= v_cap
            THEN 'done'   -- D10_naob_reference_v2: cap
          WHEN v_partial THEN 'retry' WHEN p_ok THEN 'done'
          WHEN (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.attempts END) + 1 >= 3 THEN 'failed'
          ELSE 'retry' END,
        slugs = CASE WHEN p_ok THEN coalesce(p_slugs, '{}') ELSE d.slugs END,
        last_job_id = p_job_id,
        detail = coalesce(p_detail, '{}'::jsonb)
          || CASE WHEN v_partial AND (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1 >= v_cap
               THEN '{"partial_cap": true}'::jsonb ELSE '{}'::jsonb END,
        -- a partial run is eligible again at once (the 2-minute pause is only after a failure)
        updated_at = CASE WHEN v_partial AND (CASE WHEN d.last_job_id IS DISTINCT FROM p_job_id THEN 0 ELSE d.partial_passes END) + 1 < v_cap
          THEN now() - interval '3 minutes' ELSE now() END
  RETURNING * INTO v_row;
  RETURN jsonb_build_object('ok', true, 'status', v_row.status, 'attempts', v_row.attempts, 'partial', v_partial,
    'partial_passes', v_row.partial_passes);
END;
$function$;

REVOKE ALL ON FUNCTION public.d10_family_dictionary_roots_page_v3(uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_family_dictionary_roots_page_v3(uuid, integer) TO service_role;
