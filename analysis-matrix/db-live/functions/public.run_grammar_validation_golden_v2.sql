-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_grammar_validation_golden_v2(p_release_code text DEFAULT 'runtime-structural-v1.13'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_batch uuid:=gen_random_uuid(); t record;
  v_doc jsonb; v_parent_doc jsonb; v_analysis jsonb; v_mut jsonb; v_layer jsonb; v_actual jsonb; v_pass boolean; v_count int:=0;
  v_kind text; v_family text; v_rel text; v_arr jsonb; v_diag text;
begin
  select id,status into v_release_id,v_status from public.grammar_runtime_releases where code=p_release_code for update;
  if v_release_id is null then raise exception 'Release not found'; end if;
  if v_status not in ('build','golden') then raise exception 'Grammar Validation V2 Golden accepts build/golden, got %',v_status; end if;
  for t in select * from public.grammar_golden_tests where code like 'gt.grammar_validation_v2.%' and status<>'disabled' order by code loop
    v_count:=v_count+1; v_kind:=t.input_fixture->>'kind'; v_family:=t.input_fixture->>'family'; v_rel:=t.input_fixture->>'relation';
    v_doc:=public.analyze_text_structural_shadow_v13(coalesce(t.input_fixture->>'source_sentence',t.sentence),p_release_code);
    v_analysis:=coalesce(v_doc#>'{document_graph,sentences,0,analysis}','{}'::jsonb);
    v_layer:=coalesce(v_analysis#>'{language_graph,grammar_validation_v2}','{}'::jsonb);

    if v_kind='summary' then v_actual:=coalesce(v_layer->'summary','{}'::jsonb);
    elsif v_kind='event' then select x into v_actual from jsonb_array_elements(coalesce(v_layer->'validation_events','[]'::jsonb)) x where x->>'family'=v_family limit 1;
    elsif v_kind='diagnostic_count' then v_actual:=jsonb_build_object('count',jsonb_array_length(coalesce(v_layer->'diagnostics','[]'::jsonb)));
    elsif v_kind='word_order_status' then v_actual:=jsonb_build_object('status',v_layer->>'word_order_v2_status');
    elsif v_kind='synthetic_remove_relation' then
      select coalesce(jsonb_agg(x),'[]'::jsonb) into v_arr from jsonb_array_elements(coalesce(v_analysis#>'{language_graph,dependency_build_v2,dependencies}','[]'::jsonb)) x where x->>'relation'<>v_rel;
      v_mut:=jsonb_set(v_analysis,'{language_graph,dependency_build_v2,dependencies}',v_arr,true);
      v_actual:=public.resolve_grammar_validation_v2(v_mut,p_release_code)->'summary';
    elsif v_kind='synthetic_dangling_token' then
      select coalesce(jsonb_agg(case when rn=1 then jsonb_set(x,'{source_token_index}','999'::jsonb,true) else x end),'[]'::jsonb) into v_arr
      from (select x,row_number() over() rn from jsonb_array_elements(coalesce(v_analysis#>'{language_graph,dependency_build_v2,dependencies}','[]'::jsonb)) x) q;
      v_mut:=jsonb_set(v_analysis,'{language_graph,dependency_build_v2,dependencies}',v_arr,true);
      v_layer:=public.resolve_grammar_validation_v2(v_mut,p_release_code);
      select d->>'code' into v_diag from jsonb_array_elements(coalesce(v_layer->'diagnostics','[]'::jsonb)) d where d->>'code'='gv2_dangling_dependency_token' limit 1;
      v_actual:=coalesce(v_layer->'summary','{}'::jsonb)||jsonb_build_object('diagnostic_code',v_diag);
    elsif v_kind='dependency_parity' then
      v_parent_doc:=public.analyze_text_structural_shadow_v12(t.sentence,'runtime-structural-v1.12');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,dependency_build_v2}','{}'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,dependency_build_v2}','{}'::jsonb));
    elsif v_kind='clause_parity' then
      v_parent_doc:=public.analyze_text_structural_shadow_v12(t.sentence,'runtime-structural-v1.12');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,clause_build_v1}','{}'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,clause_build_v1}','{}'::jsonb));
    elsif v_kind='legacy_validation_parity' then
      v_parent_doc:=public.analyze_text_structural_shadow_v12(t.sentence,'runtime-structural-v1.12');
      v_actual:=jsonb_build_object('equal',coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,validations}','[]'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,validations}','[]'::jsonb) and coalesce(v_parent_doc#>'{document_graph,sentences,0,analysis,language_graph,diagnostics}','[]'::jsonb)=coalesce(v_doc#>'{document_graph,sentences,0,analysis,language_graph,diagnostics}','[]'::jsonb));
    elsif v_kind='document' then
      v_actual:=jsonb_build_object('sentence1',v_doc#>>'{document_graph,sentences,0,analysis,language_graph,grammar_validation_v2,summary,overall_status}','sentence2',v_doc#>>'{document_graph,sentences,1,analysis,language_graph,grammar_validation_v2,summary,overall_status}');
    else v_actual:='{}'::jsonb; end if;

    v_pass:=coalesce(v_actual,'{}'::jsonb) @> coalesce(t.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(t.id,v_release_id,'grammar-validation-golden-v2','grammar-structural-shadow-v13',v_pass,t.input_fixture,coalesce(v_actual,'{}'::jsonb),case when v_pass then '{}'::jsonb else jsonb_build_object('expected',t.expected_language_graph,'actual',v_actual) end,0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','grammar-validation-golden-v2'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=t.id;
  end loop;
  if v_count<>26 then raise exception 'Grammar Validation V2 Golden expected 26 tests, got %',v_count; end if;
  return v_batch;
end;
$function$
