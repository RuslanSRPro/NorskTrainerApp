-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.local_pos_disambiguation_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','local-pos-disambiguation-v1',
  'input',jsonb_build_array('surface candidates','lexical classes','morphology_v1','optional external POS evidence'),
  'authoritative_output','language_graph.local_pos_v1',
  'compatibility_output','existing token.nrg_resolution retained unchanged',
  'core_distinction','source candidate POS and resolved grammatical POS are separate fields',
  'resolution_policy',jsonb_build_array(
    'hard lexical-class and morphology POS evidence must agree',
    'external require_pos/exclude_pos evidence is deterministic',
    'without hard evidence, unanimous source POS resolves POS',
    'multiple remaining POS hypotheses stay ambiguous',
    'hard evidence conflicts are explicit conflicts'
  ),
  'evidence_types',jsonb_build_array('lexical_class_pos','morphology_selected_pos','morphology_pos_consensus','source_candidate_pos','require_pos','exclude_pos'),
  'statuses',jsonb_build_array('resolved_single','resolved_by_evidence','ambiguous','conflict','no_pos_candidate','unsupported'),
  'non_goals',jsonb_build_array('lexeme/sense disambiguation','construction resolution','probabilistic ranking','structural POS refinement'),
  'deferred_context_producers',jsonb_build_array('modal-governed infinitive','copular predicative','NP internal structural evidence'),
  'architecture_closed_criterion','new POS rule families supply generic require_pos/exclude_pos or lexical-class evidence without changing resolver code'
);
$function$
