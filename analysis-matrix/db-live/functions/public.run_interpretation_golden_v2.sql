-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_interpretation_golden_v2(p_release_code text DEFAULT 'runtime-structural-v1.14'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_batch uuid:=gen_random_uuid(); t record;
  v_doc jsonb; v_parent jsonb; v_layer jsonb; v_actual jsonb; v_fact jsonb; v_analysis jsonb; v_pass boolean; v_count int:=0;
  v_kind text; v_family text; v_candidate text; v_block_family text;
begin
  select id,status into v_release_id,v_status from public.grammar_runtime_releases where code=p_release_code for update;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
  if v_status not in ('build','golden') then raise exception 'Interpretation Golden accepts build/golden, got %',v_status; end if;
  for t in select * from public.grammar_golden_tests where code like 'gt.interpretation_v2.%' and status<>'disabled' order by code loop
    v_count:=v_count+1; v_kind:=t.input_fixture->>'kind'; v_family:=t.input_fixture->>'family'; v_candidate:=t.input_fixture->>'candidate_code';
    v_doc:=public.analyze_text_structural_shadow_v14(t.sentence,p_release_code);
    v_layer:=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,interpretation_v2}','{}'::jsonb); v_actual:='{}'::jsonb;
    if v_kind='family' then
      select x into v_actual from jsonb_array_elements(coalesce(v_layer->'interpretations','[]'::jsonb)) x where x->>'family'=v_family order by x->>'id' limit 1;
    elsif v_kind='family_count' then
      v_actual:=jsonb_build_object('count',(select count(*) from jsonb_array_elements(coalesce(v_layer->'interpretations','[]'::jsonb)) x where x->>'family'=v_family));
    elsif v_kind='resolved_count' then
      v_actual:=jsonb_build_object('count',jsonb_array_length(coalesce(v_layer->'interpretations','[]'::jsonb)));
    elsif v_kind='summary' then v_actual:=coalesce(v_layer->'summary','{}'::jsonb);
    elsif v_kind='hypothesis' then select x into v_actual from jsonb_array_elements(coalesce(v_layer->'interpretation_hypotheses','[]'::jsonb)) x limit 1;
    elsif v_kind='hypothesis_blocker' then
      v_block_family:=t.input_fixture->>'family';
      select jsonb_build_object('has_blocker',exists(select 1 from jsonb_array_elements(coalesce(x->'blocked_events','[]'::jsonb)) b where b->>'family'=v_block_family)) into v_actual from jsonb_array_elements(coalesce(v_layer->'interpretation_hypotheses','[]'::jsonb)) x limit 1;
    elsif v_kind='blocked' then select x into v_actual from jsonb_array_elements(coalesce(v_layer->'blocked_interpretations','[]'::jsonb)) x limit 1;
    elsif v_kind='provenance' then
      select jsonb_build_object('has_source',exists(select 1 from jsonb_array_elements(coalesce(x->'provenance','[]'::jsonb)) p where p->>'candidate_code'=v_candidate)) into v_actual from jsonb_array_elements(coalesce(v_layer->'interpretations','[]'::jsonb)) x where x->>'family'=v_family limit 1;
    elsif v_kind='document' then
      v_actual:=jsonb_build_object(
        'sentence1',jsonb_build_object('validation_gate',v_doc#>>'{document_graph,sentences,0,analysis,language_graph,interpretation_v2,summary,validation_gate}','resolved',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,interpretation_v2,interpretations}','[]'::jsonb)),'hypotheses',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,interpretation_v2,interpretation_hypotheses}','[]'::jsonb))),
        'sentence2',jsonb_build_object('validation_gate',v_doc#>>'{document_graph,sentences,1,analysis,language_graph,interpretation_v2,summary,validation_gate}','resolved',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,1,analysis,language_graph,interpretation_v2,interpretations}','[]'::jsonb)),'hypotheses',jsonb_array_length(coalesce(v_doc#>'{document_graph,sentences,1,analysis,language_graph,interpretation_v2,interpretation_hypotheses}','[]'::jsonb)))
      );
    elsif v_kind='validation_parity' then
      v_parent:=public.analyze_text_structural_shadow_v13(t.sentence,'runtime-structural-v1.13');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent#>'{document_graph,sentences,0,analysis,language_graph,grammar_validation_v2}','{}'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,grammar_validation_v2}','{}'::jsonb));
    elsif v_kind='dependency_parity' then
      v_parent:=public.analyze_text_structural_shadow_v13(t.sentence,'runtime-structural-v1.13');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent#>'{document_graph,sentences,0,analysis,language_graph,dependency_build_v2}','{}'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,dependency_build_v2}','{}'::jsonb));
    elsif v_kind='legacy_interpretation_parity' then
      v_parent:=public.analyze_text_structural_shadow_v13(t.sentence,'runtime-structural-v1.13');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent#>'{document_graph,sentences,0,analysis,language_graph,interpretations}','[]'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,interpretations}','[]'::jsonb));
    elsif v_kind='synthetic_invalid_gate' then
      v_analysis:=public.analyze_text_structural_shadow_v13(t.sentence,p_release_code)#>'{document_graph,sentences,0,analysis}';
      v_analysis:=jsonb_set(v_analysis,'{language_graph,grammar_validation_v2,summary,overall_status}','"invalid"'::jsonb,true);
      v_fact:=public.resolve_interpretation_v2(v_analysis,p_release_code);
      v_actual:=jsonb_build_object('status',v_fact->>'status','gate_reason',v_fact->>'gate_reason','resolved_count',jsonb_array_length(coalesce(v_fact->'interpretations','[]'::jsonb)));
    end if;
    v_pass:=coalesce(v_actual,'{}'::jsonb) @> coalesce(t.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(t.id,v_release_id,'interpretation-golden-v2','grammar-structural-shadow-v14',v_pass,t.input_fixture,coalesce(v_actual,'{}'::jsonb),case when v_pass then '{}'::jsonb else jsonb_build_object('expected',t.expected_language_graph,'actual',v_actual) end,0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','interpretation-golden-v2'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=t.id;
  end loop;
  if v_count<>33 then raise exception 'Interpretation V2 Golden expected 33 tests, got %',v_count; end if;
  return v_batch;
end;
$function$
