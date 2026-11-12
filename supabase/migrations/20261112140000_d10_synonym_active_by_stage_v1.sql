-- D10_synonym_active_by_stage_v1 (12.11.2026, question 2): at most max_concurrent_jobs synonym child jobs at once.
-- Found (481): two child jobs ran at the same time (804908df, d5f060c0) with max_concurrent_jobs = 1. Cause (code):
-- d10_synonym_dispatch_v1 counted a child job as running only while finished_at IS NULL and status not 'done' /
-- 'partial'; the item recalculation sets exactly that as soon as all items are done, while pipeline-supervisor still
-- runs the enrichment chains. Now "running" = the supervisor stage is not done / needs_manual_review.
-- Patched on the LIVE text (rule Q4, anchor compared without CR - rule Q4a); exactly one match or nothing changes;
-- a repeated run does nothing. Rollback: analysis-matrix/db-live/functions/public.d10_synonym_dispatch_v1.sql.

DO $mig$
DECLARE
  v_def text := replace(pg_get_functiondef('public.d10_synonym_dispatch_v1(uuid)'::regprocedure), E'\r', '');
  v_a constant text := replace($a$  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  WHERE j.input_type = 'synonym_candidate' AND j.finished_at IS NULL
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled', 'done', 'partial')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';$a$, E'\r', '');
  v_n constant text := replace($n$  -- D10_synonym_active_by_stage_v1 (12.11.2026): "still running" = the supervisor has not finished the job. The item
  -- recalculation sets status 'done' and finished_at as soon as all items are done, while the supervisor still runs
  -- the enrichment chains - such a job was not counted and a second child job was opened (804908df + d5f060c0).
  SELECT count(*) INTO v_active FROM public.lexeme_processing_jobs j
  LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
  WHERE j.input_type = 'synonym_candidate'
    AND coalesce(j.status, '') NOT IN ('completed', 'needs_manual_review', 'failed', 'cancelled')
    AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
    AND j.id IS DISTINCT FROM p_exclude_job_id AND j.created_at > now() - interval '6 hours';$n$, E'\r', '');
  v_count integer;
BEGIN
  IF position('D10_synonym_active_by_stage_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'd10_synonym_dispatch_v1: already patched';
    RETURN;
  END IF;
  v_count := (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a);
  IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: anchor found % times in d10_synonym_dispatch_v1, nothing changed', v_count; END IF;
  EXECUTE replace(v_def, v_a, v_n);
  RAISE NOTICE 'd10_synonym_dispatch_v1: patched';
END
$mig$;

SELECT 'd10_synonym_dispatch_v1 patched' AS check_name,
  (position('D10_synonym_active_by_stage_v1' IN pg_get_functiondef('public.d10_synonym_dispatch_v1(uuid)'::regprocedure)) > 0)::text AS result
UNION ALL
SELECT 'synonym child jobs running now (supervisor not finished)',
  (SELECT count(*) FROM public.lexeme_processing_jobs j LEFT JOIN public.pipeline_supervisor_state s ON s.job_id = j.id
   WHERE j.input_type = 'synonym_candidate' AND coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
     AND j.created_at > now() - interval '6 hours')::text;
