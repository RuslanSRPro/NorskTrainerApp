-- live definition (pg_get_functiondef), overloads: 1

-- args: p_job_id uuid, p_stale_seconds integer
CREATE OR REPLACE FUNCTION public.claim_pipeline_supervisor_job(p_job_id uuid, p_stale_seconds integer DEFAULT 25)
 RETURNS boolean
 LANGUAGE plpgsql
AS $function$
declare
  v_claimed_rows int;
begin
  insert into public.pipeline_supervisor_state (job_id, stage)
  values (p_job_id, 'orchestrator')
  on conflict (job_id) do nothing;

  update public.pipeline_supervisor_state
  set locked_at = now()
  where job_id = p_job_id
    and (locked_at is null or locked_at < now() - make_interval(secs => p_stale_seconds))
    and stage not in ('done', 'needs_manual_review');

  get diagnostics v_claimed_rows = row_count;

  return v_claimed_rows > 0;
end;
$function$
