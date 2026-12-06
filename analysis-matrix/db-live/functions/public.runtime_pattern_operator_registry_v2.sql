-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.runtime_pattern_operator_registry_v2()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'version','runtime-pattern-operator-registry-v2',
 'operators',jsonb_build_array(
   jsonb_build_object('pattern_type','candidate_constraint','status','executable','operator','candidate-constraint-executor-v2','requires',jsonb_build_array('token grammar readings','lexical class triggers')),
   jsonb_build_object('pattern_type','phrase_pattern','status','executable','operator','phrase-family-operator-v1','requires',jsonb_build_array('resolved local POS','phrase strategy')),
   jsonb_build_object('pattern_type','dependency_pattern','status','executable','operator','dependency-pattern-executor-v2','requires',jsonb_build_array('resolved Clause Build V1','resolved Predicate Build V1')),
   jsonb_build_object('pattern_type','clause_pattern','status','registered','operator','clause-pattern-adapter-v2','supported_operations',jsonb_build_array('build_finite_clause','assign_schema'),'upstream_blockers',jsonb_build_array('subordinate clause recognition for schema B','reliable connector-field materialization')),
   jsonb_build_object('pattern_type','graph_pattern','status','registered','operator','graph-pattern-adapter-v2','supported_operations',jsonb_build_array('assign_role','assign_field','create_relation'),'upstream_blockers',jsonb_build_array('nested phrase relations for agreement_controller','reliable clause field model for adverbials/connectors')),
   jsonb_build_object('pattern_type','feature_unification','status','registered','operator','feature-unification-adapter-v2','supported_operations',jsonb_build_array('feature_unifies','score','diagnostic','agreement_with'),'upstream_blockers',jsonb_build_array('agreement_controller relation must be materialized')),
   jsonb_build_object('pattern_type','relative_order','status','registered','operator','relative-order-adapter-v2','supported_operations',jsonb_build_array('before','interpret','diagnostic'),'upstream_blockers',jsonb_build_array('clause.schema','midfield_adverbial field'))
 ),
 'unknown_pattern_policy','explicit_unsupported',
 'registered_does_not_mean_executable','registered families may remain blocked until their declared upstream fields exist'
);
$function$
