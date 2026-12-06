-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.subordinate_clause_foundation_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','subordinate-clause-foundation-v1',
 'authoritative_output','document_graph.sentences[].analysis.language_graph.subordinate_clause_foundation_v1',
 'input_layers',jsonb_build_array('sentence_model_v2.tokens','phrase_build_v1.resolved_phrases','clause_build_v1.clauses','verified NRG candidate metadata'),
 'connector_policy',jsonb_build_object(
   'existing','reuse token lexical class subjunction_connector',
   'release_scoped_overlay','source-verified subordinate candidates with exact extracted_payload.details.subjunction',
   'global_lexical_class_mutation',false,
   'broad_introducer_lists','not promoted to resolved connector in v1'
 ),
 'resolved_core',jsonb_build_array('connector_field','explicit_subject','finite_verb','sentence_adverbial_midfield','schema_B_default','relative_order_B_observation'),
 'attachment_policy','subordinate attachment/function remains unresolved; no valency inference',
 'schema_policy','B is the compiled/default subordinate schema; order conflicts are observed but not promoted to learner errors because A-form overrides are not resolved in v1',
 'non_goals',jsonb_build_array('matrix attachment','syntactic function','om/wh disambiguation','omitted at','schema A subordinate override resolution','reported speech semantics','deixis','tense shift','recursive embedding'),
 'immutability','additive child layer only; parent v1.21 outputs are unchanged'
);
$function$
