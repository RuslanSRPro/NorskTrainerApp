-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.representative_rule_suite_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','representative-rule-suite-v1',
 'source_of_truth','grammar_knowledge_candidates: all 4564 source-verified candidates across chapters 1-13',
 'sample_size',20,
 'selection_policy','all 13 chapters plus diverse runtime mechanisms; includes executable, source-consumed, deferred and reference-only candidates',
 'evaluation_axes',jsonb_build_array('source_verified','manifest_exists','compiled_rule_exists','compiled_pattern_type','rule_execution_plane_support','runtime_capability_presence','missing_generic_capability','compiler_automation'),
 'success_definition','Architecture closure is not 20/20 execution. Each candidate must be either executable by registered generic operators, explicitly classified as reference/pedagogy-only, or blocked by a named reusable capability. No rule-specific runtime patch is allowed.',
 'compiler_automation_requirement','A real compiler must transform validated manifest IR into grammar_rules + provenance + triggers without hand-authored per-rule migrations.',
 'non_goals',jsonb_build_array('activate all 4564 rules','invent missing linguistic data','rule-specific SQL branches','treat source verification as runtime readiness')
);
$function$
