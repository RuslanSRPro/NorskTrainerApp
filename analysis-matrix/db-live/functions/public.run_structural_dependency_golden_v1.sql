-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_structural_dependency_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.1'::text)
 RETURNS TABLE(run_batch_id uuid, dependency_tests integer, dependency_passed integer, dependency_failed integer, structural_regression_tests integer, structural_regression_passed integer, structural_regression_failed integer, release_status text, active_nrg_rules integer)
 LANGUAGE plpgsql
AS $function$
declare
  v_release_id uuid;
  v_release_status text;
  v_parent_status text;
  v_rule_id uuid;
  v_batch uuid := gen_random_uuid();
  v_test record;
  v_actual jsonb;
  v_actual_eval_graph jsonb;
  v_expected_eval_graph jsonb;
  v_pass boolean;
  v_started timestamptz;
  v_dep_tests integer := 0;
  v_dep_passed integer := 0;
  v_dep_failed integer := 0;
  v_reg_tests integer := 0;
  v_reg_passed integer := 0;
  v_reg_failed integer := 0;
  v_forbid_relation text;
  v_subject_of_count integer;
  v_active integer := 0;
  v_evaluator_version text := 'structural-dependency-golden-v1.1-surface-normalized';
begin
  select id,status into v_release_id,v_release_status
  from public.grammar_runtime_releases
  where code=p_release_code
  for update;

  if v_release_id is null then
    raise exception 'Dependency Golden release % not found',p_release_code;
  end if;
  if v_release_status not in ('build','golden') then
    raise exception 'Dependency Golden accepts build/golden child release, got %',v_release_status;
  end if;

  select status into v_parent_status
  from public.grammar_runtime_releases
  where code='runtime-structural-v1';
  if v_parent_status<>'shadow' then
    raise exception 'Parent runtime-structural-v1 must remain shadow; got %',v_parent_status;
  end if;

  select r.id into v_rule_id
  from public.grammar_runtime_release_rules rr
  join public.grammar_rules r on r.id=rr.rule_id
  where rr.release_id=v_release_id and rr.is_enabled
    and r.code='nrg_rt_v1.structural.dependency.subject_of_predicate'
  limit 1;
  if v_rule_id is null then
    raise exception 'Dependency bridge rule is not enabled in %',p_release_code;
  end if;

  for v_test in
    select * from public.grammar_golden_tests
    where code like 'gt.structural_dependency_v1.%'
      and test_layer='pipeline_integration'
      and target_phase='dependency_build'
    order by code
  loop
    v_dep_tests:=v_dep_tests+1;
    v_started:=clock_timestamp();
    v_actual:=public.analyze_text_structural_shadow_v1(v_test.sentence,p_release_code);

    v_actual_eval_graph:=public.normalize_dependency_golden_graph_v1(coalesce(v_actual->'language_graph','{}'::jsonb));
    v_expected_eval_graph:=public.normalize_dependency_golden_graph_v1(v_test.expected_language_graph);

    v_pass := v_actual_eval_graph @> v_expected_eval_graph
      and coalesce(v_actual->'diagnostics','[]'::jsonb)=v_test.expected_diagnostics
      and (
        v_test.expected_rule_matches='[]'::jsonb
        or coalesce(v_actual->'rule_matches','[]'::jsonb) @> v_test.expected_rule_matches
      );

    v_forbid_relation:=v_test.input_fixture->>'forbid_relation';
    if v_forbid_relation is not null and exists(
      select 1 from jsonb_array_elements(coalesce(v_actual#>'{language_graph,dependencies}','[]'::jsonb)) d
      where d->>'relation'=v_forbid_relation
    ) then v_pass:=false; end if;

    if coalesce((v_test.input_fixture->>'forbid_extra_subject_of')::boolean,false) then
      select count(*) into v_subject_of_count
      from jsonb_array_elements(coalesce(v_actual#>'{language_graph,dependencies}','[]'::jsonb)) d
      where d->>'relation'='subject_of';
      if v_subject_of_count<>1 then v_pass:=false; end if;
    end if;

    if v_pass then v_dep_passed:=v_dep_passed+1; else v_dep_failed:=v_dep_failed+1; end if;

    insert into public.grammar_golden_test_runs(
      golden_test_id,runtime_release_id,grammar_rule_id,evaluator_version,engine_version,passed,
      input_snapshot,actual_result,diff,duration_ms,started_at,finished_at,run_batch_id
    ) values(
      v_test.id,v_release_id,v_rule_id,v_evaluator_version,'grammar-structural-shadow-v1.1',v_pass,
      jsonb_build_object('raw_text',v_test.sentence,'release_code',p_release_code,'surface_comparison','normalize_surface_form'),
      v_actual,
      case when v_pass then '{}'::jsonb else jsonb_build_object(
        'expected_language_graph',v_test.expected_language_graph,
        'actual_language_graph',v_actual->'language_graph',
        'expected_eval_graph',v_expected_eval_graph,
        'actual_eval_graph',v_actual_eval_graph,
        'expected_rule_matches',v_test.expected_rule_matches,
        'actual_rule_matches',v_actual->'rule_matches',
        'expected_diagnostics',v_test.expected_diagnostics,
        'actual_diagnostics',v_actual->'diagnostics',
        'input_fixture',v_test.input_fixture
      ) end,
      greatest(0,round(extract(epoch from (clock_timestamp()-v_started))*1000)::integer),
      v_started,clock_timestamp(),v_batch
    );

    update public.grammar_golden_tests
    set last_result=jsonb_build_object('run_batch_id',v_batch,'passed',v_pass,'evaluator_version',v_evaluator_version,'surface_comparison','normalize_surface_form'),
        last_run_at=clock_timestamp(),updated_at=clock_timestamp()
    where id=v_test.id;
  end loop;

  if v_dep_tests<>7 then raise exception 'Dependency Golden V1 expected 7 tests, got %',v_dep_tests; end if;

  -- Inherited Structural V1 regression gate remains byte-for-byte semantic containment behavior.
  for v_test in
    select * from public.grammar_golden_tests
    where code like 'gt.structural_v1.%' and test_layer='pipeline_integration'
    order by code
  loop
    v_reg_tests:=v_reg_tests+1;
    v_actual:=public.analyze_text_structural_shadow_v1(v_test.sentence,p_release_code);
    v_pass:=coalesce(v_actual->'language_graph','{}'::jsonb) @> v_test.expected_language_graph
      and coalesce(v_actual->'diagnostics','[]'::jsonb)=v_test.expected_diagnostics;
    if v_pass then v_reg_passed:=v_reg_passed+1; else v_reg_failed:=v_reg_failed+1; end if;
  end loop;

  if v_reg_tests<>12 then
    raise exception 'Dependency Golden expected 12 inherited structural regression tests, got %',v_reg_tests;
  end if;

  select count(*) into v_active
  from public.grammar_rules
  where code like 'nrg_rt_v1.%' and is_active;
  if v_active<>0 then
    raise exception 'Dependency Golden must not activate legacy NRG rules; active=%',v_active;
  end if;

  if v_dep_passed=7 and v_dep_failed=0 and v_reg_passed=12 and v_reg_failed=0 and v_active=0 then
    update public.grammar_runtime_releases
    set status='golden',golden_passed_at=clock_timestamp(),
        metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object(
          'dependency_golden_version',v_evaluator_version,
          'dependency_golden_batch_id',v_batch,
          'dependency_golden_tests',7,
          'dependency_golden_passed',7,
          'dependency_golden_failed',0,
          'structural_regression_tests',12,
          'structural_regression_passed',12,
          'structural_regression_failed',0,
          'dependency_bridge','structural-dependency-bridge-v1',
          'dependency_surface_comparison','normalize_surface_form'
        )
    where id=v_release_id;
  else
    update public.grammar_runtime_releases
    set status='failed',golden_passed_at=null,
        metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object(
          'dependency_golden_version',v_evaluator_version,
          'dependency_golden_batch_id',v_batch,
          'dependency_golden_tests',v_dep_tests,
          'dependency_golden_passed',v_dep_passed,
          'dependency_golden_failed',v_dep_failed,
          'structural_regression_tests',v_reg_tests,
          'structural_regression_passed',v_reg_passed,
          'structural_regression_failed',v_reg_failed,
          'dependency_surface_comparison','normalize_surface_form'
        )
    where id=v_release_id;
  end if;

  return query select v_batch,v_dep_tests,v_dep_passed,v_dep_failed,v_reg_tests,v_reg_passed,v_reg_failed,
    (select r.status from public.grammar_runtime_releases r where r.id=v_release_id),v_active;
end;
$function$
