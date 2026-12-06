-- live definition (pg_get_functiondef), overloads: 1

-- args: p_sentence jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.build_rule_execution_plane_v1(p_sentence jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare v_release_id uuid; r record; v_candidates jsonb:='[]'::jsonb; v_phrases jsonb:='[]'::jsonb; v_deps jsonb:='[]'::jsonb; v_x jsonb; v_candidate_ok boolean:=true; v_phrase_ok boolean:=true; v_dep_ok boolean:=true;
begin
 select id into v_release_id from public.grammar_runtime_releases where code=p_release_code; if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
 for r in select gr.id,gr.pattern_type from public.grammar_runtime_release_rules rr join public.grammar_rules gr on gr.id=rr.rule_id where rr.release_id=v_release_id and rr.is_enabled and gr.pattern_type in ('candidate_constraint','phrase_pattern','dependency_pattern') order by gr.code loop
  if r.pattern_type='candidate_constraint' then v_x:=public.execute_candidate_constraint_rule_v2(p_sentence,r.id); v_candidates:=v_candidates||jsonb_build_array(v_x); if not coalesce((v_x->>'actions_fully_supported')::boolean,false) then v_candidate_ok:=false; end if;
  elsif r.pattern_type='phrase_pattern' then v_x:=public.validate_phrase_rule_operator_v1(r.id); v_phrases:=v_phrases||jsonb_build_array(v_x); if not coalesce((v_x->>'valid')::boolean,false) then v_phrase_ok:=false; end if;
  elsif r.pattern_type='dependency_pattern' then v_x:=public.execute_dependency_pattern_rule_v2(p_sentence,r.id); v_deps:=v_deps||jsonb_build_array(v_x); if not coalesce((v_x->>'actions_fully_supported')::boolean,false) or coalesce((v_x->>'hardcoded_rule_code')::boolean,true) then v_dep_ok:=false; end if;
  end if;
 end loop;
 return jsonb_build_object('version','rule-execution-plane-v1','status','ready','release_code',p_release_code,'candidate_constraint_executions',v_candidates,'phrase_operator_validations',v_phrases,'dependency_pattern_executions',v_deps,'summary',jsonb_build_object('candidate_constraint_closed',v_candidate_ok,'phrase_operator_contract_closed',v_phrase_ok,'dependency_adapter_closed',v_dep_ok,'pilot_families_closed',v_candidate_ok and v_phrase_ok and v_dep_ok,'representative_20_rule_suite_ready',v_candidate_ok and v_phrase_ok and v_dep_ok,'bulk_activation_ready',false));
end;
$function$
