-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.dependency_build_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','dependency-build-v2',
  'input_layers',jsonb_build_array('predicate_build_v1','clause_build_v1','sentence-local tokens'),
  'authoritative_output','language_graph.dependency_build_v2.dependencies',
  'hypothesis_output','language_graph.dependency_build_v2.dependency_hypotheses',
  'blocked_output','language_graph.dependency_build_v2.blocked_dependencies',
  'entity_types',jsonb_build_array('token','predicate','clause'),
  'relations',jsonb_build_array(
    'predicate_of_clause','subject_of','grammatical_head_of_predicate','finite_member_of_predicate',
    'lexical_head_of_predicate','modal_governs','auxiliary_governs','copula_links_predicative','infinitive_marker_of_predicate'
  ),
  'policy',jsonb_build_array(
    'resolved Clause Build clauses and resolved Predicate Build predicates are the authoritative graph sources',
    'finite resolved clauses emit subject_of only when Clause Build has an explicit subject token',
    'each resolved clause emits predicate_of_clause to its resolved predicate',
    'predicate structural member roles are materialized from Predicate Build fields without re-inferring morphology or construction identity',
    'modal and auxiliary governor edges are emitted only for resolved modal/auxiliary predicate kinds',
    'copula predicative edge is emitted only for resolved copular predicates with an explicit predicative complement token',
    'marked infinitive may emit infinitive_marker_of_predicate but its unexpressed subject never receives a guessed dependency',
    'clause hypotheses produce dependency_hypotheses; blocked clauses produce blocked_dependencies; neither creates authoritative edges',
    'legacy language_graph.dependencies remains immutable and is not an oracle for V2'
  ),
  'statuses',jsonb_build_array('resolved','hypothesis','blocked'),
  'non_goals',jsonb_build_array(
    'object/complement attachment','adverbial attachment','control/raising','semantic roles','passive mapping',
    'coordination','full dependency tree completion','replacement of legacy Dependency Bridge V1'
  ),
  'architecture_closed_criterion','Known predicate/clause structural relations are emitted through generic entity-role mappings; new complement/argument producers can add edges without changing upstream Predicate or Clause contracts.'
);
$function$
