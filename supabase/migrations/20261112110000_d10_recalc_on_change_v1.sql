-- D10_recalc_on_change_v1 (12.11.2026, question 2 "load"): fewer writes of job and item rows.
-- Found (query 477): lexeme_processing_jobs 185 583 updates for 974 jobs. Every change of a source check
-- recalculates its item; the item update fires the item trigger (job recalculation) AND the item function called the
-- job recalculation once more -> two full recounts of the job per check change, and the job row was rewritten every
-- time even when nothing changed. Recalculation also replaced the final supervisor status 'completed' by 'done'.
--   1. public.recalculate_lexeme_processing_job: write only when a count / the status changed; keep 'completed' /
--      'needs_manual_review' (counts are still updated).
--   2. public.recalculate_lexeme_processing_item: write only when something changed; the explicit second job
--      recalculation is removed (the item trigger recalculates the job when the item changed).
-- Patched on the LIVE text (rule Q4); every anchor must occur exactly once, otherwise nothing changes.
-- A repeated run does nothing. Rollback: the texts in analysis-matrix/db-live/functions (export of 12.11.2026).

DO $mig$
DECLARE
  v_def text;
  v_count integer;
BEGIN
  -- 1) job
  v_def := pg_get_functiondef('public.recalculate_lexeme_processing_job(uuid)'::regprocedure);
  IF position('D10_recalc_on_change_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'recalculate_lexeme_processing_job: already patched';
  ELSE
    v_count := (length(v_def) - length(replace(v_def, $a1$  UPDATE public.lexeme_processing_jobs AS j
  SET total_items=v_total,done_items=v_done,partial_items=v_partial,
      failed_items=v_failed,skipped_items=v_skipped,status=v_status,
      finished_at=CASE WHEN v_status IN ('done','partial','failed')
        THEN coalesce(j.finished_at,now()) ELSE NULL END,$a1$, ''))) / length($a1$  UPDATE public.lexeme_processing_jobs AS j
  SET total_items=v_total,done_items=v_done,partial_items=v_partial,
      failed_items=v_failed,skipped_items=v_skipped,status=v_status,
      finished_at=CASE WHEN v_status IN ('done','partial','failed')
        THEN coalesce(j.finished_at,now()) ELSE NULL END,$a1$);
    IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: job anchor 1 found % times, nothing changed', v_count; END IF;
    v_count := (length(v_def) - length(replace(v_def, $a2$  WHERE j.id=p_job_id;$a2$, ''))) / length($a2$  WHERE j.id=p_job_id;$a2$);
    IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: job anchor 2 found % times, nothing changed', v_count; END IF;
    v_def := replace(v_def, $a1$  UPDATE public.lexeme_processing_jobs AS j
  SET total_items=v_total,done_items=v_done,partial_items=v_partial,
      failed_items=v_failed,skipped_items=v_skipped,status=v_status,
      finished_at=CASE WHEN v_status IN ('done','partial','failed')
        THEN coalesce(j.finished_at,now()) ELSE NULL END,$a1$, $n1$  -- D10_recalc_on_change_v1 (12.11.2026): the row is written only when a count or the status changed, and
  -- the final statuses of pipeline-supervisor (completed / needs_manual_review) are never replaced by counts.
  UPDATE public.lexeme_processing_jobs AS j
  SET total_items=v_total,done_items=v_done,partial_items=v_partial,
      failed_items=v_failed,skipped_items=v_skipped,
      status=CASE WHEN coalesce(j.status,'') IN ('completed','needs_manual_review') THEN j.status ELSE v_status END,
      finished_at=CASE WHEN coalesce(j.status,'') IN ('completed','needs_manual_review') THEN j.finished_at
        WHEN v_status IN ('done','partial','failed')
        THEN coalesce(j.finished_at,now()) ELSE NULL END,$n1$);
    v_def := replace(v_def, $a2$  WHERE j.id=p_job_id;$a2$, $n2$  WHERE j.id=p_job_id
    AND (j.total_items IS DISTINCT FROM v_total OR j.done_items IS DISTINCT FROM v_done
      OR j.partial_items IS DISTINCT FROM v_partial OR j.failed_items IS DISTINCT FROM v_failed
      OR j.skipped_items IS DISTINCT FROM v_skipped
      OR (coalesce(j.status,'') NOT IN ('completed','needs_manual_review') AND j.status IS DISTINCT FROM v_status)
      OR (j.summary->>'total') IS DISTINCT FROM v_total::text
      OR (j.summary->>'processing') IS DISTINCT FROM v_processing::text
      OR (j.summary->>'pending') IS DISTINCT FROM v_pending::text
      OR (j.summary->>'retry_scheduled') IS DISTINCT FROM v_retry::text);$n2$);
    EXECUTE v_def;
    RAISE NOTICE 'recalculate_lexeme_processing_job: patched';
  END IF;

  -- 2) item
  v_def := pg_get_functiondef('public.recalculate_lexeme_processing_item(uuid)'::regprocedure);
  IF position('D10_recalc_on_change_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'recalculate_lexeme_processing_item: already patched';
  ELSE
    v_count := (length(v_def) - length(replace(v_def, $b1$  WHERE i.id = p_item_id;

  PERFORM recalculate_lexeme_processing_job(v_job_id);$b1$, ''))) / length($b1$  WHERE i.id = p_item_id;

  PERFORM recalculate_lexeme_processing_job(v_job_id);$b1$);
    IF v_count <> 1 THEN RAISE EXCEPTION 'STOP: item anchor found % times, nothing changed', v_count; END IF;
    v_def := replace(v_def, $b1$  WHERE i.id = p_item_id;

  PERFORM recalculate_lexeme_processing_job(v_job_id);$b1$, $m1$  WHERE i.id = p_item_id
    -- D10_recalc_on_change_v1 (12.11.2026): the item row is written only when something changed. The job is
    -- then recalculated once, by the item trigger (trg_processing_items_recalculate_job); the explicit second
    -- recalculation that was here is removed (it doubled every recalculation of the job).
    AND (i.status IS DISTINCT FROM v_status
      OR i.current_stage IS DISTINCT FROM (CASE WHEN i.current_stage IN ('semantic_audit','admission_gate','surface_probe')
        THEN i.current_stage ELSE 'source_checks' END)
      OR (v_status IN ('done', 'partial', 'failed') AND i.finished_at IS NULL)
      OR (v_status NOT IN ('done', 'partial', 'failed') AND i.finished_at IS NOT NULL)
      OR (i.result_summary->>'total_source_checks') IS DISTINCT FROM v_total::text
      OR (i.result_summary->>'done') IS DISTINCT FROM v_done::text
      OR (i.result_summary->>'not_found') IS DISTINCT FROM v_not_found::text
      OR (i.result_summary->>'failed') IS DISTINCT FROM v_failed::text
      OR (i.result_summary->>'retry_scheduled') IS DISTINCT FROM v_retry::text
      OR (i.result_summary->>'processing') IS DISTINCT FROM v_processing::text
      OR (i.result_summary->>'pending') IS DISTINCT FROM v_pending::text
      OR (i.result_summary->>'successful_evidence') IS DISTINCT FROM v_success::text);$m1$);
    EXECUTE v_def;
    RAISE NOTICE 'recalculate_lexeme_processing_item: patched';
  END IF;
END
$mig$;

-- Report (the editor shows this last result)
SELECT 'recalculate_lexeme_processing_job patched' AS check_name,
       (position('D10_recalc_on_change_v1' IN pg_get_functiondef('public.recalculate_lexeme_processing_job(uuid)'::regprocedure)) > 0)::text AS result
UNION ALL
SELECT 'recalculate_lexeme_processing_item patched',
       (position('D10_recalc_on_change_v1' IN pg_get_functiondef('public.recalculate_lexeme_processing_item(uuid)'::regprocedure)) > 0)::text
UNION ALL
SELECT 'item no longer calls the job recalculation itself',
       (position('PERFORM recalculate_lexeme_processing_job' IN pg_get_functiondef('public.recalculate_lexeme_processing_item(uuid)'::regprocedure)) = 0)::text;
