-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.rule_activation_readiness_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','rule-activation-readiness-v1',
 'scope','all grammar_knowledge_candidates',
 'states',jsonb_build_array(
   'activation_ready','covered_by_validated_manifest','needs_manifest','not_runtime_target','blocked_by_runtime_capability','source_invalid'
 ),
 'activation_ready_definition','source verified + runtime_eligible + materialized compiled rule(s) + every rule executable via runtime-rule-execution-assessment-v4',
 'manifest_coverage_definition','runtime_eligible + validated manifest source coverage but no direct materialized rule source',
 'safety','runtime_eligible alone never implies activation_ready; this layer never activates grammar_rules',
 'test_families',jsonb_build_array('forms','tenses','degrees_of_comparison')
);
$function$
