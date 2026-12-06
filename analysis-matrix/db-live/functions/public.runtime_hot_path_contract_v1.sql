-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.runtime_hot_path_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','runtime-hot-path-isolation-contract-v1',
 'principle','Text runtime consumes compiled/materialized runtime facts; source graph, compiler, activation planning and architecture audits are offline/control-plane only.',
 'runtime_allowed',jsonb_build_array('grammar_runtime_releases','grammar_runtime_release_rules','grammar_rules','grammar_rule_triggers','grammar_rule_sources','grammar_runtime_lexical_overlays_v1','grammar_lexical_classes','grammar_lexical_class_members','lexemes','lexeme_form_variants','canonical runtime operator functions'),
 'build_only',jsonb_build_array('grammar_knowledge_candidates','runtime manifests/compiler plans','operator/scoped templates','activation readiness/planning','representative suite audits','compiler closure audits'),
 'source_derived_runtime_fact_policy','Materialize once into versioned runtime storage with provenance; never re-query Source Graph per user text.',
 'diagnostics_policy','Architecture/build diagnostics are invoked explicitly via a separate diagnostic wrapper and are absent from the production hot path.',
 'ai_teacher_policy','Teacher/explanation consumes canonical facts and provenance; it must not reparse raw text independently.'
);
$function$
