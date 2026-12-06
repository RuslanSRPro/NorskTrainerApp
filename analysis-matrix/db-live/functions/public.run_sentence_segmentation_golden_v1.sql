-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.run_sentence_segmentation_golden_v1()
 RETURNS TABLE(run_batch_id uuid, tests integer, passed integer, failed integer, contract_version text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_batch uuid := gen_random_uuid();
  v_test record;
  v_actual jsonb;
  v_pass boolean;
  v_tests integer:=0;
  v_passed integer:=0;
  v_failed integer:=0;
  v_started timestamptz;
begin
  for v_test in
    select * from public.grammar_golden_tests g
    where g.code like 'gt.sentence_segmentation_v1.%'
      and g.test_layer='runtime_component'
    order by g.code
  loop
    v_tests:=v_tests+1;
    v_started:=clock_timestamp();

    select jsonb_build_object('sentences',coalesce(jsonb_agg(jsonb_build_object(
      'sentence_index',s.sentence_index,
      'sentence_text',s.sentence_text,
      'start_char',s.start_char,
      'end_char',s.end_char,
      'start_source_token_index',s.start_source_token_index,
      'end_source_token_index',s.end_source_token_index,
      'boundary_type',s.boundary_type,
      'terminal_surface',s.terminal_surface,
      'terminal_source_token_indices',s.terminal_source_token_indices,
      'is_complete',s.is_complete
    ) order by s.sentence_index),'[]'::jsonb))
    into v_actual
    from public.segment_sentences_v1(v_test.sentence) s;

    v_pass := v_actual @> v_test.expected_language_graph;
    if v_pass then v_passed:=v_passed+1; else v_failed:=v_failed+1; end if;

    insert into public.grammar_golden_test_runs(
      golden_test_id,runtime_release_id,grammar_rule_id,evaluator_version,engine_version,passed,
      input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id
    ) values(
      v_test.id,null,null,'sentence-segmentation-golden-v1','sentence-segmentation-v1',v_pass,
      jsonb_build_object('raw_text',v_test.sentence,'contract','sentence-segmentation-v1'),
      v_actual,
      case when v_pass then '{}'::jsonb else jsonb_build_object('expected',v_test.expected_language_graph,'actual',v_actual) end,
      greatest(0,round(extract(epoch from(clock_timestamp()-v_started))*1000)::integer),
      v_started,clock_timestamp(),v_batch
    );

    update public.grammar_golden_tests
    set status=case when v_pass then 'passed' else 'failed' end,
        last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','sentence-segmentation-golden-v1'),
        last_run_at=clock_timestamp(),updated_at=clock_timestamp()
    where id=v_test.id;
  end loop;

  if v_tests<>10 then raise exception 'Sentence Segmentation V1 expected 10 tests, got %',v_tests; end if;
  return query select v_batch,v_tests,v_passed,v_failed,'sentence-segmentation-v1'::text;
end;
$function$
