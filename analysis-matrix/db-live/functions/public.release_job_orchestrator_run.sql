-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.release_job_orchestrator_run(p_job_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
BEGIN
  UPDATE public.lexeme_processing_jobs SET orchestrator_locked_at = NULL WHERE id = p_job_id;
END;
$function$
