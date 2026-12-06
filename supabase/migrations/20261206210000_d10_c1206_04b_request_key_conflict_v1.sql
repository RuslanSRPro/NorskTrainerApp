-- 20261206210000_d10_c1206_04b_request_key_conflict_v1.sql  (C-1206-04b, 06.12.2026, after 20261206200000_..._04)
-- Review of C-1206-04: the same request key with another text or another mode (text / word list) returns an explicit
-- conflict (D10_REQUEST_KEY_CONFLICT -> analyze-text answers 409) instead of the job of the first request.
-- Only public.d10_create_analysis_job_v1 is replaced; safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

CREATE OR REPLACE FUNCTION public.d10_create_analysis_job_v1(
  p_text text, p_user_id text, p_ingestion_version text, p_request_key text, p_items jsonb, p_summary jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET statement_timeout TO '120s'
AS $function$
DECLARE
  v_job uuid;
  v_owner text;
  v_text text;
  v_list text;
  v_items integer;
  v_checks integer;
BEGIN
  IF p_request_key IS NULL OR p_request_key !~ '^[A-Za-z0-9_-]{8,100}$' THEN RAISE EXCEPTION 'D10_REQUEST_KEY_REQUIRED'; END IF;
  IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'D10_JOB_ITEMS_REQUIRED';
  END IF;

  -- one request key at a time; a repeated request returns the job of the first one
  PERFORM pg_advisory_xact_lock(hashtextextended('d10_job_request:' || p_request_key, 0));
  SELECT j.id, j.user_id::text, j.input_text, j.summary->>'isolated_mode' INTO v_job, v_owner, v_text, v_list
  FROM public.lexeme_processing_jobs j WHERE j.request_key = p_request_key;
  IF FOUND THEN
    IF v_owner IS DISTINCT FROM p_user_id THEN RAISE EXCEPTION 'D10_REQUEST_KEY_OTHER_USER'; END IF;
    -- C-1206-04b: the same key with another text or another mode (text / word list) is a conflict, never that job
    IF v_text IS DISTINCT FROM p_text OR v_list IS DISTINCT FROM (p_summary->>'isolated_mode') THEN
      RAISE EXCEPTION 'D10_REQUEST_KEY_CONFLICT';
    END IF;
    RETURN jsonb_build_object('job_id', v_job, 'reused', true,
      'items', (SELECT count(*) FROM public.lexeme_processing_items i WHERE i.job_id = v_job));
  END IF;

  v_job := public.create_empty_text_analysis_job(p_text, p_user_id, p_ingestion_version);
  UPDATE public.lexeme_processing_jobs SET request_key = p_request_key WHERE id = v_job;

  CREATE TEMP TABLE IF NOT EXISTS d10_intake_rows_v1 (id uuid, ord bigint, r jsonb) ON COMMIT DROP;
  TRUNCATE d10_intake_rows_v1;
  INSERT INTO d10_intake_rows_v1
  SELECT gen_random_uuid(), t.ord, t.r FROM jsonb_array_elements(p_items) WITH ORDINALITY AS t(r, ord);

  -- the same fields analyze-text wrote per item before (intake-rows.ts)
  INSERT INTO public.lexeme_processing_items (id, job_id, expression_id, lexeme_id, raw_input, normalized_input,
    normalized_lemma, surface_form, pos, match_type, status, current_stage, attempt_count, max_attempts, result_summary)
  SELECT x.id, v_job, nullif(x.r->>'expression_id', '')::uuid, nullif(x.r->>'lexeme_id', '')::uuid,
    x.r->>'raw_input', x.r->>'normalized_input', x.r->>'normalized_lemma', x.r->>'surface_form', nullif(x.r->>'pos', ''),
    coalesce(nullif(x.r->>'match_type', ''), 'token'), coalesce(nullif(x.r->>'status', ''), 'pending'),
    coalesce(nullif(x.r->>'current_stage', ''), 'source_checks'), 0, 3, coalesce(x.r->'result_summary', '{}'::jsonb)
  FROM d10_intake_rows_v1 x ORDER BY x.ord;
  GET DIAGNOSTICS v_items = ROW_COUNT;

  INSERT INTO public.lexeme_source_checks (job_id, item_id, lexeme_id, source, stage, query, surface_form, query_type,
    status, attempt_count, max_attempts, evidence, urls, verification_version)
  SELECT v_job, x.id, nullif(x.r->>'check_lexeme_id', '')::uuid, s.source, 'lemma', x.r->>'check_query',
    x.r->>'surface_form', coalesce(nullif(x.r->>'match_type', ''), 'token'), 'pending', 0, 3, '{}'::jsonb, '[]'::jsonb, 1
  FROM d10_intake_rows_v1 x
  CROSS JOIN unnest(ARRAY['NAOB', 'Ordbokene', 'Lexin', 'Språkrådet', 'Wiktionary']) WITH ORDINALITY AS s(source, so)
  WHERE coalesce((x.r->>'source_checks')::boolean, false)
  ORDER BY x.ord, s.so;
  GET DIAGNOSTICS v_checks = ROW_COUNT;

  -- an already verified unit (skip path) goes to the semantic enrichment queue, as before
  INSERT INTO public.lexeme_semantic_enrichment (lexeme_id, status, updated_at)
  SELECT DISTINCT (x.r->>'enqueue_id')::uuid, 'pending', now() FROM d10_intake_rows_v1 x
  WHERE x.r->>'enqueue_kind' = 'lexeme' AND nullif(x.r->>'enqueue_id', '') IS NOT NULL
  ON CONFLICT (lexeme_id) DO UPDATE SET status = 'pending', updated_at = now();
  INSERT INTO public.expression_semantic_enrichment (expression_id, status, updated_at)
  SELECT DISTINCT (x.r->>'enqueue_id')::uuid, 'pending', now() FROM d10_intake_rows_v1 x
  WHERE x.r->>'enqueue_kind' = 'expression' AND nullif(x.r->>'enqueue_id', '') IS NOT NULL
  ON CONFLICT (expression_id) DO UPDATE SET status = 'pending', updated_at = now();

  UPDATE public.lexeme_processing_jobs
  SET total_items = v_items, summary = coalesce(p_summary, '{}'::jsonb), updated_at = now()
  WHERE id = v_job;

  RETURN jsonb_build_object('job_id', v_job, 'reused', false, 'items', v_items, 'source_checks', v_checks);
END
$function$;
REVOKE ALL ON FUNCTION public.d10_create_analysis_job_v1(text, text, text, text, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_create_analysis_job_v1(text, text, text, text, jsonb, jsonb) TO service_role;

-- Check (read-only)
SELECT 'conflict check in d10_create_analysis_job_v1' AS object,
  pg_get_functiondef('public.d10_create_analysis_job_v1(text,text,text,text,jsonb,jsonb)'::regprocedure) LIKE '%D10_REQUEST_KEY_CONFLICT%' AS ok;

-- Read-only (D74 check after query 980): the only non-final state of finished jobs since 25.11 was source_checks/done
-- (10 items of one job: få opp, holde seg ...). get_job_problem_items_v2 lists such items as not_processed only when the
-- job status is completed / needs_manual_review - this shows the status of that job.
SELECT j.id AS job_id, j.status, j.created_at::date AS created, count(*) AS items_at_source_checks,
  j.status IN ('completed', 'needs_manual_review') AS listed_as_not_processed
FROM public.lexeme_processing_items i
JOIN public.lexeme_processing_jobs j ON j.id = i.job_id
WHERE j.created_at >= '2026-11-25' AND i.current_stage = 'source_checks' AND i.status = 'done'
  AND j.status IN ('completed', 'needs_manual_review', 'ready', 'done', 'partial')
GROUP BY 1, 2, 3;
