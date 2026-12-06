-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.morphological_disambiguation_contract_v1()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'version','morphological-disambiguation-v1',
 'input','normalized morphology readings + explicit evidence',
 'authoritative_output','language_graph.morphology_v1',
 'compatibility_output','language_graph.morph_resolutions unchanged',
 'operators',jsonb_build_array('feature_constraint','reading_key','agreement_feature_unification'),
 'feature_semantics',jsonb_build_object('missing_feature','underspecified_not_conflict','explicit_conflict','reject_reading','plural_gender','not_constraining'),
 'statuses',jsonb_build_array('no_morph_reading','resolved_single','resolved_by_evidence','ambiguous','conflict','unsupported'),
 'evidence_sources',jsonb_build_array('finite_predicate_head','np_article_features','agreement_controller','agreement_dependent','unique_agreement_pair'),
 'pos_boundary','cross-POS hypotheses may survive; general POS selection belongs to Local POS Disambiguation V1',
 'non_goals',jsonb_build_array('semantic sense disambiguation','general POS ranking','construction resolution','probabilistic scoring'),
 'architecture_closed_criterion','new morphology readings and constraints use normalized features/evidence without rule-specific branches in structural core'
);
$function$
