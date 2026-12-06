-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch_id uuid, p_release_code text
CREATE OR REPLACE FUNCTION public.promote_sentence_segmentation_release_to_shadow_v1(p_batch_id uuid, p_release_code text DEFAULT 'runtime-structural-v1.3'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 v_release_id uuid; v_status text; v_meta jsonb; v_parent_code text; v_parent_status text;
 v_batch_status text; v_expected int; v_completed int; v_errors int;
 v_component int:=0; v_integration int:=0; v_tok_component int:=0; v_tok_integration int:=0;
 v_parity int:=0; v_non_parity int:=0; v_expect_pass int:=0; v_expect_fail int:=0; v_active int:=0; v_child_only int:=0;
 v_component_batch uuid; v_integration_batch uuid; v_tok_component_batch uuid; v_tok_integration_batch uuid; v_eval jsonb;
begin
 select id,status,metadata,metadata->>'parent_release'
 into v_release_id,v_status,v_meta,v_parent_code
 from public.grammar_runtime_releases where code=p_release_code for update;
 if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
 if v_status not in ('golden','shadow') then raise exception 'Segmentation promotion requires golden/shadow, got %',v_status; end if;
 if v_meta->>'sentence_segmentation_contract'<>'sentence-segmentation-v1' then
   raise exception 'Release % is not Sentence Segmentation V1 capability',p_release_code;
 end if;
 select status into v_parent_status from public.grammar_runtime_releases where code=v_parent_code;
 if v_parent_status<>'shadow' then raise exception 'Parent % must remain shadow; got %',v_parent_code,v_parent_status; end if;

 select status,expected_cases,completed_cases,error_cases into v_batch_status,v_expected,v_completed,v_errors
 from public.grammar_shadow_v2_batches where id=p_batch_id and runtime_release_id=v_release_id for update;
 if v_batch_status is null then raise exception 'Comparator batch % not found for %',p_batch_id,p_release_code; end if;
 if v_batch_status not in ('completed','reviewed') or v_expected<>34 or v_completed<>34 or v_errors<>0 then
   raise exception 'Comparator incomplete: status=% expected=% completed=% errors=%',v_batch_status,v_expected,v_completed,v_errors;
 end if;

 select count(*) filter(where execution_status='completed' and classification='parity'),
        count(*) filter(where execution_status='completed' and classification<>'parity')
 into v_parity,v_non_parity
 from public.grammar_shadow_v2_comparisons where batch_id=p_batch_id;

 v_eval:=public.grammar_shadow_v2_batch_evaluation_v2_2(p_batch_id);
 v_expect_pass:=coalesce((v_eval#>>'{expectations,passed_cases}')::int,0);
 v_expect_fail:=coalesce((v_eval#>>'{expectations,failed_cases}')::int,0);

 v_component_batch:=(v_meta->>'sentence_segmentation_component_batch_id')::uuid;
 select count(*) into v_component from public.grammar_golden_test_runs g
 where g.evaluator_version='sentence-segmentation-golden-v1' and g.run_batch_id=v_component_batch and g.passed;
 v_integration_batch:=(v_meta->>'sentence_segmentation_integration_batch_id')::uuid;
 select count(*) into v_integration from public.grammar_golden_test_runs g
 where g.evaluator_version='sentence-segmentation-integration-golden-v1' and g.runtime_release_id=v_release_id and g.run_batch_id=v_integration_batch and g.passed;

 select g.run_batch_id into v_tok_component_batch from public.grammar_golden_test_runs g
 where g.evaluator_version='tokenizer-golden-v2-number-v1' order by g.created_at desc limit 1;
 select count(*) into v_tok_component from public.grammar_golden_test_runs g
 where g.evaluator_version='tokenizer-golden-v2-number-v1' and g.run_batch_id=v_tok_component_batch and g.passed;
 select (metadata->>'tokenizer_integration_batch_id')::uuid into v_tok_integration_batch
 from public.grammar_runtime_releases where code=v_parent_code;
 select count(*) into v_tok_integration from public.grammar_golden_test_runs g
 where g.evaluator_version='structural-tokenizer-integration-golden-v1' and g.run_batch_id=v_tok_integration_batch and g.passed;

 select count(*) into v_active from public.grammar_rules where code like 'nrg_rt_v1.%' and is_active;
 with child_only as (
  select rr.rule_id from public.grammar_runtime_release_rules rr where rr.release_id=v_release_id and rr.is_enabled
  except
  select rr.rule_id from public.grammar_runtime_release_rules rr join public.grammar_runtime_releases p on p.id=rr.release_id
  where p.code=v_parent_code and rr.is_enabled
 ) select count(*) into v_child_only from child_only;

 if v_component<>10 or v_integration<>6 or v_tok_component<>15 or v_tok_integration<>7
    or v_parity<>34 or v_non_parity<>0 or v_expect_pass<>18 or v_expect_fail<>0
    or v_active<>0 or v_child_only<>0 then
  raise exception 'Segmentation promotion gates failed: component=%/10 integration=%/6 tok=%/15 tok_int=%/7 parity=%/34 non_parity=% expect=%/18 expect_fail=% active=% child_only=%',
    v_component,v_integration,v_tok_component,v_tok_integration,v_parity,v_non_parity,v_expect_pass,v_expect_fail,v_active,v_child_only;
 end if;

 update public.grammar_runtime_releases
 set status='shadow',metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object(
  'shadow_v2_batch_id',p_batch_id,
  'shadow_v2_started_at',clock_timestamp(),
  'shadow_v2_corpus_size',34,
  'shadow_v2_baseline',v_parent_code,
  'shadow_v2_legacy_is_oracle',false,
  'promotion_gate_version','sentence-segmentation-shadow-gate-v1',
  'promotion_component_gate',v_component,
  'promotion_integration_gate',v_integration,
  'promotion_single_sentence_parity',v_parity,
  'promotion_machine_expectations',v_expect_pass,
  'promotion_child_only_rules',v_child_only)
 where id=v_release_id;

 update public.grammar_shadow_v2_batches
 set status='reviewed',metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object(
  'promotion','golden_to_shadow',
  'promotion_gate_version','sentence-segmentation-shadow-gate-v1',
  'causal_review',jsonb_build_object(
    'reviewed',true,'capability','Sentence Segmentation V1','comparison',v_parent_code||' -> '||p_release_code,
    'strict_parity_cases',v_parity,'machine_expectations_passed',v_expect_pass,
    'interpretation','Sentence segmentation adds document boundaries while preserving all single-sentence structural semantics.'),
  'promoted_at',clock_timestamp()),updated_at=clock_timestamp()
 where id=p_batch_id;

 return jsonb_build_object(
  'release_code',p_release_code,'release_status','shadow','parent_release',v_parent_code,'batch_id',p_batch_id,'batch_status','reviewed',
  'sentence_segmentation_component',v_component,'sentence_segmentation_integration',v_integration,
  'tokenizer_component',v_tok_component,'tokenizer_integration',v_tok_integration,
  'single_sentence_parity',v_parity,'machine_expectations',v_expect_pass,'active_nrg_rules',v_active,
  'child_only_rules',v_child_only,'promotion_gate_version','sentence-segmentation-shadow-gate-v1');
end;
$function$
