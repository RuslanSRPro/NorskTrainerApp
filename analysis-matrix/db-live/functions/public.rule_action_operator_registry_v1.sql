-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.rule_action_operator_registry_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','rule-action-operator-registry-v1',
 'condition_policy','action when/condition is evaluated by the family matcher; action executor never silently ignores an unknown action',
 'operators',jsonb_build_array(
  jsonb_build_object('action','add_candidate_score','kind','scalar','status','registered','effect','score_delta_plus'),
  jsonb_build_object('action','subtract_candidate_score','kind','scalar','status','registered','effect','score_delta_minus'),
  jsonb_build_object('action','protect_candidate','kind','scalar','status','registered','effect','protected_true'),
  jsonb_build_object('action','add_interpretation','kind','scalar','status','registered','effect','append_interpretation'),
  jsonb_build_object('action','add_trace','kind','scalar','status','registered','effect','append_trace'),
  jsonb_build_object('action','emit_diagnostic','kind','scalar','status','registered','effect','append_diagnostic'),
  jsonb_build_object('action','create_phrase','kind','structural','status','registered','operator_family','phrase'),
  jsonb_build_object('action','set_head','kind','structural','status','registered','operator_family','phrase'),
  jsonb_build_object('action','create_dependency','kind','structural','status','registered','operator_family','dependency'),
  jsonb_build_object('action','create_clause','kind','structural','status','registered','operator_family','clause'),
  jsonb_build_object('action','set_role','kind','structural','status','registered','operator_family','graph_role')
 ),
 'unknown_action_policy','explicit_unsupported'
);
$function$
