-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.structural_pos_refinement_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','structural-pos-refinement-v1',
  'input_layers',jsonb_build_array('language_graph.local_pos_v1','language_graph.morphology_v1','language_graph.phrase_build_v1.phrase_hypotheses','compiled lexical/source evidence in release metadata'),
  'authoritative_output','language_graph.structural_pos_v1.refined_local_pos',
  'trace_output','language_graph.structural_pos_v1.token_resolutions',
  'evidence_policy',jsonb_build_array(
    'hard structural evidence is translated only to generic require_pos/exclude_pos accepted by Local POS V1',
    'soft phrase support is observable but does not force a POS',
    'modal auxiliary plus bare-infinitive VP hypothesis can require verb POS',
    'NP article context is supporting evidence only in V1',
    'copular predicative ambiguity is explicitly deferred because predicatives may be nominal or adjectival'
  ),
  'statuses',jsonb_build_array('resolved_by_structure','unchanged_resolved','ambiguous_with_structural_support','ambiguous_no_structural_resolution','conflict','no_pos_candidate','unsupported'),
  'feedback_policy','refinement is additive; Local POS V1 and Phrase Build V1 outputs are not mutated',
  'non_goals',jsonb_build_array('lexeme/sense disambiguation','copular predicative resolution','phrase hypothesis promotion','construction resolution','probabilistic ranking'),
  'architecture_closed_criterion','new structural POS producers emit generic hard or soft evidence without changing Local POS resolver code'
);
$function$
