-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.pedagogical_projection_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
  'version','pedagogical-projection-v1',
  'input','language_graph.sentence_model_v2',
  'authoritative_output','language_graph.pedagogical_projection_v1',
  'sections',jsonb_build_array('learning_points','highlights','analysis_notices','personalization_hooks','summary'),
  'projection_status_values',jsonb_build_array('ready','limited','blocked','internal_invalid','incomplete'),
  'learning_point_status','resolved_only',
  'policy',jsonb_build_array(
    'do not reparse or create new grammar claims',
    'emit learning points only from resolved Interpretation V2 facts when Sentence Model V2 status is valid',
    'map learning points to stable grammar_topics when an exact supported topic exists',
    'preserve source candidate codes and upstream entity ids as hidden technical trace',
    'unresolved and blocked analysis states become learner-safe analysis notices rather than grammar-error claims',
    'internal invalidity is an analysis-system state, never evidence that the learner sentence is ungrammatical',
    'no natural-language explanation text is generated in V1; emit message/display keys and topic refs for a separate localization/content layer',
    'Ukrainian localization is explicit-missing when unavailable and never silently falls back to Russian',
    'learning_progress is not read; projection is deterministic for the same Sentence Model'
  ),
  'learning_point_families',jsonb_build_array('subject_predicate','present','preterite','present_perfect','preterite_perfect','modal_verbs','copular_predication','marked_infinitive'),
  'highlight_roles',jsonb_build_array('subject','predicate','finite_head','lexical_head','modal_chain','copula','predicative','infinitive_marker','infinitive_head'),
  'notice_codes',jsonb_build_array('analysis_unresolved','analysis_capability_limited','analysis_internal_invalid','analysis_incomplete'),
  'non_goals',jsonb_build_array('error_correction','acceptability_judgment','exercise_generation','CEFR_ranking','personalized_selection','spaced_repetition_updates','natural_language_explanation_generation')
);
$function$
