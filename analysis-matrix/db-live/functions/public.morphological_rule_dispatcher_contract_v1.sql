-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.morphological_rule_dispatcher_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','morphological-rule-dispatcher-v1',
 'release_aware',true,
 'rule_scope','grammar_runtime_release_rules + pattern_type=morphological_inflection',
 'global_is_active_required',false,
 'evidence_policy','observed token surface must equal source_verified target form',
 'lexeme_resolution','selected morphology lexeme first; otherwise unique source_verified lexeme_form_variant surface match',
 'priority_policy','higher grammar_rules.priority first; ties by rule code',
 'conflict_policy','multiple different resolved feature payloads at equal effective priority => conflict',
 'composition_policy',jsonb_build_object('max_steps',2,'productive_generation',false,'final_target_must_be_source_verified',true),
 'canonical_integration','runtime_rule_evidence may resolve only previously unresolved/ambiguous adjective morphology when target form key maps deterministically to morphology features',
 'non_goals',jsonb_build_array('free string generation','unknown lexeme inflection','semantic adjective agreement selection','analytic comparison constructions')
);
$function$
