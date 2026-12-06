-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.release_pipeline_supervisor_job(p_job_id uuid)
 RETURNS void
 LANGUAGE sql
AS $function$
  update public.pipeline_supervisor_state
  set locked_at = null
  where job_id = p_job_id;
$function$
