-- live definition (pg_get_functiondef), overloads: 1

-- args: p_program_family text
CREATE OR REPLACE FUNCTION public.activation_batch_priority_v1(p_program_family text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select case p_program_family
 when 'adjective_forms_and_agreement' then 10
 when 'degrees_of_comparison' then 20
 when 'tense_form_core' then 30
 when 'phrase_and_construction_core' then 40
 when 'clause_and_word_order' then 50
 when 'semantic_interpretation' then 60
 when 'binding_extraction_discourse' then 70
 else 80 end
$function$
