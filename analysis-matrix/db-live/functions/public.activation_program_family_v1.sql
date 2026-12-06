-- live definition (pg_get_functiondef), overloads: 1

-- args: p_execution_role text, p_candidate_code text, p_model_type text
CREATE OR REPLACE FUNCTION public.activation_program_family_v1(p_execution_role text, p_candidate_code text, p_model_type text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select case
  when coalesce(p_execution_role,'') in ('adjective_agreement_rule','adjective_agreement_inflector','adjective_agreement_selector','adjective_predicative_agreement')
    or coalesce(p_candidate_code,'') like 'adjective.agreement.%'
    then 'adjective_forms_and_agreement'
  when coalesce(p_execution_role,'') in ('adjective_degree_rule','adjective_degree_inflector','adjective_degree_construction','adjective_phrase_comparison_builder')
    or coalesce(p_candidate_code,'') like 'adjective.degree.%'
    or coalesce(p_candidate_code,'') like 'adjective_phrase.%comparison%'
    or coalesce(p_candidate_code,'') like 'adjective_phrase.%comparative%'
    or coalesce(p_candidate_code,'') like 'adjective_phrase.%superlative%'
    then 'degrees_of_comparison'
  when coalesce(p_execution_role,'') in ('tense_form','predicate_feature','grammar_category')
    and (coalesce(p_candidate_code,'') like 'verb.tense.%' or coalesce(p_model_type,'') ilike '%tense%' or coalesce(p_model_type,'')='grammar_category')
    then 'tense_form_core'
  when coalesce(p_execution_role,'') like '%tense%'
    or coalesce(p_execution_role,'') in ('canonical_tense_selection','alternative_tense_selection','prototype_mapping','temporal_reference_interpretation','temporal_interpretation','discourse_tense_interpretation','feature_definition','feature_interpretation','form_exclusion','usage_constraint','adverbial_function_resolution')
    or coalesce(p_candidate_code,'') like 'verb.tense.%'
    then 'semantic_interpretation'
  when coalesce(p_execution_role,'') in ('construction','construction_rule','construction_constraint','construction_licensing_rule','phrase_structure_rule','adjective_phrase_rule','prepositional_phrase_rule','pp_premodifier_parser','nested_pp_parser','phrase_modifier')
    then 'phrase_and_construction_core'
  when coalesce(p_execution_role,'') like '%word_order%'
    or coalesce(p_execution_role,'') in ('position_rule','placement_rule','placement_constraint_rule','clause_order_rule','final_field_n_slot_pair_order_rule','subjunction_constraint','introducer_licensing_rule','correlate_licensing_rule')
    then 'clause_and_word_order'
  when coalesce(p_execution_role,'') like '%binding%'
    or coalesce(p_execution_role,'') in ('island_constraint','extraction_constraint','dependency_rule','semantic_role_assignment','discourse_perspective')
    then 'binding_extraction_discourse'
  when coalesce(p_execution_role,'') in ('semantic_interpretation','aspect_interpretation','modal_reading_selection','modal_reading_constraint','scope_interpretation','negation_scope_resolution','negation_scope_interpretation','negation_scope_selection','question_interpretation','question_modal_interpretation','conditional_modal_interpretation','counterfactual_interpretation','counterfactual_modal_interpretation','past_modal_interpretation','modal_tense_interpretation','deontic_reading_interpretation','concept_interpretation','interpretation_rule')
    then 'semantic_interpretation'
  when coalesce(p_execution_role,'') like '%formation%'
    or coalesce(p_execution_role,'') like '%deriv%'
    or coalesce(p_execution_role,'') like '%compound%'
    or coalesce(p_execution_role,'') in ('conversion_pattern','suffix_formation_rule')
    then 'wordformation_and_other'
  else 'wordformation_and_other'
end
$function$
