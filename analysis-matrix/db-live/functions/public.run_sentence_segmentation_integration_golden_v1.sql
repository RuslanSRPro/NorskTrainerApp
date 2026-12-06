-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_sentence_segmentation_integration_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.3'::text)
 RETURNS TABLE(run_batch_id uuid, tests integer, passed integer, failed integer)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 v_batch uuid:=gen_random_uuid(); v_test record; v_actual jsonb; v_pass boolean;
 v_tests integer:=0; v_passed integer:=0; v_failed integer:=0; v_release_id uuid; v_started timestamptz;
begin
 select id into v_release_id from public.grammar_runtime_releases where code=p_release_code;
 if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
 for v_test in
   select * from public.grammar_golden_tests g
   where g.code like 'gt.sentence_segmentation_integration_v1.%'
     and g.test_layer='pipeline_integration'
   order by g.code
 loop
   v_tests:=v_tests+1; v_started:=clock_timestamp();
   v_actual:=public.analyze_text_structural_shadow_v3(v_test.sentence,p_release_code);
   v_pass:=v_actual @> v_test.expected_language_graph;
   if v_pass then v_passed:=v_passed+1; else v_failed:=v_failed+1; end if;
   insert into public.grammar_golden_test_runs(
    golden_test_id,runtime_release_id,grammar_rule_id,evaluator_version,engine_version,passed,
    input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
   values(v_test.id,v_release_id,null,'sentence-segmentation-integration-golden-v1','grammar-structural-shadow-v3',v_pass,
    jsonb_build_object('raw_text',v_test.sentence,'release_code',p_release_code),v_actual,
    case when v_pass then '{}'::jsonb else jsonb_build_object('expected',v_test.expected_language_graph,'actual',v_actual) end,
    greatest(0,round(extract(epoch from(clock_timestamp()-v_started))*1000)::integer),v_started,clock_timestamp(),v_batch);
   update public.grammar_golden_tests set status=case when v_pass then 'passed' else 'failed' end,
    last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass),last_run_at=clock_timestamp(),updated_at=clock_timestamp()
   where id=v_test.id;
 end loop;
 if v_tests<>6 then raise exception 'Sentence Segmentation Integration V1 expected 6 tests, got %',v_tests; end if;
 return query select v_batch,v_tests,v_passed,v_failed;
end;
$function$
