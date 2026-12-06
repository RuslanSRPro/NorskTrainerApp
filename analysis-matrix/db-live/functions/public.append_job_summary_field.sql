-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_field text, p_value jsonb
CREATE OR REPLACE FUNCTION public.append_job_summary_field(p_job_id uuid, p_field text, p_value jsonb)
 RETURNS void
 LANGUAGE sql
AS $function$
  update public.lexeme_processing_jobs
  set
    summary = coalesce(summary, '{}'::jsonb) || jsonb_build_object(p_field, p_value),
    updated_at = now()
  where id = p_job_id;
$function$
