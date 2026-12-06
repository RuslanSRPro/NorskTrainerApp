-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid
CREATE OR REPLACE FUNCTION public.d10_job_status_stamp_v1(p_job_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT concat_ws('|',
    (SELECT j.status || '@' || j.updated_at::text FROM public.lexeme_processing_jobs j WHERE j.id = p_job_id),
    (SELECT coalesce(s.stage, '-') || '@' || s.updated_at::text FROM public.pipeline_supervisor_state s WHERE s.job_id = p_job_id),
    (SELECT count(*)::text || '@' || coalesce(max(i.updated_at)::text, '-') FROM public.lexeme_processing_items i WHERE i.job_id = p_job_id));
$function$
