-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.rule_execution_pilot_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
  'version','rule-execution-pilot-v1',
  'role','shadow architecture audit of compiled-rule consumption; does not mutate canonical analysis',
  'unit','compiled grammar rule in a versioned release',
  'statuses',jsonb_build_array('full_generic','partial_generic','family_dispatch','legacy_bridge','not_observed','adapter_required'),
  'pilot_pattern_types',jsonb_build_array('candidate_constraint','phrase_pattern','dependency_pattern'),
  'evidence_policy','semantic evidence must already be observable in canonical v1.16 outputs; pilot only records execution maturity and parity',
  'non_goals',jsonb_build_array('bulk rule activation','canonical graph mutation','new grammar claims','global grammar_rules activation','Document Runtime Contract V1')
);
$function$
