-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch_id uuid
CREATE OR REPLACE FUNCTION public.promote_runtime_release_to_shadow_v2(p_batch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_release_code text; v_release_status text; v_meta jsonb;
  v_batch_status text; v_expected int; v_completed int; v_errors int; v_baseline_name text;
  v_active int:=0; v_lexical_gate int:=0; v_structural_gate int:=0; v_proof_gate int:=0;
  v_parent_code text; v_parent_id uuid; v_parent_status text;
  v_dependency_expected int:=0; v_dependency_gate int:=0; v_dep_eval text; v_dep_batch uuid;
  v_struct_reg_pass int:=0; v_struct_reg_fail int:=0;
  v_token_component int:=0; v_token_integration_expected int:=0; v_token_integration_pass int:=0; v_token_batch uuid;
  v_dependency_reg_pass int:=0;
  v_child_only int:=0; v_child_prov int:=0;
  v_has_dependency_cap boolean:=false; v_has_tokenizer_cap boolean:=false;
begin
  select b.runtime_release_id,r.code,r.status,r.metadata,b.status,b.expected_cases,b.completed_cases,b.error_cases,b.baseline_name
  into v_release_id,v_release_code,v_release_status,v_meta,v_batch_status,v_expected,v_completed,v_errors,v_baseline_name
  from public.grammar_shadow_v2_batches b join public.grammar_runtime_releases r on r.id=b.runtime_release_id
  where b.id=p_batch_id for update of r;
  if v_release_id is null then raise exception 'Shadow V2 batch % not found',p_batch_id; end if;
  if v_release_status not in ('golden','shadow') then raise exception 'Release must be golden/shadow before promotion, got %',v_release_status; end if;
  if v_batch_status not in ('completed','reviewed') or v_expected<30 or v_completed<>v_expected or v_errors<>0 then
    raise exception 'Shadow batch incomplete: status=% expected=% completed=% errors=%',v_batch_status,v_expected,v_completed,v_errors;
  end if;

  select count(*)::int into v_active from public.grammar_rules gr where gr.code like 'nrg_rt_v1.%' and gr.is_active;
  if v_active<>0 then raise exception 'Shadow promotion cannot activate production rules; active NRG=%',v_active; end if;

  v_parent_code:=nullif(v_meta->>'parent_release','');
  if v_parent_code is not null then
    select r.id,r.status into v_parent_id,v_parent_status from public.grammar_runtime_releases r where r.code=v_parent_code;
    if v_parent_id is null then raise exception 'Parent release % not found',v_parent_code; end if;
    if v_parent_status<>'shadow' then raise exception 'Parent release % must be shadow; got %',v_parent_code,v_parent_status; end if;
  end if;

  -- Search the release ancestry for inherited direct lexical/structural golden evidence.
  with recursive chain as (
    select r.id,r.code,r.metadata,0 depth from public.grammar_runtime_releases r where r.id=v_release_id
    union all
    select p.id,p.code,p.metadata,c.depth+1
    from chain c
    join public.grammar_runtime_releases p on p.code=nullif(c.metadata->>'parent_release','')
    where c.depth<20
  ), latest as (
    select c.id,c.depth,
      (select count(*) from public.grammar_golden_test_runs x where x.runtime_release_id=c.id and x.evaluator_version='lexical-class-resolver-v1' and x.passed and x.run_batch_id=(select y.run_batch_id from public.grammar_golden_test_runs y where y.runtime_release_id=c.id and y.evaluator_version='lexical-class-resolver-v1' order by y.created_at desc limit 1)) lexical_n,
      (select count(*) from public.grammar_golden_test_runs x where x.runtime_release_id=c.id and x.evaluator_version='structural-golden-v1' and x.passed and x.run_batch_id=(select y.run_batch_id from public.grammar_golden_test_runs y where y.runtime_release_id=c.id and y.evaluator_version='structural-golden-v1' order by y.created_at desc limit 1)) structural_n
    from chain c
  )
  select coalesce(max(lexical_n),0)::int,coalesce(max(structural_n),0)::int into v_lexical_gate,v_structural_gate from latest;

  with good_batches as (
    select g.run_batch_id,count(*) total,count(*) filter(where g.passed) passed
    from public.grammar_golden_test_runs g where g.evaluator_version='grammar-runtime-evaluator-v0.1' group by g.run_batch_id
  ) select coalesce(max(passed),0)::int into v_proof_gate from good_batches where total=14 and passed=14;

  if v_lexical_gate<>10 or v_structural_gate<>12 or v_proof_gate<>14 then
    raise exception 'Inherited gates incomplete: lexical=% structural=% proof=%',v_lexical_gate,v_structural_gate,v_proof_gate;
  end if;

  v_has_dependency_cap := coalesce((v_meta->>'dependency_golden_tests')::int,0)>0;
  v_has_tokenizer_cap := coalesce((v_meta->>'tokenizer_integration_tests')::int,0)>0;
  v_struct_reg_pass:=coalesce((v_meta->>'structural_regression_passed')::int,0);
  v_struct_reg_fail:=coalesce((v_meta->>'structural_regression_failed')::int,0);

  if v_has_dependency_cap then
    v_dependency_expected:=coalesce((v_meta->>'dependency_golden_tests')::int,0);
    v_dep_eval:=coalesce(nullif(v_meta->>'dependency_golden_version',''),nullif(v_meta->>'golden_retry_evaluator',''));
    if v_dep_eval is null then raise exception 'Dependency capability missing evaluator metadata'; end if;
    select g.run_batch_id into v_dep_batch from public.grammar_golden_test_runs g where g.runtime_release_id=v_release_id and g.evaluator_version=v_dep_eval order by g.created_at desc limit 1;
    select count(*)::int into v_dependency_gate from public.grammar_golden_test_runs g where g.runtime_release_id=v_release_id and g.evaluator_version=v_dep_eval and g.run_batch_id=v_dep_batch and g.passed;
    if v_dependency_gate<>v_dependency_expected or v_struct_reg_pass<>12 or v_struct_reg_fail<>0 then
      raise exception 'Dependency child gates incomplete: dependency=%/% structural_regression=% failed=%',v_dependency_gate,v_dependency_expected,v_struct_reg_pass,v_struct_reg_fail;
    end if;
  end if;

  if v_has_tokenizer_cap then
    v_token_integration_expected:=coalesce((v_meta->>'tokenizer_integration_tests')::int,0);
    select g.run_batch_id into v_token_batch from public.grammar_golden_test_runs g where g.runtime_release_id=v_release_id and g.evaluator_version='structural-tokenizer-integration-golden-v1' order by g.created_at desc limit 1;
    select count(*)::int into v_token_integration_pass from public.grammar_golden_test_runs g where g.runtime_release_id=v_release_id and g.evaluator_version='structural-tokenizer-integration-golden-v1' and g.run_batch_id=v_token_batch and g.passed;
    select count(*) filter(where g.passed)::int into v_token_component
    from public.grammar_golden_test_runs g where g.evaluator_version='tokenizer-golden-v2-number-v1' and g.run_batch_id=(select g2.run_batch_id from public.grammar_golden_test_runs g2 where g2.evaluator_version='tokenizer-golden-v2-number-v1' group by g2.run_batch_id order by max(g2.created_at) desc limit 1);
    v_dependency_reg_pass:=coalesce((v_meta->>'dependency_regression_passed')::int,0);
    if v_token_component<>15 or v_token_integration_pass<>v_token_integration_expected or v_struct_reg_pass<>12 or v_dependency_reg_pass<>7 then
      raise exception 'Tokenizer child gates incomplete: component=%/15 integration=%/% structural_regression=%/12 dependency_regression=%/7',v_token_component,v_token_integration_pass,v_token_integration_expected,v_struct_reg_pass,v_dependency_reg_pass;
    end if;
  end if;

  if v_parent_id is not null then
    with child_only as (
      select rr.rule_id from public.grammar_runtime_release_rules rr where rr.release_id=v_release_id and rr.is_enabled
      except select rr.rule_id from public.grammar_runtime_release_rules rr where rr.release_id=v_parent_id and rr.is_enabled
    ) select count(*)::int into v_child_only from child_only;
    if v_child_only>0 then
      with child_only as (
        select rr.rule_id from public.grammar_runtime_release_rules rr where rr.release_id=v_release_id and rr.is_enabled
        except select rr.rule_id from public.grammar_runtime_release_rules rr where rr.release_id=v_parent_id and rr.is_enabled
      ) select count(*)::int into v_child_prov from child_only co where exists(
        select 1 from public.grammar_rule_sources rs where rs.grammar_rule_id=co.rule_id and rs.verification_status='source_verified' and rs.is_primary_source and rs.source_id is not null and rs.candidate_id is not null
      );
      if v_child_prov<>v_child_only then raise exception 'Child provenance incomplete: rules=% provenanced=%',v_child_only,v_child_prov; end if;
    end if;
  end if;

  update public.grammar_runtime_releases r set status='shadow',metadata=coalesce(r.metadata,'{}'::jsonb)||jsonb_build_object(
    'shadow_v2_batch_id',p_batch_id,'shadow_v2_started_at',clock_timestamp(),'shadow_v2_corpus_size',v_expected,
    'shadow_v2_baseline',v_baseline_name,'shadow_v2_legacy_is_oracle',false,'promotion_gate_version','shadow-v2-capability-aware-v2',
    'promotion_parent_release',v_parent_code,'promotion_dependency_gate',v_dependency_gate,'promotion_tokenizer_component_gate',v_token_component,
    'promotion_tokenizer_integration_gate',v_token_integration_pass,'promotion_child_only_rules',v_child_only,'promotion_child_only_rules_with_primary_provenance',v_child_prov
  ) where r.id=v_release_id;

  update public.grammar_shadow_v2_batches b set status='reviewed',metadata=coalesce(b.metadata,'{}'::jsonb)||jsonb_build_object('promotion','golden_to_shadow','promotion_gate_version','shadow-v2-capability-aware-v2','promoted_at',clock_timestamp()),updated_at=clock_timestamp() where b.id=p_batch_id;

  return jsonb_build_object('release_code',v_release_code,'release_status','shadow','batch_id',p_batch_id,'batch_status','reviewed','corpus_cases',v_expected,'execution_errors',v_errors,'active_nrg_rules',v_active,'lexical_gate',v_lexical_gate,'structural_gate',v_structural_gate,'proof_gate',v_proof_gate,'parent_release',v_parent_code,'dependency_gate',v_dependency_gate,'tokenizer_component_gate',v_token_component,'tokenizer_integration_gate',v_token_integration_pass,'child_only_rules',v_child_only,'child_only_rules_with_primary_provenance',v_child_prov,'promotion_gate_version','shadow-v2-capability-aware-v2');
end;
$function$
