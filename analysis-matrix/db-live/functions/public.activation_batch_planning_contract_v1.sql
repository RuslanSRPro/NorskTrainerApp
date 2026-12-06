-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.activation_batch_planning_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
  'version','activation-batch-planning-v1',
  'source_release','runtime-structural-v1.23',
  'planning_release','runtime-structural-v1.24',
  'scope_state','needs_manifest',
  'batch_key','program_family + execution_role',
  'model_type_role','evidence_dimension',
  'activation_allowed',false,
  'priority_order',jsonb_build_array(
    'adjective_forms_and_agreement',
    'degrees_of_comparison',
    'tense_form_core',
    'phrase_and_construction_core',
    'clause_and_word_order',
    'semantic_interpretation',
    'binding_extraction_discourse',
    'wordformation_and_other'
  ),
  'required_regression_suite','forms-tenses-degrees-golden-v1'
)
$function$
