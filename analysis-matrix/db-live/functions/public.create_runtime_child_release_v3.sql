-- live definition (pg_get_functiondef), overloads: 1

-- args: p_parent_code text, p_child_code text, p_engine_version text, p_purpose text, p_next_layer text, p_metadata_overrides jsonb
CREATE OR REPLACE FUNCTION public.create_runtime_child_release_v3(p_parent_code text, p_child_code text, p_engine_version text, p_purpose text, p_next_layer text, p_metadata_overrides jsonb DEFAULT '{}'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_id uuid; p_id uuid;
begin
  v_id:=public.create_runtime_child_release_v2(p_parent_code,p_child_code,p_engine_version,p_purpose,p_next_layer,p_metadata_overrides||jsonb_build_object('release_inheritance_contract','runtime-child-release-v3'));
  select id into p_id from public.grammar_runtime_releases where code=p_parent_code;
  insert into public.grammar_runtime_constraint_facts_v1(release_id,constraint_code,fact_family,subject_type,subject_key,relation,object_type,object_key,polarity,strength,conditions,payload,provenance,is_enabled)
  select v_id,constraint_code,fact_family,subject_type,subject_key,relation,object_type,object_key,polarity,strength,conditions,payload,provenance,is_enabled
  from public.grammar_runtime_constraint_facts_v1 where release_id=p_id
  on conflict (release_id,constraint_code) do nothing;
  return v_id;
end;
$function$
