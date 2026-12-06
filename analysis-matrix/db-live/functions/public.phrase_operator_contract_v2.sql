-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.phrase_operator_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
  'version',
  'phrase-operator-contract-v2',

  'operators',
  (public.phrase_operator_contract_v1()->'operators')
  ||
  jsonb_build_array(
    jsonb_build_object(
      'build_strategy',
      'head_plus_adjacent_right_dependent',

      'phrase_types',
      jsonb_build_array('PP'),

      'required_actions',
      jsonb_build_array(
        'create_phrase',
        'set_head'
      ),

      'required_pattern_fields',
      jsonb_build_array(
        'phrase_type',
        'head_ref',
        'allowed_right_dependents'
      )
    )
  ),

  'extension_policy',
  public.phrase_operator_contract_v1()->>'extension_policy'
);
$function$
