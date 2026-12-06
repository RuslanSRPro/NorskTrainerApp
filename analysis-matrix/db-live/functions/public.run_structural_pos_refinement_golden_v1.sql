-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_structural_pos_refinement_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.7'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_batch uuid:=gen_random_uuid(); t record; v_doc jsonb; v_actual jsonb; v_pass boolean; v_count integer:=0; v_s1 jsonb; v_s2 jsonb;
begin
  select id,status into v_release_id,v_status from public.grammar_runtime_releases where code=p_release_code for update;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
  if v_status not in ('build','golden') then raise exception 'Structural POS Golden accepts build/golden, got %',v_status; end if;
  for t in select * from public.grammar_golden_tests where code like 'gt.structural_pos_v1.%' and status<>'disabled' order by code loop
    v_count:=v_count+1; v_doc:=public.analyze_text_structural_shadow_v7(t.sentence,p_release_code);
    if t.input_fixture->>'kind'='token' then
      select x into v_actual from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,structural_pos_v1,token_resolutions}','[]'::jsonb)) x where x->>'surface'=t.input_fixture->>'surface' order by (x->>'token_index')::integer limit 1;
    elsif t.input_fixture->>'kind'='event' then
      select x into v_actual from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,structural_pos_v1,evidence_events}','[]'::jsonb)) x where x->>'reason_code'=t.input_fixture->>'reason_code' limit 1;
    else
      select x into v_s1 from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,structural_pos_v1,token_resolutions}','[]'::jsonb)) x where x->>'surface'='ringe' limit 1;
      select x into v_s2 from jsonb_array_elements(coalesce(v_doc#>'{document_graph,sentences,1,analysis,language_graph,structural_pos_v1,token_resolutions}','[]'::jsonb)) x where x->>'surface'='sky' limit 1;
      v_actual:=jsonb_build_object('sentence1',jsonb_build_object('surface',v_s1->>'surface','refinement_status',v_s1->>'refinement_status','selected_grammar_pos',v_s1#>>'{refined_local_pos,selected_grammar_pos}'),'sentence2',jsonb_build_object('surface',v_s2->>'surface','refinement_status',v_s2->>'refinement_status','selected_grammar_pos',v_s2#>'{refined_local_pos,selected_grammar_pos}'));
    end if;
    v_pass:=coalesce(v_actual,'{}'::jsonb) @> coalesce(t.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(t.id,v_release_id,'structural-pos-refinement-golden-v1','grammar-structural-shadow-v7',v_pass,t.input_fixture,coalesce(v_actual,'{}'::jsonb),case when v_pass then '{}'::jsonb else jsonb_build_object('expected',t.expected_language_graph,'actual',v_actual) end,0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','structural-pos-refinement-golden-v1'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=t.id;
  end loop;
  if v_count<>18 then raise exception 'Structural POS Golden expected 18 tests, got %',v_count; end if;
  return v_batch;
end;
$function$
