-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_stale_seconds integer
CREATE OR REPLACE FUNCTION public.claim_job_resume(p_job_id uuid, p_stale_seconds integer DEFAULT 90)
 RETURNS boolean
 LANGUAGE plpgsql
AS $function$
declare
  v_claimed boolean := false;
begin
  update public.lexeme_processing_jobs
  set last_resume_at = now()
  where id = p_job_id
    and status != 'done'
    and (
      last_resume_at is null
      or last_resume_at < now() - make_interval(secs => p_stale_seconds)
    )
    and (
      updated_at < now() - make_interval(secs => p_stale_seconds)
    )
  returning true into v_claimed;

  return coalesce(v_claimed, false);
end;
$function$
