-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.runtime_child_release_inheritance_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object('version','runtime-child-release-v1','inherits',jsonb_build_array('parent metadata snapshot','release rule membership','manifest references','compiled hashes','enabled flags','IR/compiler versions'),'overrides',jsonb_build_array('code','engine_version','status','purpose','next_layer','child-specific metadata'),'verification',jsonb_build_array('parent_metadata_hash','parent_rule_membership_hash','child_only_rule_count'),'failure_policy','child must not enter golden/shadow if inheritance validation fails');
$function$
