-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.clause_field_model_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'version','clause-field-model-v1',
 'scope','bounded simple declarative Schema A only',
 'schema_a_requirements',jsonb_build_array('resolved finite Clause Build V1 clause','explicit subject','subject_token_index < finite_token_index','schema_hint=A','no connector-field token before clause core'),
 'midfield_adverbial','verified sentence_adverbial lexical-class token after finite verb in the same sentence; V1 does not extend canonical Clause Build extent',
 'schema_b_status','deferred',
 'deferred_reasons',jsonb_build_array('subordinate clause not materialized by Clause Build V1','subjunction connector coverage incomplete','connector attachment to subordinate clause absent'),
 'non_goals',jsonb_build_array('fronted declaratives','yes/no questions','subordinate Schema B','full A/B slot filling','adverbial attachment beyond sentence_adverbial lexical class')
);
$function$
