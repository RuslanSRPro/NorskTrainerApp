-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.runtime_hot_path_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select public.runtime_hot_path_contract_v1()||jsonb_build_object('version','runtime-hot-path-isolation-contract-v2','runtime_allowed_additions',jsonb_build_array('grammar_runtime_constraint_facts_v1'),'constraint_pruning_policy','Runtime may read only materialized release-scoped constraint facts; source-to-constraint projection remains build-only.');
$function$
