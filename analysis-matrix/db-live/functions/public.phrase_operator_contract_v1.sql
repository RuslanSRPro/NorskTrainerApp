-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.phrase_operator_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','phrase-operator-contract-v1',
 'operators',jsonb_build_array(
  jsonb_build_object('build_strategy','head_only','phrase_types',jsonb_build_array('AP'),'required_actions',jsonb_build_array('create_phrase','set_head'),'required_pattern_fields',jsonb_build_array('phrase_type','head_ref')),
  jsonb_build_object('build_strategy','head_plus_left_dependents','phrase_types',jsonb_build_array('NP'),'required_actions',jsonb_build_array('create_phrase','set_head'),'required_pattern_fields',jsonb_build_array('phrase_type','head_ref','max_left_tokens','allowed_left_dependents')),
  jsonb_build_object('build_strategy','finite_head_plus_following_nonfinite','phrase_types',jsonb_build_array('VP'),'required_actions',jsonb_build_array('create_phrase','set_head'),'required_pattern_fields',jsonb_build_array('phrase_type','head_ref','max_gap'))
 ),
 'extension_policy','new build strategy requires a new registered operator and golden cases; existing operators are immutable'
);
$function$
