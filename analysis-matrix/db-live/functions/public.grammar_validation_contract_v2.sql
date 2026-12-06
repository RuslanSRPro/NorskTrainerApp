-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.grammar_validation_contract_v2()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','grammar-validation-v2',
  'input_layers',jsonb_build_array('predicate_build_v1','clause_build_v1','dependency_build_v2','sentence-local tokens'),
  'authoritative_output','language_graph.grammar_validation_v2.validation_events',
  'diagnostic_output','language_graph.grammar_validation_v2.diagnostics',
  'event_statuses',jsonb_build_array('valid','warning','invalid','unresolved','blocked'),
  'severities',jsonb_build_array('info','warning','error'),
  'validation_families',jsonb_build_array(
    'clause_predicate_integrity','finite_subject_integrity','finite_head_integrity','modal_governance',
    'auxiliary_governance','copular_link','nonfinite_infinitive_shape','dependency_reference_integrity',
    'unresolved_propagation','blocked_propagation'
  ),
  'policy',jsonb_build_array(
    'validation consumes materialized graph state and never re-recognizes constructions',
    'resolved finite clauses must link to exactly one resolved predicate and preserve explicit subject_of relation',
    'finite predicate head/member relations must agree with Predicate Build token indices',
    'modal, auxiliary, copular and marked-infinitive predicates must expose their required resolved dependency topology',
    'nonfinite infinitive clauses must not acquire a guessed subject_of or finite_member edge',
    'clause/dependency hypotheses are propagated as unresolved validation events, not grammar errors',
    'blocked clauses/dependencies are propagated as blocked validation events, not grammar errors',
    'dangling dependency references are structural errors',
    'legacy validations and diagnostics remain immutable and are not an oracle for V2'
  ),
  'deferred',jsonb_build_array(
    'A/B word-order validation until connector/adverbial attachment exists','object/valency validation','control/raising',
    'passive argument mapping','subordinate-clause constraints','semantic/pragmatic interpretation'
  ),
  'architecture_closed_criterion','Known materialized clause/predicate/dependency families are checked by generic structural invariants; adding new grammar checks does not require mutating upstream graph builders.'
);
$function$
