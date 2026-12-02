-- 20261202180000_d10_c1201_12_promotion_role_and_unfinished_report_v1.sql  (C-1201-12, 02.12.2026)
-- 1) HTTP 500 of job-orchestrator (job 5bd9b367, 9 answers in 1-8 s, then the stage was skipped): C-1201-11 called
--    private.d10_bind_orphan_expression_items_v1 from promote_verification_results_for_job, which runs with the rights
--    of its caller (service_role from the orchestrator); the private function had no grant for that role ->
--    "permission denied", the whole promotion page failed. The 889 probe ran as postgres and did not see it.
--    Now: public.d10_bind_orphan_expression_items_v1 (SECURITY DEFINER, EXECUTE for service_role only) and the
--    promotion calls it. The patch is switched on ONLY if the patched promotion passes a probe AS service_role on the
--    stuck items of job 5bd9b367 (sub-transaction, always rolled back).
-- 2) A finished job whose items never left source_checks reported nothing: get_job_problem_items_v2 adds them as
--    not_processed (visible, not final), and a skipped orchestrator stage as step_skipped.
-- Safe to run again.
SET lock_timeout = '5s'; SET statement_timeout = '120s';
CREATE TEMP TABLE IF NOT EXISTS c120112_out(step text, detail text);
TRUNCATE c120112_out;

INSERT INTO c120112_out SELECT 'service_role: usage on schema private', has_schema_privilege('service_role', 'private', 'USAGE')::text;
INSERT INTO c120112_out SELECT 'service_role: execute private bind',
  CASE WHEN has_schema_privilege('service_role', 'private', 'USAGE')
       THEN has_function_privilege('service_role', 'private.d10_bind_orphan_expression_items_v1(uuid,uuid[])', 'EXECUTE')::text
       ELSE 'false (no schema usage)' END;

CREATE OR REPLACE FUNCTION public.d10_bind_orphan_expression_items_v1(p_job_id uuid, p_item_ids uuid[])
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public, private AS $fn$
  -- C-1201-12: the promotion runs as its caller (service_role); this owner-rights entry point is the one it calls
  SELECT private.d10_bind_orphan_expression_items_v1(p_job_id, p_item_ids)
$fn$;
REVOKE ALL ON FUNCTION public.d10_bind_orphan_expression_items_v1(uuid, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.d10_bind_orphan_expression_items_v1(uuid, uuid[]) TO service_role;

-- probe AS service_role: a temporary patched copy of the live promotion on the stuck items of job 5bd9b367
DO $do$
DECLARE v_def text; v_err text; v_state text; v_ctx text; v_res text; v_items text;
  v_anchor constant text := 'ORDER BY i\.id LIMIT greatest\(1,least\(coalesce\(p_limit,10\),50\)\)\s*\n\s*\) page;';
BEGIN
  v_def := pg_get_functiondef('public.promote_verification_results_for_job(uuid,integer)'::regprocedure);
  IF position('d10_bind_orphan_expression_items_v1' in v_def) = 0 THEN
    v_def := regexp_replace(v_def, v_anchor, $r$\&
  PERFORM public.d10_bind_orphan_expression_items_v1(p_job_id, v_item_ids);$r$);
  END IF;
  v_def := replace(v_def, 'FUNCTION public.promote_verification_results_for_job(', 'FUNCTION pg_temp.c120112_promote_probe(');
  EXECUTE v_def;
  EXECUTE 'GRANT EXECUTE ON FUNCTION pg_temp.c120112_promote_probe(uuid, integer) TO service_role';
  BEGIN
    SET LOCAL ROLE service_role;
    SELECT pg_temp.c120112_promote_probe('5bd9b367-324f-4396-8897-9afd805ef86e', 10)::text INTO v_res;
    SELECT string_agg(coalesce(i.normalized_lemma, '?') || ': ' || coalesce(i.result_summary ->> 'promotion_status', '-'),
      ' | ' ORDER BY i.normalized_lemma) INTO v_items
    FROM public.lexeme_processing_items i WHERE i.job_id = '5bd9b367-324f-4396-8897-9afd805ef86e';
    RAISE EXCEPTION 'C120112_PROBE_ROLLBACK' USING DETAIL = coalesce(v_res, '-') || ' || ' || coalesce(v_items, '-');
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT, v_state = RETURNED_SQLSTATE, v_ctx = PG_EXCEPTION_CONTEXT, v_res = PG_EXCEPTION_DETAIL;
    INSERT INTO c120112_out VALUES (CASE WHEN v_err = 'C120112_PROBE_ROLLBACK' THEN 'probe as service_role: OK' ELSE 'probe as service_role: ERROR' END,
      CASE WHEN v_err = 'C120112_PROBE_ROLLBACK' THEN left(v_res, 2500) ELSE v_state || ': ' || v_err || ' | ' || left(v_ctx, 1200) END);
  END;
END $do$;

-- switch the binding on in the live promotion only after a passing probe
DO $do$
DECLARE v_def text; v_n integer;
  v_anchor constant text := 'ORDER BY i\.id LIMIT greatest\(1,least\(coalesce\(p_limit,10\),50\)\)\s*\n\s*\) page;';
BEGIN
  IF NOT EXISTS (SELECT 1 FROM c120112_out WHERE step = 'probe as service_role: OK') THEN
    INSERT INTO c120112_out VALUES ('promotion patch', 'NOT switched on (probe did not pass)'); RETURN;
  END IF;
  v_def := pg_get_functiondef('public.promote_verification_results_for_job(uuid,integer)'::regprocedure);
  IF position('public.d10_bind_orphan_expression_items_v1' in v_def) > 0 THEN
    INSERT INTO c120112_out VALUES ('promotion patch', 'already on'); RETURN;
  END IF;
  IF position('d10_bind_orphan_expression_items_v1' in v_def) > 0 THEN
    v_def := replace(v_def, 'PERFORM private.d10_bind_orphan_expression_items_v1(', 'PERFORM public.d10_bind_orphan_expression_items_v1(');
  ELSE
    SELECT count(*) INTO v_n FROM regexp_matches(v_def, v_anchor, 'g');
    IF v_n <> 1 THEN RAISE EXCEPTION 'C120112_PROMOTION_ANCHOR_MATCHES_%', v_n; END IF;
    v_def := regexp_replace(v_def, v_anchor, $r$\&
  -- C-1201-11/12: a dictionary-confirmed expression item without a catalog row gets one now and takes the expression
  -- branch below; the owner-rights public entry point (the promotion runs as service_role)
  PERFORM public.d10_bind_orphan_expression_items_v1(p_job_id, v_item_ids);$r$);
  END IF;
  EXECUTE v_def;
  INSERT INTO c120112_out VALUES ('promotion patch', 'switched on (public entry point)');
END $do$;

-- report v2: unfinished work of a finished job is visible (not final)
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
  -- C-1201-12: items of a FINISHED job that never left source_checks (promotion did not run for them)
  stuck AS MATERIALIZED (
    SELECT i.normalized_lemma AS lem, CASE WHEN i.match_type = 'expression' THEN 'expression' ELSE 'word' END AS k
    FROM public.lexeme_processing_items i JOIN public.lexeme_processing_jobs jb ON jb.id = i.job_id
    WHERE i.job_id = p_job_id AND i.current_stage = 'source_checks'
      AND jb.status IN ('completed', 'needs_manual_review')),
  -- C-1201-12: a skipped orchestrator stage (or its light mode) of this job
  skipped AS MATERIALIZED (
    SELECT key AS k FROM public.pipeline_supervisor_state s, jsonb_object_keys(coalesce(s.enrichment_offsets, '{}'::jsonb)) key
    WHERE s.job_id = p_job_id AND key IN ('__d10_orchestrator_skipped_v2__', '__d10_orchestrator_light_v2__')
      AND s.enrichment_offsets ->> key = '1'),
  x AS (
    SELECT r.lemma, r.kind, r.reason, r.detail, r.lexeme_id FROM r
    WHERE NOT (r.reason IN ('synonym_not_found', 'synonym_unfinished')
               AND lower(btrim(r.lemma)) IN (SELECT parked.t FROM parked))
    UNION ALL
    SELECT parked.txt, parked.k, 'synonym_unfinished', parked.why, NULL::uuid FROM parked
    UNION ALL
    SELECT stuck.lem, stuck.k, 'not_processed', 'promotion_not_run', NULL::uuid FROM stuck
    UNION ALL
    SELECT '—', 'step', 'step_skipped', skipped.k, NULL::uuid FROM skipped),
  roots AS (
    SELECT DISTINCT x.lexeme_id AS card FROM x
    WHERE x.lexeme_id IS NOT NULL AND x.reason <> 'example_reserve' AND public.d10_problem_is_final_v1(x.reason, x.detail)
    UNION
    SELECT rr.lexeme_id FROM private.d10_ai_review_rejections_v1 rr
    WHERE rr.job_id = p_job_id AND public.d10_problem_is_final_v1(rr.reason, NULL))
  SELECT x.lemma, x.kind, x.reason, x.detail, x.lexeme_id,
         public.d10_problem_is_final_v1(x.reason, x.detail)
         OR (x.reason IN ('no_translation', 'no_translation_en', 'no_example', 'example_no_translation')
             AND coalesce(x.detail, '') NOT LIKE 'reference card:%'
             AND EXISTS (SELECT 1 FROM roots WHERE roots.card = x.lexeme_id))
  FROM x ORDER BY x.reason, x.lemma;
END $fn$;

INSERT INTO c120112_out SELECT 'job 5bd9b367 report: not_processed / step_skipped rows',
  (SELECT count(*) FILTER (WHERE reason = 'not_processed')::text || ' / ' || count(*) FILTER (WHERE reason = 'step_skipped')::text
   FROM public.get_job_problem_items_v2('5bd9b367-324f-4396-8897-9afd805ef86e'));
SELECT step AS part, detail FROM c120112_out;
