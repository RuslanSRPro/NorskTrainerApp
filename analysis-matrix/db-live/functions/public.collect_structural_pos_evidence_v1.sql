-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.collect_structural_pos_evidence_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_tokens jsonb:=coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb);
  v_morph jsonb:=coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb);
  v_hyp jsonb:=coalesce(p_analysis#>'{language_graph,phrase_build_v1,phrase_hypotheses}','[]'::jsonb);
  v_hard jsonb:='{}'::jsonb; v_soft jsonb:='{}'::jsonb; v_events jsonb:='[]'::jsonb;
  h jsonb; base_t jsonb; target_t jsonb; target_m jsonb;
  base_idx integer; target_idx integer;
  v_modal_source jsonb; v_profile_source jsonb; v_np_source jsonb;
begin
  select jsonb_build_object('candidate_id',id,'candidate_code',extracted_payload->>'candidate_code','source_section',source_section,'verification_status',status)
  into v_modal_source
  from public.grammar_knowledge_candidates
  where extracted_payload->>'candidate_code'='verb.modal_auxiliary.bare_infinitive' and status in ('verified','source_verified')
  order by verified_at desc nulls last limit 1;

  select jsonb_build_object('candidate_id',id,'candidate_code',extracted_payload->>'candidate_code','source_section',source_section,'verification_status',status)
  into v_profile_source
  from public.grammar_knowledge_candidates
  where extracted_payload->>'candidate_code'='verb.modal_auxiliary.core_profile' and status in ('verified','source_verified')
  order by verified_at desc nulls last limit 1;

  select jsonb_build_object('rule_id',r.id,'rule_code',r.code,'constraint_strength',r.result->>'constraint_strength')
  into v_np_source
  from public.grammar_runtime_releases rel
  join public.grammar_runtime_release_rules rr on rr.release_id=rel.id and rr.is_enabled
  join public.grammar_rules r on r.id=rr.rule_id
  where rel.code=p_release_code and r.code='nrg_rt_v1.structural.noun_phrase.noun_head'
  limit 1;

  for h in select x from jsonb_array_elements(v_hyp) x loop
    if h->>'type'='NP' and h->>'required_pos'='noun' and h->>'support_strength'='structural_context' then
      target_idx:=nullif(h->>'head_token_index','')::integer;
      if target_idx is not null then
        v_soft:=public.structural_pos_append_evidence_v1(v_soft,target_idx,jsonb_strip_nulls(jsonb_build_object(
          'type','structural_phrase_support','strength','supporting','pos','noun','reason_code','np_structural_context_support',
          'phrase_hypothesis_id',h->>'id','left_context',h->>'left_context','source_rule',v_np_source
        )));
        v_events:=v_events||jsonb_build_array(jsonb_build_object('event','soft_pos_support','token_index',target_idx,'pos','noun','source_hypothesis_id',h->>'id','reason_code','np_structural_context_support'));
      end if;
    end if;

    if h->>'reason_code'='possible_nonfinite_vp_extension' then
      base_idx:=nullif(h->>'base_head_token_index','')::integer;
      target_idx:=nullif(h->>'proposed_member_token_index','')::integer;
      base_t:=public.phrase_build_item_by_index_v1(v_tokens,base_idx);
      target_t:=public.phrase_build_item_by_index_v1(v_tokens,target_idx);
      target_m:=public.phrase_build_item_by_index_v1(v_morph,target_idx);

      if base_t is not null and target_t is not null
         and public.structural_pos_token_matches_compiled_class_v1(base_t,p_release_code,'modal_verb')
         and public.structural_pos_morph_has_verb_infinitive_v1(target_m)
      then
        v_hard:=public.structural_pos_append_evidence_v1(v_hard,target_idx,jsonb_strip_nulls(jsonb_build_object(
          'type','require_pos','pos','verb','reason_code','modal_governed_bare_infinitive',
          'source','structural-pos-refinement-v1','governor_token_index',base_idx,'governor_surface',base_t->>'surface',
          'phrase_hypothesis_id',h->>'id','source_candidates',jsonb_build_array(v_modal_source,v_profile_source)
        )));
        v_events:=v_events||jsonb_build_array(jsonb_build_object('event','hard_pos_requirement','token_index',target_idx,'pos','verb','governor_token_index',base_idx,'source_hypothesis_id',h->>'id','reason_code','modal_governed_bare_infinitive'));
      elsif base_t is not null and public.structural_pos_token_matches_compiled_class_v1(base_t,p_release_code,'copula') then
        v_events:=v_events||jsonb_build_array(jsonb_build_object(
          'event','deferred_structural_ambiguity','token_index',target_idx,'governor_token_index',base_idx,
          'reason_code','copular_predicative_may_be_nominal_or_adjectival','source_hypothesis_id',h->>'id'
        ));
      end if;
    end if;
  end loop;

  return jsonb_build_object('hard_evidence_by_token',v_hard,'soft_evidence_by_token',v_soft,'events',v_events);
end;
$function$
