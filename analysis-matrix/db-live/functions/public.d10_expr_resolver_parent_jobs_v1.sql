-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.d10_expr_resolver_parent_jobs_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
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
END $function$
