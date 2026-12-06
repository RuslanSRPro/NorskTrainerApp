-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.clause_build_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','clause-build-v1',
  'input_layers',jsonb_build_array('predicate_build_v1','legacy language_graph.clauses as finite subject/schema anchors','sentence-local tokens'),
  'authoritative_output','language_graph.clause_build_v1.clauses',
  'hypothesis_output','language_graph.clause_build_v1.clause_hypotheses',
  'blocked_output','language_graph.clause_build_v1.blocked_clauses',
  'clause_types',jsonb_build_array('finite','nonfinite'),
  'clause_forms',jsonb_build_array('finite_predicate_core','nonfinite_infinitive'),
  'extent_model',jsonb_build_object('finite','core extent from explicit subject anchor through predicate extent; complements/adjuncts are not silently absorbed','nonfinite','predicate construction extent only until attachment/valency is resolved'),
  'subject_model',jsonb_build_object('finite','explicit subject inherited only when legacy finite anchor matches the predicate finite token','nonfinite','unexpressed by default; control/raising/coreference is deferred'),
  'policy',jsonb_build_array(
    'resolved finite predicates with an explicit finite subject anchor produce authoritative finite clauses',
    'resolved nonfinite_infinitive predicates produce authoritative nonfinite clause units with unexpressed subject',
    'predicate hypotheses produce clause hypotheses and never authoritative clauses',
    'blocked predicates produce blocked clauses and suppress finite fallback',
    'bare infinitive inside modal/auxiliary compound predicates remains inside the finite clause and never becomes a separate nonfinite clause',
    'word-order schema from legacy clauses is compatibility evidence only and is exposed as schema_hint',
    'Predicate Build and legacy language_graph.clauses are immutable inputs'
  ),
  'statuses',jsonb_build_array('resolved','hypothesis','blocked'),
  'attachment_states',jsonb_build_array('matrix_or_sentence_core','unresolved_nonfinite_attachment'),
  'non_goals',jsonb_build_array('full subordinate-clause recognition','complement/adjunct attachment','control/raising','semantic subject recovery','imperative recovery','question typing','coordination','dependency rebuild','semantic roles','word-order validation'),
  'architecture_closed_criterion','Known predicate types map to common finite/nonfinite clause units, while new subject/attachment producers can be added without mutating Predicate Build or the clause object contract.'
);
$function$
