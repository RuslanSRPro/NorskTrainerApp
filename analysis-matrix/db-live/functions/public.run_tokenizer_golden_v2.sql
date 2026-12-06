-- live definition (pg_get_functiondef), overloads: 1

-- args: 
CREATE OR REPLACE FUNCTION public.run_tokenizer_golden_v2()
 RETURNS TABLE(run_batch_id uuid, tests integer, passed integer, failed integer, contract_version text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_batch uuid := gen_random_uuid();
  v_test record;
  v_actual_tokens jsonb;
  v_actual_result jsonb;
  v_pass boolean;
  v_exact_slices boolean;
  v_indices_ok boolean;
  v_normalization_ok boolean;
  v_tests integer := 0;
  v_passed integer := 0;
  v_failed integer := 0;
  v_started timestamptz;
begin
  for v_test in
    select * from public.grammar_golden_tests
    where code like 'gt.tokenization_v2.%'
      and test_layer='runtime_component'
    order by code
  loop
    v_tests := v_tests + 1;
    v_started := clock_timestamp();

    select coalesce(jsonb_agg(jsonb_build_object(
      'token_index',t.token_index,'token_type',t.token_type,'surface',t.surface,
      'normalized_token',t.normalized_token,'start_char',t.start_char,'end_char',t.end_char,
      'is_sentence_terminal_candidate',t.is_sentence_terminal_candidate
    ) order by t.token_index),'[]'::jsonb)
    into v_actual_tokens
    from public.tokenize_text_v2(v_test.sentence) t;

    select coalesce(bool_and(pg_catalog.substr(v_test.sentence,t.start_char+1,t.end_char-t.start_char)=t.surface),true)
    into v_exact_slices
    from public.tokenize_text_v2(v_test.sentence) t;

    select coalesce(min(t.token_index)=1 and max(t.token_index)=count(*) and count(distinct t.token_index)=count(*),true)
    into v_indices_ok
    from public.tokenize_text_v2(v_test.sentence) t;

    select coalesce(bool_and(case
      when t.token_type='word' then t.normalized_token=pg_catalog.lower(t.surface) and t.normalized_token is not null
      when t.token_type='number' then t.normalized_token=t.surface and t.normalized_token is not null
      else t.normalized_token is null
    end),true)
    into v_normalization_ok
    from public.tokenize_text_v2(v_test.sentence) t;

    v_pass := v_actual_tokens=v_test.expected_tokens and v_exact_slices and v_indices_ok and v_normalization_ok;
    v_actual_result := jsonb_build_object('contract',public.tokenizer_contract_v2(),'tokens',v_actual_tokens,'invariants',jsonb_build_object('exact_source_slices',v_exact_slices,'contiguous_indices',v_indices_ok,'normalization_contract',v_normalization_ok));

    if v_pass then v_passed:=v_passed+1; else v_failed:=v_failed+1; end if;

    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,grammar_rule_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(v_test.id,null,null,'tokenizer-golden-v2-number-v1','tokenizer-v2-pre-number-boundary',v_pass,
      jsonb_build_object('raw_text',v_test.sentence,'contract','tokenization-contract-v2','boundary_revision','number-v1'),
      v_actual_result,
      case when v_pass then '{}'::jsonb else jsonb_build_object('expected_tokens',v_test.expected_tokens,'actual_tokens',v_actual_tokens,'invariants',v_actual_result->'invariants') end,
      greatest(0,round(extract(epoch from (clock_timestamp()-v_started))*1000)::integer),v_started,clock_timestamp(),v_batch);

    update public.grammar_golden_tests
    set status=case when v_pass then 'passed' else 'failed' end,
        last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','tokenizer-golden-v2-number-v1','contract_version','tokenization-contract-v2','boundary_revision','number-v1'),
        last_run_at=clock_timestamp(),updated_at=clock_timestamp()
    where id=v_test.id;
  end loop;

  if v_tests<>15 then raise exception 'Tokenizer Golden V2 Number boundary expected 15 tests, got %',v_tests; end if;
  return query select v_batch,v_tests,v_passed,v_failed,'tokenization-contract-v2'::text;
end;
$function$
