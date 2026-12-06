-- live definition (pg_get_functiondef), overloads: 1

-- args: p_scope text
CREATE OR REPLACE FUNCTION public.reset_verification_audit_for_rerun(p_scope text DEFAULT 'all'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_run_id uuid;
begin
  insert into verification_audit_runs (
    run_type,
    scope,
    status,
    notes
  )
  values (
    'verification_rerun',
    p_scope,
    'running',
    jsonb_build_array('manual verification rerun started')
  )
  returning id into v_run_id;

  update lexeme_source_checks
  set
    previous_status = status,
    previous_quality = quality,
    previous_found = found,
    status = 'pending',
    quality = null,
    found = null,
    verification_run_id = v_run_id,
    verification_version = verification_version + 1,
    updated_at = now()
  where p_scope = 'all'
     or source = p_scope;

  return v_run_id;
end;
$function$
