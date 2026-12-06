-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.phrase_build_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','phrase-build-v1',
  'input_layers',jsonb_build_array('language_graph.tokens','language_graph.local_pos_v1','language_graph.morphology_v1','enabled phrase_pattern rules'),
  'phrase_families',jsonb_build_array('AP','NP','VP'),
  'supported_build_strategies',jsonb_build_array('head_only','head_plus_left_dependents','finite_head_plus_following_nonfinite'),
  'authoritative_output','language_graph.phrase_build_v1.resolved_phrases',
  'hypothesis_output','language_graph.phrase_build_v1.phrase_hypotheses',
  'core_policy',jsonb_build_array(
    'authoritative phrase heads require resolved Local POS',
    'finite VP heads additionally require selected finite morphology',
    'ambiguous POS never becomes an authoritative phrase head',
    'compatible ambiguous POS may create explicit phrase hypotheses',
    'NP left dependents are contiguous and already resolved',
    'VP nonfinite extension is authoritative only when POS and morphology are both resolved',
    'unresolved nonfinite extension remains a hypothesis'
  ),
  'compatibility_output','language_graph.phrases retained unchanged',
  'non_goals',jsonb_build_array('structural POS refinement','clause rebuilding','dependency rebuilding','semantic role assignment','probabilistic phrase ranking'),
  'next_layer','structural-pos-refinement-v1'
);
$function$
