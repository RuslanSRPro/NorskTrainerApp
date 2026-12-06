-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_local_pos_disambiguation_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.5'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid;
  v_batch uuid := gen_random_uuid();
  v_test record;
  v_actual jsonb;
  v_target jsonb;
  v_pass boolean;
  v_count integer := 0;
begin
  select id into v_release_id from public.grammar_runtime_releases where code=p_release_code;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;

  for v_test in
    select * from public.grammar_golden_tests
    where code like 'gt.local_pos_v1.%' and status<>'disabled'
    order by code
  loop
    v_count := v_count + 1;
    if v_test.input_fixture->>'kind'='resolver' then
      v_actual := public.resolve_local_pos_token_v1(
        v_test.input_fixture->'token',
        coalesce(v_test.input_fixture->'morph','{}'::jsonb),
        coalesce(v_test.input_fixture->'evidence','[]'::jsonb)
      );
    else
      select p into v_target
      from jsonb_array_elements(
        coalesce(public.analyze_text_structural_shadow_v5(v_test.sentence,p_release_code)#>'{document_graph,sentences,0,analysis,language_graph,local_pos_v1}','[]'::jsonb)
      ) p
      where p->>'surface'=v_test.input_fixture->>'surface'
      order by (p->>'token_index')::integer
      limit 1;
      v_actual := coalesce(v_target,'{}'::jsonb);
    end if;

    v_pass := v_actual @> coalesce(v_test.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(
      golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id
    ) values(
      v_test.id,v_release_id,'local-pos-disambiguation-golden-v1','grammar-structural-shadow-v5',v_pass,
      v_test.input_fixture,v_actual,
      case when v_pass then '{}'::jsonb else jsonb_build_object('expected',v_test.expected_language_graph,'actual',v_actual) end,
      0,clock_timestamp(),clock_timestamp(),v_batch
    );
    update public.grammar_golden_tests
    set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','local-pos-disambiguation-golden-v1'),
        last_run_at=clock_timestamp(),updated_at=clock_timestamp()
    where id=v_test.id;
  end loop;

  if v_count<>21 then raise exception 'Local POS Golden expected exactly 21 tests, found %',v_count; end if;
  return v_batch;
end;
$function$
