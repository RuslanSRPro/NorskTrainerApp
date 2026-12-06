-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.subordinate_construction_recognition_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'version','subordinate-construction-recognition-v1',
 'purpose','Bridge resolved subordinate clause cores to explicit construction identity and marker structure before attachment/function/semantic resolution.',
 'inputs',jsonb_build_array('language_graph.tokens','language_graph.subordinate_clause_foundation_v2','runtime source facts'),
 'outputs',jsonb_build_array('constructions','construction_hypotheses','marker_relations','unresolved_requirements'),
 'resolved_scope',jsonb_build_array('foundation-anchored subordinate construction','simple marker relation','nominal at-clause identity','fordi-introduced adverbial-clause identity'),
 'hypothesis_scope',jsonb_build_array('for at compound-subjunction candidate','slik at compound-subjunction candidate'),
 'explicitly_deferred',jsonb_build_array('matrix attachment','clause syntactic function','valency','causal-vs-temporal semantics','compound-subjunction disambiguation requiring semantics/valency/prosody','relative/control/raising analysis'),
 'ud_alignment',jsonb_build_object('internal_marker_relation','mark','future_external_clause_relations',jsonb_build_array('ccomp','advcl','csubj','acl:relcl','xcomp')),
 'safety','Never infer semantic subtype or clause attachment from surface connector alone. Hypothesis is not a resolved fact.',
 'teacher_policy','Pedagogical explanations may consume only resolved facts; hypotheses are analysis notices, not learner corrections.'
);
$function$
