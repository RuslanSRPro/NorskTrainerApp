-- 20261206200000_d10_c1206_04_atomic_job_intake_v1.sql  (C-1206-04, decided 06.12.2026, rule D74)
-- D74 «nothing is lost»: every word / expression of a job ends either fully enriched or in the problem list.
-- The intake wrote the job, then its items ONE request per item, then all source checks at the very end: a failure in
-- between left a job with part of its items and no checks (lost items, nothing in the problem list). Now:
--  1. public.d10_create_analysis_job_v1: the job, all items and their 5 source checks per item in ONE transaction
--     (the whole composition or nothing); called by analyze-text after planning (planning itself is unchanged).
--  2. lexeme_processing_jobs.request_key (unique): the same request again (double tap, retry after a lost answer)
--     returns the SAME job, never a second one (double job 13315e45 / 31294304 of 05.12).
-- Nothing else changes: stages 1 / 2, the 12 chains, per-item problems (D69, C-1206-03). Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '120s';

ALTER TABLE public.lexeme_processing_jobs ADD COLUMN IF NOT EXISTS request_key text;
CREATE UNIQUE INDEX IF NOT EXISTS d10_lexeme_processing_jobs_request_key_v1
  ON public.lexeme_processing_jobs (request_key) WHERE request_key IS NOT NULL;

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
  v_items integer;
  v_checks integer;
BEGIN
  IF p_request_key IS NULL OR p_request_key !~ '^[A-Za-z0-9_-]{8,100}$' THEN RAISE EXCEPTION 'D10_REQUEST_KEY_REQUIRED'; END IF;
  IF jsonb_typeof(p_items) IS DISTINCT FROM 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'D10_JOB_ITEMS_REQUIRED';
  END IF;

  -- one request key at a time; a repeated request returns the job of the first one
  PERFORM pg_advisory_xact_lock(hashtextextended('d10_job_request:' || p_request_key, 0));
  SELECT j.id, j.user_id::text INTO v_job, v_owner FROM public.lexeme_processing_jobs j WHERE j.request_key = p_request_key;
  IF FOUND THEN
    IF v_owner IS DISTINCT FROM p_user_id THEN RAISE EXCEPTION 'D10_REQUEST_KEY_OTHER_USER'; END IF;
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
SELECT 'request_key column' AS object, EXISTS (SELECT 1 FROM information_schema.columns
  WHERE table_schema = 'public' AND table_name = 'lexeme_processing_jobs' AND column_name = 'request_key') AS ok
UNION ALL SELECT 'request_key unique index', to_regclass('public.d10_lexeme_processing_jobs_request_key_v1') IS NOT NULL
UNION ALL SELECT 'd10_create_analysis_job_v1', to_regprocedure('public.d10_create_analysis_job_v1(text,text,text,text,jsonb,jsonb)') IS NOT NULL;
