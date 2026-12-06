-- live definition (pg_get_functiondef), overloads: 1

-- args: p_scope text
CREATE OR REPLACE FUNCTION public.reset_semantic_audit_for_rerun(p_scope text DEFAULT 'all'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
declare
  v_run_id uuid;
begin
  insert into semantic_audit_runs (
    run_type,
    scope,
    status,
    notes
  )
  values (
    'semantic_audit_rerun',
    p_scope,
    'running',
    jsonb_build_array('manual rerun started')
  )
  returning id into v_run_id;

  update lexeme_semantic_enrichment
  set
    previous_review_status = review_status,
    previous_semantic_confidence = semantic_confidence,
    status = 'pending',
    quality = null,
    semantic_confidence = null,
    review_status = null,
    conflicts = '[]'::jsonb,
    audit_notes = '[]'::jsonb,
    last_audit_run_id = v_run_id,
    audit_version = audit_version + 1,
    updated_at = now()
  where p_scope = 'all'
     or review_status = p_scope;

  update expression_semantic_enrichment
  set
    previous_review_status = review_status,
    previous_semantic_confidence = semantic_confidence,
    status = 'pending',
    quality = null,
    semantic_confidence = null,
    review_status = null,
    conflicts = '[]'::jsonb,
    audit_notes = '[]'::jsonb,
    last_audit_run_id = v_run_id,
    audit_version = audit_version + 1,
    updated_at = now()
  where p_scope = 'all'
     or review_status = p_scope;

  return v_run_id;
end;
$function$
