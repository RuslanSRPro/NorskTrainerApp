-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.dependency_ir_adapter_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','dependency-ir-adapter-v2',
 'input_model','compiled dependency_pattern IR v1',
 'target_model','Clause Build V1 + Predicate Build V1 + Dependency Build V2 entities',
 'field_adapters',jsonb_build_array(
  jsonb_build_object('legacy_ref','clause.type','v2_ref','clause.clause_type'),
  jsonb_build_object('legacy_ref','clause.predicate_phrase_id','v2_ref','clause.predicate_id','entity_upgrade','phrase->predicate'),
  jsonb_build_object('legacy_ref','clause.subject_token_index','v2_ref','clause.subject_token_index')
 ),
 'hardcoded_rule_codes',jsonb_build_array(),
 'unknown_binding_policy','explicit_unsupported'
);
$function$
