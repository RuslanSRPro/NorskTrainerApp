-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.resolve_structural_pos_refinement_v1(p_analysis jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_tokens jsonb:=coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb);
  v_local jsonb:=coalesce(p_analysis#>'{language_graph,local_pos_v1}','[]'::jsonb);
  v_morph jsonb:=coalesce(p_analysis#>'{language_graph,morphology_v1}','[]'::jsonb);
  v_evidence_layer jsonb; v_hard_map jsonb; v_soft_map jsonb;
  v_token jsonb; v_base jsonb; v_m jsonb; v_hard jsonb; v_soft jsonb; v_refined jsonb;
  v_idx integer; v_status text; v_out jsonb:='[]'::jsonb; v_refined_array jsonb:='[]'::jsonb;
  v_resolved_by_structure integer:=0; v_supported_ambiguous integer:=0; v_conflicts integer:=0;
begin
  v_evidence_layer:=public.collect_structural_pos_evidence_v1(p_analysis,p_release_code);
  v_hard_map:=coalesce(v_evidence_layer->'hard_evidence_by_token','{}'::jsonb);
  v_soft_map:=coalesce(v_evidence_layer->'soft_evidence_by_token','{}'::jsonb);

  for v_token in select t from jsonb_array_elements(v_tokens) t order by (t->>'token_index')::integer loop
    v_idx:=(v_token->>'token_index')::integer;
    v_base:=public.phrase_build_item_by_index_v1(v_local,v_idx);
    v_m:=public.phrase_build_item_by_index_v1(v_morph,v_idx);
    v_hard:=coalesce(v_hard_map->v_idx::text,'[]'::jsonb);
    v_soft:=coalesce(v_soft_map->v_idx::text,'[]'::jsonb);
    v_refined:=public.resolve_local_pos_token_v1(v_token,coalesce(v_m,'{}'::jsonb),v_hard);

    if v_refined->>'status'='conflict' then
      v_status:='conflict'; v_conflicts:=v_conflicts+1;
    elsif v_base->>'selected_grammar_pos' is null and v_refined->>'selected_grammar_pos' is not null then
      v_status:='resolved_by_structure'; v_resolved_by_structure:=v_resolved_by_structure+1;
    elsif v_refined->>'selected_grammar_pos' is not null then
      v_status:='unchanged_resolved';
    elsif jsonb_array_length(v_soft)>0 then
      v_status:='ambiguous_with_structural_support'; v_supported_ambiguous:=v_supported_ambiguous+1;
    elsif v_refined->>'status'='ambiguous' then
      v_status:='ambiguous_no_structural_resolution';
    elsif v_refined->>'status'='no_pos_candidate' then
      v_status:='no_pos_candidate';
    else
      v_status:=coalesce(v_refined->>'status','unsupported');
    end if;

    v_refined_array:=v_refined_array||jsonb_build_array(v_refined);
    v_out:=v_out||jsonb_build_array(jsonb_build_object(
      'token_index',v_idx,'surface',v_token->>'surface','refinement_status',v_status,
      'base_local_pos',coalesce(v_base,'{}'::jsonb),'structural_hard_evidence',v_hard,
      'structural_soft_evidence',v_soft,'refined_local_pos',v_refined
    ));
  end loop;

  return jsonb_build_object(
    'version','structural-pos-refinement-v1','status','ready','refined_local_pos',v_refined_array,
    'token_resolutions',v_out,'evidence_events',coalesce(v_evidence_layer->'events','[]'::jsonb),
    'summary',jsonb_build_object('token_count',jsonb_array_length(v_tokens),'resolved_by_structure',v_resolved_by_structure,'ambiguous_with_structural_support',v_supported_ambiguous,'conflicts',v_conflicts)
  );
end;
$function$
