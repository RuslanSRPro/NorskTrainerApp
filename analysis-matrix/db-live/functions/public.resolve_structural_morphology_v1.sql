-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb
CREATE OR REPLACE FUNCTION public.resolve_structural_morphology_v1(p_analysis jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_tokens jsonb:=coalesce(p_analysis#>'{language_graph,tokens}',p_analysis->'tokens','[]'::jsonb);
  v_evidence_map jsonb:='{}'::jsonb; v_resolution_map jsonb:='{}'::jsonb;
  v_token jsonb; v_clause jsonb; v_phrase jsonb; v_dep jsonb; v_lc jsonb; v_ev jsonb;
  v_idx integer; v_head integer; v_member integer; v_article_features jsonb; v_pass integer;
  v_src integer; v_tgt integer; v_src_res jsonb; v_tgt_res jsonb; v_constraints jsonb;
  v_lr jsonb; v_rr jsonb; v_pair_count integer; v_left_key text; v_right_key text;
  v_out jsonb:='[]'::jsonb; v_res jsonb;
begin
  -- Base resolution, before context.
  for v_token in select t from jsonb_array_elements(v_tokens) t order by (t->>'token_index')::integer loop
    v_idx:=(v_token->>'token_index')::integer;
    v_resolution_map:=jsonb_set(v_resolution_map,array[v_idx::text],public.resolve_token_morphology_v1(v_token,'[]'::jsonb),true);
  end loop;

  -- Structural finite-head evidence.
  for v_clause in select c from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clauses}','[]'::jsonb)) c loop
    if v_clause->>'finite_token_index' is not null then
      v_idx:=(v_clause->>'finite_token_index')::integer;
      v_ev:=jsonb_build_object('type','feature_constraint','source','clause.finite_token_index','reason_code','finite_predicate_head','features',jsonb_build_object('VerbForm','Fin'));
      v_evidence_map:=public.append_morph_evidence_v1(v_evidence_map,v_idx,v_ev);
      select t into v_token from jsonb_array_elements(v_tokens) t where (t->>'token_index')::integer=v_idx limit 1;
      v_resolution_map:=jsonb_set(v_resolution_map,array[v_idx::text],public.resolve_token_morphology_v1(v_token,v_evidence_map->v_idx::text),true);
    end if;
  end loop;

  -- Article -> NP-head feature evidence.
  for v_phrase in select p from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,phrases}','[]'::jsonb)) p where p->>'type'='NP' loop
    v_head:=(v_phrase->>'head_token_index')::integer; v_article_features:=null;
    for v_member in select value::text::integer from jsonb_array_elements_text(coalesce(v_phrase->'member_token_indices','[]'::jsonb)) loop
      if v_member=v_head then continue; end if;
      select t into v_token from jsonb_array_elements(v_tokens) t where (t->>'token_index')::integer=v_member limit 1;
      for v_lc in select c from jsonb_array_elements(coalesce(v_token->'lexical_classes','[]'::jsonb)) c loop
        if v_lc->>'class_code'='indefinite_article' then v_article_features:=v_lc#>'{evidence,grammatical_features}'; exit; end if;
      end loop;
      exit when v_article_features is not null;
    end loop;
    if v_article_features is not null then
      v_constraints:=public.morph_agreement_constraints_v1(v_article_features);
      v_ev:=jsonb_build_object('type','feature_constraint','source','np.indefinite_article','reason_code','np_article_features','features',v_constraints);
      v_evidence_map:=public.append_morph_evidence_v1(v_evidence_map,v_head,v_ev);
      select t into v_token from jsonb_array_elements(v_tokens) t where (t->>'token_index')::integer=v_head limit 1;
      v_resolution_map:=jsonb_set(v_resolution_map,array[v_head::text],public.resolve_token_morphology_v1(v_token,v_evidence_map->v_head::text),true);
    end if;
  end loop;

  -- Agreement refinement. Repeated passes allow one side to resolve the other.
  for v_pass in 1..3 loop
    for v_dep in select d from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,dependencies}','[]'::jsonb)) d where d->>'relation'='agreement_controller' loop
      v_src:=(v_dep->>'source_token_index')::integer; v_tgt:=(v_dep->>'target_token_index')::integer;
      v_src_res:=v_resolution_map->v_src::text; v_tgt_res:=v_resolution_map->v_tgt::text;

      if v_tgt_res->'selected_reading' is not null then
        v_constraints:=public.morph_agreement_constraints_v1(v_tgt_res#>'{selected_reading,features}');
        if v_constraints<>'{}'::jsonb then
          v_ev:=jsonb_build_object('type','feature_constraint','source','agreement_controller','reason_code','agreement_controller','controller_token_index',v_tgt,'features',v_constraints);
          v_evidence_map:=public.append_morph_evidence_v1(v_evidence_map,v_src,v_ev);
          select t into v_token from jsonb_array_elements(v_tokens) t where (t->>'token_index')::integer=v_src limit 1;
          v_resolution_map:=jsonb_set(v_resolution_map,array[v_src::text],public.resolve_token_morphology_v1(v_token,v_evidence_map->v_src::text),true);
          v_src_res:=v_resolution_map->v_src::text;
        end if;
      end if;

      if v_src_res->'selected_reading' is not null then
        v_constraints:=public.morph_agreement_constraints_v1(v_src_res#>'{selected_reading,features}');
        if v_constraints<>'{}'::jsonb then
          v_ev:=jsonb_build_object('type','feature_constraint','source','agreement_dependent','reason_code','agreement_dependent','dependent_token_index',v_src,'features',v_constraints);
          v_evidence_map:=public.append_morph_evidence_v1(v_evidence_map,v_tgt,v_ev);
          select t into v_token from jsonb_array_elements(v_tokens) t where (t->>'token_index')::integer=v_tgt limit 1;
          v_resolution_map:=jsonb_set(v_resolution_map,array[v_tgt::text],public.resolve_token_morphology_v1(v_token,v_evidence_map->v_tgt::text),true);
          v_tgt_res:=v_resolution_map->v_tgt::text;
        end if;
      end if;

      if v_src_res->'selected_reading' is null and v_tgt_res->'selected_reading' is null then
        v_pair_count:=0; v_left_key:=null; v_right_key:=null;
        for v_lr in select r from jsonb_array_elements(coalesce(v_src_res->'surviving_readings','[]'::jsonb)) r loop
          for v_rr in select r from jsonb_array_elements(coalesce(v_tgt_res->'surviving_readings','[]'::jsonb)) r loop
            if public.morph_agreement_unifies_v1(v_lr->'features',v_rr->'features') then
              v_pair_count:=v_pair_count+1; v_left_key:=v_lr->>'reading_key'; v_right_key:=v_rr->>'reading_key';
            end if;
          end loop;
        end loop;
        if v_pair_count=1 then
          v_evidence_map:=public.append_morph_evidence_v1(v_evidence_map,v_src,jsonb_build_object('type','reading_key','source','agreement_pair_unification','reason_code','unique_agreement_pair','reading_key',v_left_key));
          v_evidence_map:=public.append_morph_evidence_v1(v_evidence_map,v_tgt,jsonb_build_object('type','reading_key','source','agreement_pair_unification','reason_code','unique_agreement_pair','reading_key',v_right_key));
          select t into v_token from jsonb_array_elements(v_tokens) t where (t->>'token_index')::integer=v_src limit 1;
          v_resolution_map:=jsonb_set(v_resolution_map,array[v_src::text],public.resolve_token_morphology_v1(v_token,v_evidence_map->v_src::text),true);
          select t into v_token from jsonb_array_elements(v_tokens) t where (t->>'token_index')::integer=v_tgt limit 1;
          v_resolution_map:=jsonb_set(v_resolution_map,array[v_tgt::text],public.resolve_token_morphology_v1(v_token,v_evidence_map->v_tgt::text),true);
        end if;
      end if;
    end loop;
  end loop;

  for v_token in select t from jsonb_array_elements(v_tokens) t order by (t->>'token_index')::integer loop
    v_idx:=(v_token->>'token_index')::integer; v_res:=v_resolution_map->v_idx::text;
    v_out:=v_out||jsonb_build_array(v_res||jsonb_build_object('token_index',v_idx,'surface',v_token->>'surface'));
  end loop;
  return v_out;
end;
$function$
