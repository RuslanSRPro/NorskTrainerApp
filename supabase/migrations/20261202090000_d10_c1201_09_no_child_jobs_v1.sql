-- 20261202090000_d10_c1201_09_no_child_jobs_v1.sql  (C-1201-09, decided 02.12.2026)
-- No child jobs (rule of the user: in principle there are none). The two functions that still made them
-- (d10_synonym_dispatch_v1: 76 jobs in 30 days; d10_expr_resolver_parent_jobs_v1: 36, the last one "agn" on 01.12) now
-- PARK the candidate like the unfinished synonyms of stage 2 (C-1114-09, C-1122-11: manual run only): not_dispatchable,
-- needs_manual_review, verification_evidence.stage2_unfinished = its job, reason no_child_job_manual_only. Nothing is
-- deleted. The manual run is an ordinary analysis of the target words started by the app; the new
-- d10_synonym_rerun_by_analysis_v1 marks the candidates with that job and, when the job ends, d10_synonym_after_job_v1
-- gives them back to the dispatcher (ready targets are recorded, unready ones are parked again).
-- Report (get_job_problem_items_v2): parked synonyms are "synonym_unfinished" (were shown as "synonym_not_found");
-- C-1201-08 gap: a review refusal recorded in this job is a final decision of the card (its consequences too).
-- Anchored patches of the live text (pg_get_functiondef): each anchor must match exactly once, else nothing changes.
-- Backup of the old texts: private.d10_c120109_backup_v1. Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS private.d10_c120109_backup_v1(key text PRIMARY KEY, payload text, created_at timestamptz DEFAULT now());
INSERT INTO private.d10_c120109_backup_v1(key, payload)
SELECT 'fn:' || p.oid::regprocedure::text, pg_get_functiondef(p.oid)
FROM pg_proc p WHERE p.oid IN ('public.d10_synonym_dispatch_v1(uuid)'::regprocedure,
  'public.d10_synonym_after_job_v1(uuid)'::regprocedure, 'public.d10_expr_resolver_parent_jobs_v1()'::regprocedure,
  'public.get_job_problem_items_v2(uuid)'::regprocedure)
ON CONFLICT (key) DO NOTHING;

-- 1) dispatcher: the child-job creation block -> park the target's candidates
DO $do$
DECLARE v_def text; v_new text; v_n integer;
  v_anchor constant text := '-- the child job is created with the first target that needs work\s*\n\s*IF v_job IS NULL THEN.*?RETURNING id INTO v_job;\s*\n\s*END IF;';
  v_repl constant text := $r$-- C-1201-09 (decided 02.12.2026): no child jobs. A target that would need one is PARKED like the
    -- unfinished synonyms of stage 2 (C-1114-09 / C-1122-11): manual run only (the app runs the words as an ordinary
    -- analysis, d10_synonym_rerun_by_analysis_v1); visible in its job report and in the unresolved synonyms.
    UPDATE public.synonym_candidate_queue c SET dispatch_status = 'not_dispatchable', stage1_status = 'needs_manual_review',
      verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb) || jsonb_build_object(
        'stage2_unfinished', c.source_job_id, 'stage2_unfinished_at', now(),
        'stage2_unfinished_reason', 'no_child_job_manual_only'),
      updated_at = now()
    WHERE c.dispatch_status = 'pending' AND NOT (coalesce(c.verification_evidence, '{}'::jsonb) ? 'stage2_unfinished')
      AND c.source_active AND c.origin_depth = 0
      AND lower(btrim(c.target_text)) = v_target.norm AND c.target_kind = v_target.kind;
    v_not := v_not + 1;
    CONTINUE;$r$;
BEGIN
  v_def := pg_get_functiondef('public.d10_synonym_dispatch_v1(uuid)'::regprocedure);
  IF position('no_child_job_manual_only' in v_def) > 0 THEN RAISE NOTICE 'dispatch already patched'; RETURN; END IF;
  SELECT count(*) INTO v_n FROM regexp_matches(v_def, v_anchor, 'g');
  IF v_n <> 1 THEN RAISE EXCEPTION 'C120109_DISPATCH_ANCHOR_MATCHES_%', v_n; END IF;
  v_new := regexp_replace(v_def, v_anchor, v_repl);
  EXECUTE v_new;
END $do$;

-- 2) after a job: candidates re-run by this job (manual run) go back to the dispatcher before it runs
DO $do$
DECLARE v_def text; v_n integer;
  v_anchor constant text := '  v_dispatch := public.d10_synonym_dispatch_v1(p_job_id);';
  v_repl constant text := $r$  -- C-1201-09: synonyms the user re-ran as an ordinary analysis (this job) go back to the dispatcher now that their
  -- target words went through it: ready targets are recorded (skipped_ready), unready ones are parked again
  UPDATE public.synonym_candidate_queue c SET dispatch_status = 'pending', stage1_status = 'candidate', child_job_id = NULL,
    verification_evidence = (c.verification_evidence - 'stage2_unfinished' - 'stage2_unfinished_at' - 'stage2_unfinished_reason')
      || jsonb_build_object('manual_rerun_done_at', now()),
    updated_at = now()
  WHERE c.verification_evidence ->> 'manual_rerun_job' = p_job_id::text AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  v_dispatch := public.d10_synonym_dispatch_v1(p_job_id);$r$;
BEGIN
  v_def := pg_get_functiondef('public.d10_synonym_after_job_v1(uuid)'::regprocedure);
  IF position('manual_rerun_job' in v_def) > 0 THEN RAISE NOTICE 'after_job already patched'; RETURN; END IF;
  v_n := (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor);
  IF v_n <> 1 THEN RAISE EXCEPTION 'C120109_AFTER_JOB_ANCHOR_MATCHES_%', v_n; END IF;
  EXECUTE replace(v_def, v_anchor, v_repl);
END $do$;

-- 3) head words / words of the resolver: park instead of a child job (the same lock as the dispatcher)
CREATE OR REPLACE FUNCTION public.d10_expr_resolver_parent_jobs_v1()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
-- C-1201-09 (decided 02.12.2026): never creates a job (was: child job "expression_head_words"). Expressions waiting for
-- a head word and synonym words without a card that no job owns (C-1114-07 ownership: d10_resolution_owned_v1) are
-- PARKED for a manual run (C-1122-11), like the unfinished synonyms of stage 2.
DECLARE
  v_cfg public.synonym_pipeline_config%rowtype;
  v_heads integer := 0;
  v_words integer := 0;
  v_cands integer := 0;
  v_n integer;
BEGIN
  SELECT * INTO STRICT v_cfg FROM public.synonym_pipeline_config WHERE singleton;
  IF NOT v_cfg.pipeline_enabled THEN RETURN jsonb_build_object('ok', true, 'job', NULL, 'reason', 'pipeline_disabled'); END IF;
  PERFORM pg_advisory_xact_lock(20261027, 2);   -- the dispatcher's lock

  CREATE TEMP TABLE IF NOT EXISTS d10_c120109_heads(norm_text text) ON COMMIT DROP;
  TRUNCATE d10_c120109_heads;
  INSERT INTO d10_c120109_heads
  SELECT r.norm_text FROM public.synonym_expression_resolution_v1 r
  WHERE r.status = 'parent_needed' AND coalesce(r.parent_lemma, '') <> ''
    AND NOT public.d10_resolution_owned_v1(r.norm_text, 'expression');
  GET DIAGNOSTICS v_heads = ROW_COUNT;
  UPDATE public.synonym_candidate_queue c SET dispatch_status = 'not_dispatchable', stage1_status = 'needs_manual_review',
    verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb) || jsonb_build_object(
      'stage2_unfinished', c.source_job_id, 'stage2_unfinished_at', now(),
      'stage2_unfinished_reason', 'no_child_job_manual_only', 'resolver', 'head_word_needed'),
    updated_at = now()
  FROM d10_c120109_heads h
  WHERE c.dispatch_status = 'awaiting_parent' AND c.target_kind = 'expression' AND lower(btrim(c.target_text)) = h.norm_text;
  GET DIAGNOSTICS v_n = ROW_COUNT; v_cands := v_cands + v_n;
  UPDATE public.synonym_expression_resolution_v1 r SET status = 'failed', last_error = 'no_child_job_manual_only',
    updated_at = now()
  FROM d10_c120109_heads h WHERE r.norm_text = h.norm_text AND r.status = 'parent_needed';

  CREATE TEMP TABLE IF NOT EXISTS d10_c120109_words(norm_text text) ON COMMIT DROP;
  TRUNCATE d10_c120109_words;
  INSERT INTO d10_c120109_words
  SELECT r.norm_text FROM public.synonym_expression_resolution_v1 r
  WHERE r.status = 'word_ready' AND r.kind = 'word' AND NOT public.d10_resolution_owned_v1(r.norm_text, 'lexeme');
  GET DIAGNOSTICS v_words = ROW_COUNT;
  UPDATE public.synonym_candidate_queue c SET dispatch_status = 'not_dispatchable', stage1_status = 'needs_manual_review',
    verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb) || jsonb_build_object(
      'stage2_unfinished', c.source_job_id, 'stage2_unfinished_at', now(),
      'stage2_unfinished_reason', 'no_child_job_manual_only', 'resolver', 'word_without_card'),
    updated_at = now()
  FROM d10_c120109_words w
  WHERE c.dispatch_status = 'awaiting_parent' AND c.origin_depth = 0 AND c.target_kind = 'lexeme'
    AND lower(btrim(c.target_text)) = w.norm_text;
  GET DIAGNOSTICS v_n = ROW_COUNT; v_cands := v_cands + v_n;
  -- the parts of speech stay in word_pos; a later run of the word asks the resolver again (status resolved)
  UPDATE public.synonym_expression_resolution_v1 r SET status = 'resolved', updated_at = now()
  FROM d10_c120109_words w WHERE r.norm_text = w.norm_text AND r.status = 'word_ready';

  RETURN jsonb_build_object('ok', true, 'job', NULL, 'parked_head_words', v_heads, 'parked_words', v_words,
    'parked_candidates', v_cands);
END $fn$;

-- 4) manual run from the app: the candidates are marked with the ordinary analysis job of their target words
CREATE OR REPLACE FUNCTION public.d10_synonym_rerun_by_analysis_v1(p_candidate_ids uuid[], p_job_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
DECLARE v_owner uuid; v_n integer;
BEGIN
  IF coalesce(cardinality(p_candidate_ids), 0) = 0 THEN RETURN jsonb_build_object('ok', true, 'marked', 0); END IF;
  IF cardinality(p_candidate_ids) > 1000 THEN RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_CANDIDATES'); END IF;
  SELECT j.user_id INTO v_owner FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'JOB_NOT_FOUND'); END IF;
  IF session_user NOT IN ('postgres', 'supabase_admin') AND auth.role() IS DISTINCT FROM 'service_role'
     AND v_owner IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'JOB_NOT_OWNED';
  END IF;
  UPDATE public.synonym_candidate_queue c SET verification_evidence = coalesce(c.verification_evidence, '{}'::jsonb)
      || jsonb_build_object('manual_rerun_job', p_job_id, 'manual_rerun_at', now()), updated_at = now()
  WHERE c.id = ANY (p_candidate_ids) AND c.origin_depth = 0
    AND (c.dispatch_status = 'not_dispatchable'
      OR (c.dispatch_status IN ('enrichment_done', 'skipped_ready') AND c.target_entity_ids = '[]'::jsonb));
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('ok', true, 'marked', v_n, 'job_id', p_job_id);
END $fn$;
REVOKE ALL ON FUNCTION public.d10_synonym_rerun_by_analysis_v1(uuid[], uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.d10_synonym_rerun_by_analysis_v1(uuid[], uuid) TO authenticated, service_role;

-- 5) report v2: parked synonyms as "synonym_unfinished"; a review refusal recorded in this job is a final decision
CREATE OR REPLACE FUNCTION public.get_job_problem_items_v2(p_job_id uuid)
RETURNS TABLE(lemma text, kind text, reason text, detail text, lexeme_id uuid, is_final boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
#variable_conflict use_column
BEGIN
  RETURN QUERY
  WITH r AS MATERIALIZED (SELECT * FROM public.get_job_problem_items_v1(p_job_id)),
  parked AS MATERIALIZED (
    SELECT lower(btrim(c.target_text)) AS t, min(c.target_text) AS txt,
           CASE WHEN bool_or(c.target_kind = 'expression') THEN 'expression' ELSE 'word' END AS k,
           min(c.verification_evidence ->> 'stage2_unfinished_reason') AS why
    FROM public.synonym_candidate_queue c
    WHERE c.source_job_id = p_job_id AND c.dispatch_status = 'not_dispatchable'
      AND c.verification_evidence ? 'stage2_unfinished'
    GROUP BY 1),
  x AS (
    SELECT r.lemma, r.kind, r.reason, r.detail, r.lexeme_id FROM r
    WHERE NOT (r.reason IN ('synonym_not_found', 'synonym_unfinished')
               AND lower(btrim(r.lemma)) IN (SELECT parked.t FROM parked))
    UNION ALL
    SELECT parked.txt, parked.k, 'synonym_unfinished', parked.why, NULL::uuid FROM parked),
  roots AS (
    SELECT DISTINCT x.lexeme_id AS card FROM x
    WHERE x.lexeme_id IS NOT NULL AND x.reason <> 'example_reserve' AND public.d10_problem_is_final_v1(x.reason, x.detail)
    UNION
    -- C-1201-09: the review refusal recorded in THIS job (its report row may be hidden by the C-1113-23 rule when a
    -- translation-only pass wrote the translation later in the job: "så" noun, example rejected)
    SELECT rr.lexeme_id FROM private.d10_ai_review_rejections_v1 rr
    WHERE rr.job_id = p_job_id AND public.d10_problem_is_final_v1(rr.reason, NULL))
  SELECT x.lemma, x.kind, x.reason, x.detail, x.lexeme_id,
         public.d10_problem_is_final_v1(x.reason, x.detail)
         OR (x.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
             AND coalesce(x.detail, '') NOT LIKE 'reference card:%'
             AND EXISTS (SELECT 1 FROM roots WHERE roots.card = x.lexeme_id))
  FROM x ORDER BY x.reason, x.lemma;
END $fn$;

-- Check (read-only, light)
SELECT 'dispatch patched' AS part, (position('no_child_job_manual_only' in pg_get_functiondef('public.d10_synonym_dispatch_v1(uuid)'::regprocedure)) > 0
   AND position('''d10_synonym_dispatch_v1'', ''origin_type''' in pg_get_functiondef('public.d10_synonym_dispatch_v1(uuid)'::regprocedure)) = 0)::text AS detail
UNION ALL
SELECT 'after_job patched', (position('manual_rerun_job' in pg_get_functiondef('public.d10_synonym_after_job_v1(uuid)'::regprocedure)) > 0)::text
UNION ALL
SELECT 'job inserts left in synonym functions', coalesce(string_agg(p.proname, ', '), 'none')
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.proname IN ('d10_synonym_dispatch_v1', 'd10_expr_resolver_parent_jobs_v1', 'd10_synonym_after_job_v1')
  AND p.prosrc ~* 'insert\s+into\s+public\.lexeme_processing_jobs'
UNION ALL
SELECT 'grants rerun_by_analysis', (SELECT string_agg(DISTINCT x.grantee::regrole::text, ',' ORDER BY x.grantee::regrole::text)
  FROM pg_proc p, aclexplode(p.proacl) x WHERE p.oid = 'public.d10_synonym_rerun_by_analysis_v1(uuid[],uuid)'::regprocedure);
