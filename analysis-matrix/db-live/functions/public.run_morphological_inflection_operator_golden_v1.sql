-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_morphological_inflection_operator_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.25'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare tests jsonb; inh jsonb; reg jsonb;
begin
 inh:=public.validate_runtime_child_release_inheritance_v1(p_release_code,'runtime-structural-v1.24');
 reg:=public.runtime_pattern_operator_registry_v3();
 tests:=jsonb_build_array(
  jsonb_build_object('code','registry.has_morphological_inflection','passed',exists(select 1 from jsonb_array_elements(reg->'operators') x where x->>'pattern_type'='morphological_inflection' and x->>'status'='executable')),
  jsonb_build_object('code','validator.accepts_valid','passed',public.validate_grammar_rule_pattern_v2('morphological_inflection',jsonb_build_object('morph_operation','append_tt_to_final_vowel','source_form_key','positive_common','target_form_key','positive_neuter','suffix','tt'))),
  jsonb_build_object('code','validator.rejects_missing_operation','passed',not public.validate_grammar_rule_pattern_v2('morphological_inflection',jsonb_build_object('source_form_key','positive_common','target_form_key','positive_neuter'))),
  jsonb_build_object('code','compiler.rule_type_morphology','passed',public.runtime_compiler_rule_type_v2('morphological_inflection','{}'::jsonb)='morphology'),
  jsonb_build_object('code','inheritance.exact_parent','passed',coalesce((inh->>'valid')::boolean,false)),
  jsonb_build_object('code','child.extra_rules.zero','passed',coalesce((inh->>'extra_child_rules')::int,-1)=0),
  jsonb_build_object('code','active_nrg.zero','passed',(select count(*)=0 from public.grammar_rules where is_active and code like 'nrg_rt_v1.%')),
  jsonb_build_object('code','productive_generation.false','passed',(select (x->>'productive_generation')::boolean=false from jsonb_array_elements(reg->'operators') x where x->>'pattern_type'='morphological_inflection'))
 );
 return jsonb_build_object('version','morphological-inflection-operator-golden-v1','release_code',p_release_code,'total',jsonb_array_length(tests),'passed',(select count(*) from jsonb_array_elements(tests) x where (x->>'passed')::boolean),'failed',(select count(*) from jsonb_array_elements(tests) x where not (x->>'passed')::boolean),'tests',tests);
end;
$function$
