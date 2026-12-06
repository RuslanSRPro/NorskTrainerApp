-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.runtime_pattern_operator_registry_v3()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
select public.runtime_pattern_operator_registry_v2() || jsonb_build_object(
  'version','runtime-pattern-operator-registry-v3',
  'operators',(public.runtime_pattern_operator_registry_v2()->'operators') || jsonb_build_array(
    jsonb_build_object(
      'pattern_type','morphological_inflection',
      'status','executable',
      'operator','morphological-inflection-operator-v1',
      'requires',jsonb_build_array('source_verified lexeme form pair'),
      'productive_generation',false,
      'unknown_lexeme_policy','no_evidence'
    )
  )
);
$function$
