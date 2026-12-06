-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_sentence_segmentation_release_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.3'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
 v_release_id uuid; v_status text; v_parent_code text; v_parent_status text;
 v_seg_component integer:=0; v_seg_integration integer:=0; v_tok_component integer:=0; v_tok_integration integer:=0; v_active integer:=0;
 v_seg_component_batch uuid; v_seg_integration_batch uuid; v_tok_component_batch uuid; v_tok_integration_batch uuid;
begin
 select id,status,metadata->>'parent_release' into v_release_id,v_status,v_parent_code
 from public.grammar_runtime_releases where code=p_release_code for update;
 if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
 if v_status not in ('build','golden') then raise exception 'Segmentation golden accepts build/golden, got %',v_status; end if;
 select status into v_parent_status from public.grammar_runtime_releases where code=v_parent_code;
 if v_parent_status<>'shadow' then raise exception 'Parent % must remain shadow; got %',v_parent_code,v_parent_status; end if;

 select gtr.run_batch_id into v_seg_component_batch
 from public.grammar_golden_test_runs gtr where gtr.evaluator_version='sentence-segmentation-golden-v1'
 order by gtr.created_at desc limit 1;
 select count(*) into v_seg_component from public.grammar_golden_test_runs gtr
 where gtr.evaluator_version='sentence-segmentation-golden-v1' and gtr.run_batch_id=v_seg_component_batch and gtr.passed;

 select gtr.run_batch_id into v_seg_integration_batch
 from public.grammar_golden_test_runs gtr where gtr.evaluator_version='sentence-segmentation-integration-golden-v1' and gtr.runtime_release_id=v_release_id
 order by gtr.created_at desc limit 1;
 select count(*) into v_seg_integration from public.grammar_golden_test_runs gtr
 where gtr.evaluator_version='sentence-segmentation-integration-golden-v1' and gtr.runtime_release_id=v_release_id and gtr.run_batch_id=v_seg_integration_batch and gtr.passed;

 select gtr.run_batch_id into v_tok_component_batch
 from public.grammar_golden_test_runs gtr where gtr.evaluator_version='tokenizer-golden-v2-number-v1'
 order by gtr.created_at desc limit 1;
 select count(*) into v_tok_component from public.grammar_golden_test_runs gtr
 where gtr.evaluator_version='tokenizer-golden-v2-number-v1' and gtr.run_batch_id=v_tok_component_batch and gtr.passed;

 select (metadata->>'tokenizer_integration_batch_id')::uuid into v_tok_integration_batch
 from public.grammar_runtime_releases where code=v_parent_code;
 select count(*) into v_tok_integration from public.grammar_golden_test_runs gtr
 where gtr.evaluator_version='structural-tokenizer-integration-golden-v1' and gtr.run_batch_id=v_tok_integration_batch and gtr.passed;

 select count(*) into v_active from public.grammar_rules where code like 'nrg_rt_v1.%' and is_active;

 if v_seg_component<>10 or v_seg_integration<>6 or v_tok_component<>15 or v_tok_integration<>7 or v_active<>0 then
   update public.grammar_runtime_releases set status='failed',golden_passed_at=null,
    metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object(
      'sentence_segmentation_component_passed',v_seg_component,
      'sentence_segmentation_integration_passed',v_seg_integration,
      'tokenizer_component_regression_passed',v_tok_component,
      'tokenizer_integration_regression_passed',v_tok_integration,
      'golden_failure_active_nrg',v_active)
   where id=v_release_id;
   raise exception 'Segmentation golden incomplete: component=%/10 integration=%/6 tokenizer=%/15 tokenizer_integration=%/7 active=%',v_seg_component,v_seg_integration,v_tok_component,v_tok_integration,v_active;
 end if;

 update public.grammar_runtime_releases set status='golden',golden_passed_at=clock_timestamp(),
  metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object(
    'sentence_segmentation_component_version','sentence-segmentation-golden-v1',
    'sentence_segmentation_component_batch_id',v_seg_component_batch,
    'sentence_segmentation_component_passed',10,
    'sentence_segmentation_integration_version','sentence-segmentation-integration-golden-v1',
    'sentence_segmentation_integration_batch_id',v_seg_integration_batch,
    'sentence_segmentation_integration_passed',6,
    'tokenizer_component_regression_passed',15,
    'tokenizer_integration_regression_passed',7,
    'inherited_parent_status','shadow')
 where id=v_release_id;

 return jsonb_build_object('release_code',p_release_code,'release_status','golden','parent_release',v_parent_code,
  'sentence_segmentation_component',v_seg_component,'sentence_segmentation_integration',v_seg_integration,
  'tokenizer_component',v_tok_component,'tokenizer_integration',v_tok_integration,'active_nrg_rules',v_active);
end;
$function$
