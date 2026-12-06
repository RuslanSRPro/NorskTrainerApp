-- live definition (pg_get_functiondef), overloads: 1

-- args: p_pipeline_id uuid, p_stats jsonb
CREATE OR REPLACE FUNCTION public.complete_pipeline_run(p_pipeline_id uuid, p_stats jsonb DEFAULT '{}'::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
begin

  update linguistic_pipeline_runs
  set
    status = 'done',
    finished_at = now(),
    stats = p_stats
  where id = p_pipeline_id;

end;
$function$
