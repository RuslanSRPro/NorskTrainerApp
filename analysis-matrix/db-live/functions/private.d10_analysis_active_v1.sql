-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION private.d10_analysis_active_v1()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  SELECT EXISTS (
      SELECT 1 FROM public.pipeline_supervisor_state s
      WHERE coalesce(s.stage, '') NOT IN ('done', 'needs_manual_review')
        AND s.updated_at > now() - interval '30 minutes')
    OR EXISTS (
      SELECT 1 FROM public.lexeme_processing_jobs j
      WHERE j.created_at > now() - interval '10 minutes'
        AND NOT EXISTS (SELECT 1 FROM public.pipeline_supervisor_state s WHERE s.job_id = j.id))
$function$
