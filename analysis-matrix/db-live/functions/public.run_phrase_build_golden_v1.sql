-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_phrase_build_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.6'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_batch uuid:=gen_random_uuid(); v_test record; v_actual jsonb; v_layer jsonb; v_pass boolean; v_count integer:=0;
begin
  select id into v_release_id from public.grammar_runtime_releases where code=p_release_code;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;

  for v_test in select * from public.grammar_golden_tests where code like 'gt.phrase_build_v1.%' and status<>'disabled' order by code loop
    v_count:=v_count+1;
    if v_test.input_fixture->>'kind'='layer' then
      v_layer:=public.build_phrase_layer_v1(v_test.input_fixture->'analysis',p_release_code);
    else
      v_actual:=public.analyze_text_structural_shadow_v6(v_test.sentence,p_release_code);
      v_layer:=coalesce(v_actual#>'{document_graph,sentences,0,analysis,language_graph,phrase_build_v1}','{}'::jsonb);
    end if;
    v_pass:=v_layer @> coalesce(v_test.expected_language_graph,'{}'::jsonb);

    if v_pass and v_test.input_fixture ? 'forbid_resolved_surface' then
      if exists(select 1 from jsonb_array_elements(coalesce(v_layer->'resolved_phrases','[]'::jsonb)) p where p->>'head_surface'=v_test.input_fixture->>'forbid_resolved_surface') then v_pass:=false; end if;
    end if;
    if v_pass and v_test.input_fixture ? 'forbid_resolved' then
      if exists(select 1 from jsonb_array_elements(coalesce(v_layer->'resolved_phrases','[]'::jsonb)) p
        where (not (v_test.input_fixture->'forbid_resolved' ? 'type') or p->>'type'=v_test.input_fixture#>>'{forbid_resolved,type}')
          and (not (v_test.input_fixture->'forbid_resolved' ? 'head_surface') or p->>'head_surface'=v_test.input_fixture#>>'{forbid_resolved,head_surface}')) then v_pass:=false; end if;
    end if;

    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(v_test.id,v_release_id,'phrase-build-golden-v1','grammar-structural-shadow-v6',v_pass,v_test.input_fixture,v_layer,
      case when v_pass then '{}'::jsonb else jsonb_build_object('expected',v_test.expected_language_graph,'actual',v_layer,'fixture',v_test.input_fixture) end,
      0,clock_timestamp(),clock_timestamp(),v_batch);
    update public.grammar_golden_tests set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version','phrase-build-golden-v1'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where id=v_test.id;
  end loop;
  if v_count<>18 then raise exception 'Phrase Build Golden expected 18 tests, found %',v_count; end if;
  return v_batch;
end;
$function$
