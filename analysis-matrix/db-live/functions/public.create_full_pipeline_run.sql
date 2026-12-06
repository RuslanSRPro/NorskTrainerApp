-- live definition (pg_get_functiondef), overloads: 1

-- args: p_scope text
CREATE OR REPLACE FUNCTION public.create_full_pipeline_run(p_scope text DEFAULT 'all'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_pipeline_id uuid;
  v_verification_run uuid;
  v_semantic_run uuid;
begin

  insert into verification_audit_runs (
    run_type,
    scope,
    status
  )
  values (
    'full_pipeline_verification',
    p_scope,
    'running'
  )
  returning id into v_verification_run;

  insert into semantic_audit_runs (
    run_type,
    scope,
    status
  )
  values (
    'full_pipeline_semantic',
    p_scope,
    'running'
  )
  returning id into v_semantic_run;

  insert into linguistic_pipeline_runs (
    pipeline_type,
    scope,
    status,
    verification_run_id,
    semantic_run_id
  )
  values (
    'full_linguistic_pipeline',
    p_scope,
    'running',
    v_verification_run,
    v_semantic_run
  )
  returning id into v_pipeline_id;

  return v_pipeline_id;
end;
$function$
