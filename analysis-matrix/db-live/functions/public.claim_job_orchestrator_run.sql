-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_stale_seconds integer
CREATE OR REPLACE FUNCTION public.claim_job_orchestrator_run(p_job_id uuid, p_stale_seconds integer)
 RETURNS boolean
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_claimed_rows int;
BEGIN
  UPDATE public.lexeme_processing_jobs
  SET orchestrator_locked_at = now()
  WHERE id = p_job_id
    AND (orchestrator_locked_at IS NULL OR orchestrator_locked_at < now() - make_interval(secs => p_stale_seconds));
  GET DIAGNOSTICS v_claimed_rows = ROW_COUNT;
  RETURN v_claimed_rows > 0;
END;
$function$
