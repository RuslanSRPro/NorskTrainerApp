-- live definition (pg_get_functiondef), overloads: 1

-- args: p_parent_code text, p_child_code text, p_engine_version text, p_purpose text, p_next_layer text, p_metadata_overrides jsonb
CREATE OR REPLACE FUNCTION public.create_runtime_child_release_v2(p_parent_code text, p_child_code text, p_engine_version text, p_purpose text, p_next_layer text, p_metadata_overrides jsonb DEFAULT '{}'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare cid uuid;
begin
 cid:=public.create_runtime_child_release_v1(p_parent_code,p_child_code,p_engine_version,p_purpose,p_next_layer,coalesce(p_metadata_overrides,'{}'::jsonb)||jsonb_build_object('release_factory','runtime-child-release-v2','runtime_materialized_fact_inheritance',true));
 perform public.inherit_runtime_release_materialized_facts_v1(p_parent_code,p_child_code);
 return cid;
end;
$function$
