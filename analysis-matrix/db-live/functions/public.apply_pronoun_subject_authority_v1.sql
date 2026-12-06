-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_pronoun_subject_authority_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
-- R107 (bounded 3-token OVS) + R119 (patterns b, c) + R121 (rule 2: post-finite nominative pronoun, V2 inversion).
declare
  v_tokens jsonb := coalesce(p_analysis#>'{language_graph,tokens}', '[]'::jsonb);
  v_plane  jsonb := p_analysis#>'{language_graph,pronoun_subject_evidence_v1}';
  v_n int; v_finite_count int; v_finite_idx int; v_finite_surface text;
  v_t1 jsonb; v_t3 jsonb; v_reason text := null; v_pattern text;
  v_subject_idx int; v_subject_surface text; v_vp_id text;
  v_nom_count int; v_nom_idx int;
begin
  select count(*) into v_n from jsonb_array_elements(v_tokens);

  -- gates shared by both rules
  if coalesce(v_plane->>'status','') <> 'evidence_attached' then
    v_reason := 'no_subject_evidence';
  elsif jsonb_array_length(coalesce(p_analysis#>'{language_graph,clauses}','[]'::jsonb)) > 0 then
    v_reason := 'clauses_present';
  elsif exists (select 1 from jsonb_array_elements(v_tokens) t where public.structural_token_has_class_v1(t,'subjunction_connector')) then
    v_reason := 'connector_present';
  end if;
  if v_reason in ('no_subject_evidence','clauses_present','connector_present') then
    return jsonb_set(p_analysis, '{language_graph,pronoun_subject_authority_v1}', jsonb_build_object(
      'version', 'pronoun-subject-authority-v1', 'release_code', p_release_code,
      'status', 'not_applied', 'reason', v_reason), true);
  end if;

  -- rule 1 (R107/R119): exactly 3 tokens, one finite verb at token 2, evidence patterns a/b/c
  if v_n <> 3 then
    v_reason := 'shape_not_bounded';
  else
    select count(distinct (t->>'token_index')::int), min((t->>'token_index')::int)
      into v_finite_count, v_finite_idx
    from jsonb_array_elements(v_tokens) t
    cross join lateral jsonb_array_elements(coalesce(t#>'{morphology,readings}','[]'::jsonb)) mr
    where mr->>'source_pos' = 'verb' and mr#>>'{features,VerbForm}' = 'Fin';
    if v_finite_count <> 1 then v_reason := 'finite_count_not_one';
    elsif v_finite_idx <> 2 then v_reason := 'finite_not_second';
    else
      select x into v_t1 from jsonb_array_elements(v_plane->'tokens') x where (x->>'token_index')::int = 1;
      select x into v_t3 from jsonb_array_elements(v_plane->'tokens') x where (x->>'token_index')::int = 3;
      v_pattern := case
        when v_t1 is null or v_t3 is null then null
        when v_t1->>'subject_evidence' = 'opposes_subject' and v_t1->>'strength' = 'default'
         and v_t3->>'subject_evidence' = 'supports_subject' and v_t3->>'strength' = 'default'
          then 'accusative_pronoun_finite_nominative_pronoun'
        when v_t1->>'subject_evidence' = 'case_neutral'
         and v_t3->>'subject_evidence' = 'supports_subject' and v_t3->>'strength' = 'default'
          then 'caseless_pronoun_finite_nominative_pronoun'
        when v_t1->>'subject_evidence' = 'opposes_subject' and v_t1->>'strength' = 'default'
         and v_t3->>'subject_evidence' = 'case_neutral'
          then 'accusative_pronoun_finite_caseless_pronoun'
      end;
      if v_pattern is null then v_reason := 'evidence_pattern_not_ovs';
      else v_subject_idx := 3; v_finite_idx := 2; end if;
    end if;
  end if;

  -- rule 2 (R121): exactly one default nominative pronoun in the sentence, and the token right before it has a
  -- finite verb reading -> that pronoun is the subject (V2 inversion: object/adverbial/wh first, or verb-first question).
  if v_subject_idx is null then
    select count(*), min((x->>'token_index')::int) into v_nom_count, v_nom_idx
    from jsonb_array_elements(coalesce(v_plane->'tokens','[]'::jsonb)) x
    where x->>'subject_evidence' = 'supports_subject' and x->>'strength' = 'default';
    if v_nom_count = 1 and v_nom_idx > 1 and exists (
         select 1 from jsonb_array_elements(v_tokens) t
         cross join lateral jsonb_array_elements(coalesce(t#>'{morphology,readings}','[]'::jsonb)) mr
         where (t->>'token_index')::int = v_nom_idx - 1
           and mr->>'source_pos' = 'verb' and mr#>>'{features,VerbForm}' = 'Fin') then
      v_subject_idx := v_nom_idx; v_finite_idx := v_nom_idx - 1;
      v_pattern := 'post_finite_nominative_pronoun';
    end if;
  end if;

  if v_subject_idx is null then
    return jsonb_set(p_analysis, '{language_graph,pronoun_subject_authority_v1}', jsonb_build_object(
      'version', 'pronoun-subject-authority-v1', 'release_code', p_release_code,
      'status', 'not_applied', 'reason', v_reason), true);
  end if;

  select t->>'surface' into v_finite_surface from jsonb_array_elements(v_tokens) t where (t->>'token_index')::int = v_finite_idx;
  select t->>'surface' into v_subject_surface from jsonb_array_elements(v_tokens) t where (t->>'token_index')::int = v_subject_idx;
  v_vp_id := 'vp:' || v_finite_idx;

  -- add the VP without discarding phrases already built upstream (a phrase with the same id is replaced)
  p_analysis := jsonb_set(p_analysis, '{language_graph,phrases}',
    coalesce((select jsonb_agg(ph) from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,phrases}','[]'::jsonb)) ph
              where ph->>'id' is distinct from v_vp_id), '[]'::jsonb)
    || jsonb_build_array(jsonb_build_object(
      'id', v_vp_id, 'type', 'VP', 'head_token_index', v_finite_idx, 'head_surface', v_finite_surface, 'role', 'predicate',
      'member_token_indices', jsonb_build_array(v_finite_idx), 'compatibility_origin', 'pronoun_subject_authority_v1')), true);
  p_analysis := jsonb_set(p_analysis, '{language_graph,clauses}', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
    'id', 'clause:0', 'type', 'finite', 'schema', 'A',
    'subject_token_index', v_subject_idx, 'subject_surface', v_subject_surface,
    'predicate_phrase_id', v_vp_id, 'finite_token_index', v_finite_idx, 'finite_surface', v_finite_surface,
    'compatibility_origin', 'pronoun_subject_authority_v1', 'subject_authority', 'pronoun_case_v1'))), true);

  return jsonb_set(p_analysis, '{language_graph,pronoun_subject_authority_v1}', jsonb_build_object(
    'version', 'pronoun-subject-authority-v1', 'release_code', p_release_code,
    'status', 'applied', 'pattern', v_pattern,
    'subject_token_index', v_subject_idx, 'finite_token_index', v_finite_idx)
    || case when v_pattern = 'post_finite_nominative_pronoun' then jsonb_build_object('provenance', jsonb_build_array(
         jsonb_build_object('candidate_id','cbf5deb2-3c0a-4461-850d-87fd8f0d772f','candidate_code','sentence.word_order.schema.a.slot_order','source_section','9.2','role','schema_a_resolver: F-v-n, subject slot n follows the finite verb v'),
         jsonb_build_object('candidate_id','63046d96-6f82-455d-818b-cae1b82b4112','candidate_code','sentence.word_order.prefield.object.direct_object_allowed','source_section','9.4.2.2','role','direct object may fill the prefield'),
         jsonb_build_object('candidate_id','a2e1104d-4c15-4f20-816c-28cd2d899450','candidate_code','sentence.word_order.prefield.adverbial.free_adverbial_allowed','source_section','9.4.2.3','role','free adverbial may fill the prefield'),
         jsonb_build_object('candidate_id','01c73998-7ea6-4872-ba52-7abbc8d46591','candidate_code','sentence.word_order.main_clause.yes_no_question.empty_prefield_finite_first','source_section','9.3.1','role','yes/no question: finite verb first'),
         jsonb_build_object('candidate_id','1e731c5d-0f35-4350-b417-76b9f7efc552','candidate_code','sentence.word_order.main_clause.wh_question.filled_prefield','source_section','9.3.1','role','wh-question: wh constituent in the prefield'),
         jsonb_build_object('candidate_id','cbc2cae7-fc9f-4cf4-8ad9-0ecb6386d702','candidate_code','sentence.word_order.v2.non_subject_first_subject_after_finite_reference','source_section','9.1','role','reference for explanation only')))
       else '{}'::jsonb end, true);
end;
$function$
