-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.construction_resolution_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','construction-resolution-v1',
  'input','language_graph.construction_recognition_v1 {constructions, overlaps, blocked_events}',
  'authoritative_outputs',jsonb_build_array(
    'language_graph.construction_resolution_v1.resolution_groups',
    'language_graph.construction_resolution_v1.construction_decisions',
    'language_graph.construction_resolution_v1.resolved_relations'
  ),
  'decision_states',jsonb_build_array('selected','compatible_component','unresolved','rejected'),
  'group_states',jsonb_build_array('resolved','unresolved','blocked'),
  'relation_states',jsonb_build_array('compatible','competing'),
  'policy',jsonb_build_array(
    'Recognition output is immutable input; Resolution never creates new construction candidates',
    'recognized singleton candidates are selected when no competing overlap or blocked competitor exists',
    'recognition hypotheses remain unresolved until discriminating evidence exists',
    'modal_auxiliary_chain and modal_auxiliary_bare_infinitive may compose into one resolved group',
    'unknown overlapping families default to competing/unresolved rather than winner-by-priority',
    'blocked competitors keep an otherwise recognized candidate unresolved when their spans overlap'
  ),
  'causal_trace','Every decision carries recognition id, reason_code, relation/group evidence, and source provenance when a resolution rule is source-backed.',
  'non_goals',jsonb_build_array(
    'new construction recognition','passive recovery','ellipsis recovery','modal scope interpretation',
    'tense/aspect interpretation','predicate build','clause build','semantic role assignment'
  ),
  'architecture_closed_criterion','Known overlap/competition families attach through compatibility or competition policies and common resolution groups without changing Recognition or upstream runtime code.'
);
$function$
