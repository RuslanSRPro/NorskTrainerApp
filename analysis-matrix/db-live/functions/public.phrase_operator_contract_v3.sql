-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.phrase_operator_contract_v3()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
  'version',
  'phrase-operator-contract-v3',

  'operators',
  (public.phrase_operator_contract_v2()->'operators')
  ||
  jsonb_build_array(

    -- Canonical finite VP head.
    --
    -- This is deliberately separate from the historical
    -- finite_head_plus_following_nonfinite operator.
    jsonb_build_object(
      'build_strategy',
      'head_only',

      'phrase_types',
      jsonb_build_array('VP'),

      'required_actions',
      jsonb_build_array(
        'create_phrase',
        'set_head'
      ),

      'required_pattern_fields',
      jsonb_build_array(
        'phrase_type',
        'head_ref'
      )
    ),

    -- Generic cross-candidate phrase expansion.
    --
    -- The operator contains NO Norwegian grammar.
    -- Feature requirements are supplied by Runtime IR bindings.
    jsonb_build_object(
      'build_strategy',
      'head_plus_following_candidate',

      'phrase_types',
      jsonb_build_array('VP'),

      'required_actions',
      jsonb_build_array(
        'create_phrase',
        'set_head'
      ),

      'required_pattern_fields',
      jsonb_build_array(
        'phrase_type',
        'head_ref',
        'dependent_ref',
        'max_gap'
      )
    )
  ),

  'extension_policy',
  public.phrase_operator_contract_v2()->>'extension_policy'
);
$function$
