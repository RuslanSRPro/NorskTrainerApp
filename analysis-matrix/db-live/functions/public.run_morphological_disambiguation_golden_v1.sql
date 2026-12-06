-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_morphological_disambiguation_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.4'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_batch uuid:=gen_random_uuid(); v_test record; v_actual jsonb; v_target jsonb; v_pass boolean;
begin
  select id into v_release_id from public.grammar_runtime_releases where code=p_release_code;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;

  for v_test in
    select * from public.grammar_golden_tests
    where code like 'gt.morph_v1.%' and status<>'disabled'
    order by code
  loop
    if v_test.input_fixture->>'kind'='resolver' then
      v_actual:=public.resolve_morph_readings_v1(v_test.input_fixture->'readings',v_test.input_fixture->'evidence');
    else
      select m into v_target
      from jsonb_array_elements(
        coalesce(public.analyze_text_structural_shadow_v4(v_test.sentence,p_release_code)#>'{document_graph,sentences,0,analysis,language_graph,morphology_v1}','[]'::jsonb)
      ) m
      where m->>'surface'=v_test.input_fixture->>'surface'
      order by (m->>'token_index')::integer
      limit 1;
      v_actual:=coalesce(v_target,'{}'::jsonb);
    end if;

    v_pass:=v_actual @> coalesce(v_test.expected_language_graph,'{}'::jsonb);
    insert into public.grammar_golden_test_runs(
      golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,started_at,finished_at,run_batch_id
    ) values(
      v_test.id,v_release_id,'morphological-disambiguation-golden-v1','grammar-structural-shadow-v4',v_pass,
      v_test.input_fixture,v_actual,
      case when v_pass then '{}'::jsonb else jsonb_build_object('expected',v_test.expected_language_graph,'actual',v_actual) end,
      clock_timestamp(),clock_timestamp(),v_batch
    );
  end loop;
  return v_batch;
end;
$function$
