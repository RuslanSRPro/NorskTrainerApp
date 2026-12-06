-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_pedagogical_projection_v1(p_sentence jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_model jsonb := coalesce(p_sentence#>'{analysis,language_graph,sentence_model_v2}','{}'::jsonb);
  v_model_status text := coalesce(v_model->>'status','incomplete');
  v_projection_status text;
  v_points jsonb := '[]'::jsonb;
  v_highlights jsonb := '[]'::jsonb;
  v_notices jsonb := '[]'::jsonb;
  v_hooks jsonb := '{}'::jsonb;
  v_reasons jsonb := '[]'::jsonb;
begin
  if v_model_status='valid' then
    v_projection_status := 'ready';
    v_points := public.pedagogical_learning_points_v1(v_model);
  elsif v_model_status='unresolved' then
    v_projection_status := 'limited';
  elsif v_model_status='blocked' then
    v_projection_status := 'blocked';
  elsif v_model_status='invalid' then
    v_projection_status := 'internal_invalid';
  else
    v_projection_status := 'incomplete';
  end if;

  select coalesce(jsonb_agg(distinct u->>'reason_code' order by u->>'reason_code') filter (where coalesce(u->>'reason_code','')<>''),'[]'::jsonb)
  into v_reasons
  from jsonb_array_elements(coalesce(v_model->'unresolved_index','[]'::jsonb)) u;

  if v_model_status='unresolved' then
    v_notices := jsonb_build_array(jsonb_build_object(
      'id','ppn1:analysis_unresolved',
      'code','analysis_unresolved',
      'status','info',
      'message_key','analysis.unresolved',
      'classification','analysis_uncertainty',
      'reason_codes',v_reasons,
      'grammar_error_claim',false,
      'learner_correction_claim',false,
      'technical_details_visible_default',false
    ));
  elsif v_model_status='blocked' then
    v_notices := jsonb_build_array(jsonb_build_object(
      'id','ppn1:analysis_capability_limited',
      'code','analysis_capability_limited',
      'status','info',
      'message_key','analysis.capability_limited',
      'classification','runtime_capability_limit',
      'reason_codes',v_reasons,
      'grammar_error_claim',false,
      'learner_correction_claim',false,
      'technical_details_visible_default',false
    ));
  elsif v_model_status='invalid' then
    v_notices := jsonb_build_array(jsonb_build_object(
      'id','ppn1:analysis_internal_invalid',
      'code','analysis_internal_invalid',
      'status','internal_error',
      'message_key','analysis.internal_invalid',
      'classification','internal_graph_validation_failure',
      'grammar_error_claim',false,
      'learner_correction_claim',false,
      'technical_details_visible_default',false
    ));
  elsif v_model_status not in ('valid','unresolved','blocked','invalid') then
    v_notices := jsonb_build_array(jsonb_build_object(
      'id','ppn1:analysis_incomplete',
      'code','analysis_incomplete',
      'status','info',
      'message_key','analysis.incomplete',
      'classification','analysis_incomplete',
      'grammar_error_claim',false,
      'learner_correction_claim',false,
      'technical_details_visible_default',false
    ));
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id','pphl1:'||(p->>'id'),
    'learning_point_id',p->>'id',
    'concept_code',p->>'concept_code',
    'display_intent',p->>'display_intent',
    'token_indices',coalesce(p->'highlight_token_indices','[]'::jsonb),
    'roles',coalesce(p->'highlight_roles','[]'::jsonb)
  ) order by (p->>'priority')::int desc,p->>'id'),'[]'::jsonb)
  into v_highlights
  from jsonb_array_elements(v_points) p;

  select jsonb_build_object(
    'concept_codes',coalesce(jsonb_agg(distinct p->>'concept_code' order by p->>'concept_code') filter (where coalesce(p->>'concept_code','')<>''),'[]'::jsonb),
    'topic_ids',coalesce(jsonb_agg(distinct p#>>'{topic,topic_id}' order by p#>>'{topic,topic_id}') filter (where coalesce(p#>>'{topic,topic_id}','')<>''),'[]'::jsonb),
    'topic_codes',coalesce(jsonb_agg(distinct p#>>'{topic,topic_code}' order by p#>>'{topic,topic_code}') filter (where coalesce(p#>>'{topic,topic_code}','')<>''),'[]'::jsonb),
    'current_progress_binding','none_v1',
    'learning_progress_table_scope','lexeme_scoped_not_grammar_topic_scoped',
    'personalized_ranking_status','deferred'
  ) into v_hooks from jsonb_array_elements(v_points) p;

  return jsonb_build_object(
    'version','pedagogical-projection-v1',
    'status',v_projection_status,
    'sentence_model_status',v_model_status,
    'release_code',p_release_code,
    'learning_points',v_points,
    'highlights',v_highlights,
    'analysis_notices',v_notices,
    'personalization_hooks',coalesce(v_hooks,jsonb_build_object(
      'concept_codes','[]'::jsonb,'topic_ids','[]'::jsonb,'topic_codes','[]'::jsonb,
      'current_progress_binding','none_v1','learning_progress_table_scope','lexeme_scoped_not_grammar_topic_scoped','personalized_ranking_status','deferred'
    )),
    'summary',jsonb_build_object(
      'learning_point_count',jsonb_array_length(v_points),
      'primary_point_count',(select count(*) from jsonb_array_elements(v_points) p where p->>'focus_level'='primary'),
      'supporting_point_count',(select count(*) from jsonb_array_elements(v_points) p where p->>'focus_level'='supporting'),
      'highlight_count',jsonb_array_length(v_highlights),
      'notice_count',jsonb_array_length(v_notices),
      'uk_localization_missing_count',(select count(*) from jsonb_array_elements(v_points) p where p#>>'{topic,localization_status,uk}'='missing'),
      'natural_language_explanations_generated',0,
      'learner_error_claims',0
    )
  );
end;
$function$
