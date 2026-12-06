-- live definition (pg_get_functiondef), overloads: 1

-- args: p_entity_table text, p_entity_type text, p_entity_id uuid, p_lemma text, p_run_id text, p_change_type text, p_change_source text, p_old_values jsonb, p_new_values jsonb, p_verification_version integer, p_method_version integer, p_worker_name text, p_job_id text, p_created_by text
CREATE OR REPLACE FUNCTION public.log_lexicon_final_change(p_entity_table text, p_entity_type text, p_entity_id uuid, p_lemma text, p_run_id text, p_change_type text, p_change_source text, p_old_values jsonb, p_new_values jsonb, p_verification_version integer, p_method_version integer, p_worker_name text, p_job_id text DEFAULT NULL::text, p_created_by text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_changed_fields text[];
begin
  v_changed_fields := public.compute_changed_fields(
    p_old_values,
    p_new_values
  );

  if v_changed_fields is null
     or array_length(v_changed_fields, 1) is null then
    return;
  end if;

  delete from public.lexicon_change_log
  where run_id = p_run_id
    and entity_table = p_entity_table
    and entity_id = p_entity_id
    and change_type = p_change_type;

  insert into public.lexicon_change_log (
    entity_table,
    entity_type,
    entity_id,
    lemma,
    run_id,
    change_type,
    change_source,
    old_values,
    new_values,
    changed_fields,
    verification_version,
    method_version,
    worker_name,
    job_id,
    created_by,
    created_at
  )
  values (
    p_entity_table,
    p_entity_type,
    p_entity_id,
    p_lemma,
    p_run_id,
    p_change_type,
    p_change_source,
    p_old_values,
    p_new_values,
    v_changed_fields,
    p_verification_version,
    p_method_version,
    p_worker_name,
    p_job_id,
    coalesce(p_created_by, current_user),
    now()
  );
end;
$function$
