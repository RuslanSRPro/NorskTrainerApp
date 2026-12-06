-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.construction_recognition_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','construction-recognition-v1',
  'input_layers',jsonb_build_array('Tokenizer V2 sentence-local tokens','morphology_v1','local_pos_v1','phrase_build_v1','structural_pos_v1','release-compiled lexical/source snapshots'),
  'authoritative_output','language_graph.construction_recognition_v1.constructions',
  'candidate_statuses',jsonb_build_array('recognized','hypothesis'),
  'families',jsonb_build_array('modal_auxiliary_bare_infinitive','modal_auxiliary_chain','marked_infinitive','auxiliary_nonfinite_complement','copular_predicative'),
  'recognition_policy',jsonb_build_array(
    'recognition materializes structurally supported construction candidates',
    'recognized means construction identity has sufficient evidence, not that semantic interpretation is resolved',
    'hypothesis preserves a structurally plausible construction when POS/lexical-role ambiguity remains',
    'overlapping constructions are retained and exposed explicitly',
    'recognition never mutates morphology, Local POS, Phrase Build, or Structural POS outputs'
  ),
  'resolution_boundary',jsonb_build_array(
    'no winner is selected among overlapping candidates',
    'no modal scope or tense/aspect interpretation is assigned',
    'copular ambiguous complement type remains unresolved',
    'bli copula-vs-auxiliary role remains a hypothesis when evidence is insufficient'
  ),
  'blocked_policy','unsupported/upstream-dependent patterns appear as blocked_events rather than false constructions',
  'non_goals',jsonb_build_array('construction resolution','passive resolution','ellipsis recovery','semantic role assignment','scope resolution','predicate build','clause build'),
  'architecture_closed_criterion','new known construction families can be added as evidence producers using compiled lexical/source snapshots and common construction objects without changing upstream layers'
);
$function$
