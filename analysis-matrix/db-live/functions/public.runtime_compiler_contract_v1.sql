-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.runtime_compiler_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'version','grammar-runtime-compiler-v1',
 'input','validated grammar_runtime_manifest + optional compiler plan for multi-output strategies',
 'output','deterministic compiled rule specs; no database mutation in compile function',
 'supported_strategies',jsonb_build_array('single_rule','recognition_plus_validation_with_explicit_plan','split_by_branch_with_explicit_plan'),
 'supported_pattern_types',jsonb_build_array('candidate_constraint','phrase_pattern','dependency_pattern','clause_pattern','graph_pattern','feature_unification','relative_order'),
 'safety',jsonb_build_object('validated_manifest_required',true,'unknown_strategy_requires_plan',true,'compile_is_pure',true,'materialization_separate',true),
 'immutability','validated manifests are not mutated; complex historical compile behavior is represented in versioned compiler-plan rows'
);
$function$
