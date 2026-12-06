-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.sentence_model_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','sentence-model-v2',
  'input','document_graph.sentences[].{metadata,analysis.language_graph.*}',
  'authoritative_output','analysis.language_graph.sentence_model_v2',
  'sections',jsonb_build_array('sentence','tokens','syntax','semantics','validation','entity_index','unresolved_index','source_layers','summary'),
  'status_values',jsonb_build_array('valid','unresolved','blocked','invalid','warning','incomplete'),
  'token_contract',jsonb_build_object(
    'surface_stream','analysis.source_tokens / Tokenizer V2, including punctuation',
    'local_offsets','sentence-local Unicode [start,end)',
    'document_offsets','sentence.document_start_char + local offsets',
    'grammar_enrichment','join existing language_graph token, morphology_v1 and structural_pos_v1 facts by sentence-local token_index',
    'no_new_disambiguation',true
  ),
  'syntax_contract',jsonb_build_object(
    'phrases','Phrase Build V1 resolved_phrases + phrase_hypotheses',
    'constructions','Construction Recognition V1 candidates + Construction Resolution V1 groups/decisions/relations',
    'predicates','Predicate Build V1 resolved/hypothesis/blocked',
    'clauses','Clause Build V1 resolved/hypothesis/blocked',
    'dependencies','Dependency Build V2 authoritative dependencies'
  ),
  'semantic_contract','Interpretation V2 facts/hypotheses/blocked are copied by value without reinterpretation',
  'validation_contract','Grammar Validation V2 summary/events/diagnostics are copied by value; model status mirrors overall_status',
  'unresolved_contract','Only causally live unresolved/blocked states from construction resolution onward enter unresolved_index; upstream phrase hypotheses may remain evidence without making the final model unresolved',
  'entity_identity','Upstream entity ids are preserved; tokens use tok:<sentence-local-token-index>',
  'immutability','Sentence Model V2 is additive and must not mutate any upstream layer',
  'non_goals',jsonb_build_array('reparse','resolve_new_grammar','semantic_roles','control_PRO','passive_recovery','cross_sentence_coreference','pedagogical_projection','visual_layout')
);
$function$
