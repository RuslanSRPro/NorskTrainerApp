-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_structural_tokenizer_integration_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.2'::text)
 RETURNS TABLE(run_batch_id uuid, tokenizer_component_passed integer, integration_tests integer, integration_passed integer, integration_failed integer, structural_tests integer, structural_passed integer, dependency_tests integer, dependency_passed integer, release_status text, active_nrg_rules integer)
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_parent_status text; v_batch uuid:=gen_random_uuid();
  v_test record; v_actual jsonb; v_ok boolean; v_started timestamptz;
  v_component integer:=0; v_int_tests integer:=0; v_int_pass integer:=0; v_int_fail integer:=0;
  v_struct_tests integer:=0; v_struct_pass integer:=0; v_dep_tests integer:=0; v_dep_pass integer:=0; v_active integer:=0;
  v_source_surfaces jsonb; v_source_types jsonb; v_struct_surfaces jsonb; v_struct_types jsonb; v_source_indices jsonb;
  v_slices_ok boolean; v_source_idx_ok boolean; v_struct_idx_ok boolean; v_mapping_ok boolean; v_terminal_count integer;
begin
  select r.id,r.status into v_release_id,v_status from public.grammar_runtime_releases r where r.code=p_release_code for update;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
  if v_status not in ('build','golden') then raise exception 'Tokenizer integration golden accepts build/golden, got %',v_status; end if;
  select r.status into v_parent_status from public.grammar_runtime_releases r where r.code='runtime-structural-v1.1';
  if v_parent_status<>'shadow' then raise exception 'Parent runtime-structural-v1.1 must remain shadow; got %',v_parent_status; end if;

  select count(*) filter(where g.passed)::integer into v_component
  from public.grammar_golden_test_runs g
  where g.run_batch_id=(select g2.run_batch_id from public.grammar_golden_test_runs g2 where g2.evaluator_version='tokenizer-golden-v2-number-v1' group by g2.run_batch_id order by max(g2.created_at) desc limit 1)
    and g.evaluator_version='tokenizer-golden-v2-number-v1';

  for v_test in select * from public.grammar_golden_tests gt where gt.code like 'gt.structural_tokenizer_v2.%' and gt.test_layer='pipeline_integration' order by gt.code loop
    v_int_tests:=v_int_tests+1; v_started:=clock_timestamp(); v_actual:=public.analyze_text_structural_shadow_v2(v_test.sentence,p_release_code);
    select coalesce(jsonb_agg(to_jsonb(e.x->>'surface') order by e.ord),'[]'::jsonb),coalesce(jsonb_agg(to_jsonb(e.x->>'token_type') order by e.ord),'[]'::jsonb),
           coalesce(bool_and(substr(v_test.sentence,(e.x->>'start_char')::int+1,(e.x->>'end_char')::int-(e.x->>'start_char')::int)=e.x->>'surface'),true),
           coalesce(min((e.x->>'token_index')::int)=1 and max((e.x->>'token_index')::int)=count(*) and count(distinct (e.x->>'token_index')::int)=count(*),true),
           count(*) filter(where coalesce((e.x->>'is_sentence_terminal_candidate')::boolean,false))::int
    into v_source_surfaces,v_source_types,v_slices_ok,v_source_idx_ok,v_terminal_count
    from jsonb_array_elements(coalesce(v_actual->'source_tokens','[]'::jsonb)) with ordinality e(x,ord);

    select coalesce(jsonb_agg(to_jsonb(e.x->>'surface') order by e.ord),'[]'::jsonb),coalesce(jsonb_agg(to_jsonb(e.x->>'token_type') order by e.ord),'[]'::jsonb),
           coalesce(jsonb_agg(to_jsonb((e.x->>'source_token_index')::int) order by e.ord),'[]'::jsonb),
           coalesce(min((e.x->>'token_index')::int)=1 and max((e.x->>'token_index')::int)=count(*) and count(distinct (e.x->>'token_index')::int)=count(*),true)
    into v_struct_surfaces,v_struct_types,v_source_indices,v_struct_idx_ok
    from jsonb_array_elements(coalesce(v_actual->'structural_token_map','[]'::jsonb)) with ordinality e(x,ord);

    select not exists(select 1 from jsonb_array_elements(coalesce(v_actual->'structural_token_map','[]'::jsonb)) a
      left join jsonb_array_elements(coalesce(v_actual->'source_tokens','[]'::jsonb)) s on (s->>'token_index')::int=(a->>'source_token_index')::int
      where s is null or s->>'surface'<>a->>'surface' or s->>'token_type'<>a->>'token_type') into v_mapping_ok;

    v_ok:=v_source_surfaces=coalesce(v_test.input_fixture->'source_surfaces','[]'::jsonb)
      and v_source_types=coalesce(v_test.input_fixture->'source_types','[]'::jsonb)
      and v_struct_surfaces=coalesce(v_test.input_fixture->'structural_surfaces','[]'::jsonb)
      and v_struct_types=coalesce(v_test.input_fixture->'structural_types','[]'::jsonb)
      and v_source_indices=coalesce(v_test.input_fixture->'source_indices','[]'::jsonb)
      and v_slices_ok and v_source_idx_ok and v_struct_idx_ok and v_mapping_ok
      and coalesce(v_actual->'language_graph','{}'::jsonb) @> v_test.expected_language_graph
      and coalesce(v_actual->'diagnostics','[]'::jsonb)=v_test.expected_diagnostics
      and v_actual->>'engine_version'='grammar-structural-shadow-v2'
      and (not (v_test.input_fixture ? 'terminal_candidate_count') or v_terminal_count=(v_test.input_fixture->>'terminal_candidate_count')::int);

    if v_ok then v_int_pass:=v_int_pass+1; else v_int_fail:=v_int_fail+1; end if;
    insert into public.grammar_golden_test_runs(golden_test_id,runtime_release_id,grammar_rule_id,evaluator_version,engine_version,passed,input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id)
    values(v_test.id,v_release_id,null,'structural-tokenizer-integration-golden-v1','grammar-structural-shadow-v2',v_ok,
      jsonb_build_object('raw_text',v_test.sentence,'release_code',p_release_code,'tokenizer_contract','tokenization-contract-v2','adapter','structural-tokenizer-adapter-v1'),v_actual,
      case when v_ok then '{}'::jsonb else jsonb_build_object('expected_source_surfaces',v_test.input_fixture->'source_surfaces','actual_source_surfaces',v_source_surfaces,'expected_source_types',v_test.input_fixture->'source_types','actual_source_types',v_source_types,'expected_structural_surfaces',v_test.input_fixture->'structural_surfaces','actual_structural_surfaces',v_struct_surfaces,'expected_structural_types',v_test.input_fixture->'structural_types','actual_structural_types',v_struct_types,'expected_source_indices',v_test.input_fixture->'source_indices','actual_source_indices',v_source_indices,'slices_ok',v_slices_ok,'source_indices_contiguous',v_source_idx_ok,'structural_indices_contiguous',v_struct_idx_ok,'mapping_ok',v_mapping_ok) end,
      greatest(0,round(extract(epoch from (clock_timestamp()-v_started))*1000)::int),v_started,clock_timestamp(),v_batch);
    update public.grammar_golden_tests gt set status=case when v_ok then 'passed' else 'failed' end,last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_ok,'evaluator_version','structural-tokenizer-integration-golden-v1'),last_run_at=clock_timestamp(),updated_at=clock_timestamp() where gt.id=v_test.id;
  end loop;
  if v_int_tests<>7 then raise exception 'Expected 7 tokenizer integration tests, got %',v_int_tests; end if;

  for v_test in select * from public.grammar_golden_tests gt where gt.code like 'gt.structural_v1.%' and gt.test_layer='pipeline_integration' order by gt.code loop
    v_struct_tests:=v_struct_tests+1; v_actual:=public.analyze_text_structural_shadow_v2(v_test.sentence,p_release_code);
    if coalesce(v_actual->'language_graph','{}'::jsonb) @> v_test.expected_language_graph and coalesce(v_actual->'diagnostics','[]'::jsonb)=v_test.expected_diagnostics then v_struct_pass:=v_struct_pass+1; end if;
  end loop;
  for v_test in select * from public.grammar_golden_tests gt where gt.code like 'gt.structural_dependency_v1.%' and gt.test_layer='pipeline_integration' and gt.target_phase='dependency_build' order by gt.code loop
    v_dep_tests:=v_dep_tests+1; v_actual:=public.analyze_text_structural_shadow_v2(v_test.sentence,p_release_code);
    v_ok:=coalesce(v_actual->'language_graph','{}'::jsonb) @> v_test.expected_language_graph and coalesce(v_actual->'diagnostics','[]'::jsonb)=v_test.expected_diagnostics and (v_test.expected_rule_matches='[]'::jsonb or coalesce(v_actual->'rule_matches','[]'::jsonb) @> v_test.expected_rule_matches);
    if v_ok then v_dep_pass:=v_dep_pass+1; end if;
  end loop;
  select count(*)::int into v_active from public.grammar_rules gr where gr.code like 'nrg_rt_v1.%' and gr.is_active;

  if v_component=15 and v_int_pass=7 and v_int_fail=0 and v_struct_tests=12 and v_struct_pass=12 and v_dep_tests=7 and v_dep_pass=7 and v_active=0 then
    update public.grammar_runtime_releases r set status='golden',golden_passed_at=clock_timestamp(),metadata=coalesce(r.metadata,'{}'::jsonb)||jsonb_build_object('tokenizer_component_version','tokenizer-golden-v2-number-v1','tokenizer_component_passed',15,'tokenizer_integration_version','structural-tokenizer-integration-golden-v1','tokenizer_integration_batch_id',v_batch,'tokenizer_integration_tests',7,'tokenizer_integration_passed',7,'structural_regression_tests',12,'structural_regression_passed',12,'dependency_regression_tests',7,'dependency_regression_passed',7) where r.id=v_release_id;
  else
    update public.grammar_runtime_releases r set status='failed',golden_passed_at=null,metadata=coalesce(r.metadata,'{}'::jsonb)||jsonb_build_object('tokenizer_component_passed',v_component,'tokenizer_integration_tests',v_int_tests,'tokenizer_integration_passed',v_int_pass,'tokenizer_integration_failed',v_int_fail,'structural_regression_tests',v_struct_tests,'structural_regression_passed',v_struct_pass,'dependency_regression_tests',v_dep_tests,'dependency_regression_passed',v_dep_pass) where r.id=v_release_id;
  end if;
  return query select v_batch,v_component,v_int_tests,v_int_pass,v_int_fail,v_struct_tests,v_struct_pass,v_dep_tests,v_dep_pass,(select r.status from public.grammar_runtime_releases r where r.id=v_release_id),v_active;
end;
$function$
