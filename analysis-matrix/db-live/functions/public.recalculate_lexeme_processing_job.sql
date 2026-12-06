-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.recalculate_lexeme_processing_job(p_job_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_total integer; v_done integer; v_partial integer; v_failed integer;
  v_skipped integer; v_processing integer; v_pending integer; v_retry integer;
  v_status text;
BEGIN
  SELECT count(*)::integer,
    count(*) FILTER (WHERE status='done')::integer,
    count(*) FILTER (WHERE status='partial')::integer,
    count(*) FILTER (WHERE status='failed')::integer,
    count(*) FILTER (WHERE status='skipped')::integer,
    count(*) FILTER (WHERE status='processing')::integer,
    count(*) FILTER (WHERE status='pending')::integer,
    count(*) FILTER (WHERE status='retry_scheduled')::integer
  INTO v_total,v_done,v_partial,v_failed,v_skipped,v_processing,v_pending,v_retry
  FROM public.lexeme_processing_items WHERE job_id=p_job_id;
  IF v_total=0 THEN v_status:='pending';
  ELSIF v_processing>0 THEN v_status:='processing';
  ELSIF v_retry>0 THEN v_status:='partial';
  ELSIF v_failed>0 OR v_partial>0 THEN v_status:='partial';
  ELSIF v_pending>0 THEN v_status:='pending';
  ELSE v_status:='done'; END IF;
  -- D10_recalc_on_change_v1 (12.11.2026): the row is written only when a count or the status changed, and
  -- the final statuses of pipeline-supervisor (completed / needs_manual_review) are never replaced by counts.
  UPDATE public.lexeme_processing_jobs AS j
  SET total_items=v_total,done_items=v_done,partial_items=v_partial,
      failed_items=v_failed,skipped_items=v_skipped,
      status=CASE WHEN coalesce(j.status,'') IN ('completed','needs_manual_review') THEN j.status ELSE v_status END,
      finished_at=CASE WHEN coalesce(j.status,'') IN ('completed','needs_manual_review') THEN j.finished_at
        WHEN v_status IN ('done','partial','failed')
        THEN coalesce(j.finished_at,now()) ELSE NULL END,
      summary=coalesce(j.summary,'{}'::jsonb)||jsonb_build_object(
        'total',v_total,'done',v_done,'partial',v_partial,'failed',v_failed,
        'skipped',v_skipped,'processing',v_processing,'pending',v_pending,
        'retry_scheduled',v_retry)
  WHERE j.id=p_job_id
    AND (j.total_items IS DISTINCT FROM v_total OR j.done_items IS DISTINCT FROM v_done
      OR j.partial_items IS DISTINCT FROM v_partial OR j.failed_items IS DISTINCT FROM v_failed
      OR j.skipped_items IS DISTINCT FROM v_skipped
      OR (coalesce(j.status,'') NOT IN ('completed','needs_manual_review') AND j.status IS DISTINCT FROM v_status)
      OR (j.summary->>'total') IS DISTINCT FROM v_total::text
      OR (j.summary->>'processing') IS DISTINCT FROM v_processing::text
      OR (j.summary->>'pending') IS DISTINCT FROM v_pending::text
      OR (j.summary->>'retry_scheduled') IS DISTINCT FROM v_retry::text);
END;
$function$
