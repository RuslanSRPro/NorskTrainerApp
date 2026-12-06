-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.interpretation_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','interpretation-v2',
  'input_layers',jsonb_build_array('grammar_validation_v2','predicate_build_v1','clause_build_v1','dependency_build_v2','morphology_v1','sentence-local tokens'),
  'authoritative_output','language_graph.interpretation_v2.interpretations',
  'hypothesis_output','language_graph.interpretation_v2.interpretation_hypotheses',
  'blocked_output','language_graph.interpretation_v2.blocked_interpretations',
  'fact_families',jsonb_build_array('finite_predication','morphological_tense','perfect_tense_form','modal_structure','copular_predication','nonfinite_infinitive_profile'),
  'policy',jsonb_build_array(
    'interpretation consumes validated materialized graph facts and never rebuilds syntax',
    'interpretation facts are dimension-specific and additive rather than one monolithic sentence meaning',
    'finite morphological tense is read only from selected morphology on the finite predicate token',
    'perfect tense form requires a validated auxiliary_compound with ha as finite auxiliary and a resolved past-participle lexical head',
    'modal_structure preserves ordered modal operators but does not assign epistemic/deontic meaning, future meaning, or semantic scope',
    'copular_predication links explicit subject and predicative complement but does not force identifying/characterizing subtype',
    'nonfinite infinitive profile records absent overt subject and lack of independent tense/modal marking; PRO/controller resolution remains deferred',
    'invalid Grammar Validation V2 globally gates authoritative interpretation for the sentence analysis',
    'unresolved and blocked upstream states propagate as interpretation_hypotheses / blocked_interpretations rather than semantic errors',
    'legacy language_graph.interpretations remains immutable and is not an oracle for V2'
  ),
  'statuses',jsonb_build_array('resolved','hypothesis','blocked'),
  'deferred_dimensions',jsonb_build_array('semantic_modal_scope','modal_reading','future_reading','lexical_aspect','control_PRO','nonfinite_attachment','semantic_roles','passive','copular_semantic_subtype'),
  'architecture_closed_criterion','New validated interpretation dimensions are added as independent facts with provenance; existing syntax and interpretation facts do not need mutation.'
);
$function$
