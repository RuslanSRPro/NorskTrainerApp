-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch_id uuid, p_release_code text
CREATE OR REPLACE FUNCTION public.promote_construction_resolution_release_to_shadow_v1(p_batch_id uuid, p_release_code text DEFAULT 'runtime-structural-v1.9'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_release_id uuid; v_status text; v_parent text; v_parent_status text; v_batch record;
  v_res_total int; v_res_pass int; v_rec int; v_spos int; v_phrase int; v_local int; v_morph int; v_lex int;
  v_struct int; v_dep int; v_tok int; v_seg int; v_active int; v_child_rules int; v_parity int; v_expect int;
begin
  select r.id,r.status,r.metadata->>'parent_release' into v_release_id,v_status,v_parent from public.grammar_runtime_releases r where r.code=p_release_code;
  if v_release_id is null then raise exception 'Release % not found',p_release_code; end if;
  if v_status not in ('golden','shadow') then raise exception 'Release must be golden/shadow, got %',v_status; end if;
  select r.status into v_parent_status from public.grammar_runtime_releases r where r.code=v_parent;
  if v_parent_status<>'shadow' then raise exception 'Parent % must be shadow',v_parent; end if;

  select * into v_batch from public.grammar_shadow_v2_batches b where b.id=p_batch_id and b.runtime_release_id=v_release_id;
  if v_batch.id is null then raise exception 'Comparator batch not found for release'; end if;
  if v_batch.status not in ('completed','reviewed') or v_batch.expected_cases<>34 or v_batch.completed_cases<>34 or v_batch.error_cases<>0 then raise exception 'Comparator batch incomplete'; end if;
  select count(*)::int into v_parity from public.grammar_shadow_v2_comparisons where batch_id=p_batch_id and execution_status='completed' and classification='parity';
  if v_parity<>34 then raise exception 'Comparator strict parity requires 34, got %',v_parity; end if;
  v_expect:=coalesce((v_batch.metadata#>>'{comparator_v2_2,expectations,passed_cases}')::int,0);
  if v_expect<>18 then raise exception 'Machine expectations require 18, got %',v_expect; end if;

  select count(*)::int,count(*) filter(where passed)::int into v_res_total,v_res_pass from public.grammar_golden_test_runs
  where runtime_release_id=v_release_id and evaluator_version='construction-resolution-golden-v1'
    and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='construction-resolution-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_rec from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='construction-recognition-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='construction-recognition-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_spos from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-pos-refinement-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-pos-refinement-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_phrase from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='phrase-build-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='phrase-build-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_local from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='local-pos-disambiguation-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='local-pos-disambiguation-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_morph from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='morphological-disambiguation-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='morphological-disambiguation-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_lex from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='lexical-class-resolver-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='lexical-class-resolver-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_struct from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_dep from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-dependency-golden-v1.1-surface-normalized' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-dependency-golden-v1.1-surface-normalized' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_tok from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-tokenizer-integration-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='structural-tokenizer-integration-golden-v1' order by created_at desc limit 1);
  select count(*) filter(where passed)::int into v_seg from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='sentence-segmentation-integration-golden-v1' and run_batch_id=(select run_batch_id from public.grammar_golden_test_runs where runtime_release_id=v_release_id and evaluator_version='sentence-segmentation-integration-golden-v1' order by created_at desc limit 1);

  if v_res_total<>24 or v_res_pass<>24 or v_rec<>23 or v_spos<>18 or v_phrase<>18 or v_local<>21 or v_morph<>14 or v_lex<>10 or v_struct<>12 or v_dep<>7 or v_tok<>7 or v_seg<>6 then
    raise exception 'Promotion gates incomplete resolution=%/% recognition=% spos=% phrase=% local=% morph=% lex=% struct=% dep=% tok=% seg=%',v_res_pass,v_res_total,v_rec,v_spos,v_phrase,v_local,v_morph,v_lex,v_struct,v_dep,v_tok,v_seg;
  end if;

  select count(*)::int into v_active from public.grammar_rules where code like 'nrg_rt_v1.%' and is_active;
  if v_active<>0 then raise exception 'Active NRG rules must remain 0, got %',v_active; end if;
  select count(*)::int into v_child_rules from public.grammar_runtime_release_rules cr where cr.release_id=v_release_id and cr.is_enabled and not exists(
    select 1 from public.grammar_runtime_releases pr join public.grammar_runtime_release_rules rr on rr.release_id=pr.id
    where pr.code=v_parent and rr.rule_id=cr.rule_id and rr.is_enabled
  );
  if v_child_rules<>0 then raise exception 'Construction Resolution infrastructure child must add 0 grammar rules, got %',v_child_rules; end if;

  update public.grammar_runtime_releases r set status='shadow',metadata=r.metadata||jsonb_build_object(
    'shadow_v2_batch_id',p_batch_id,'shadow_v2_baseline',v_parent,'shadow_v2_corpus_size',34,'shadow_v2_legacy_is_oracle',false,
    'promotion_gate_version','construction-resolution-shadow-gate-v1','promotion_construction_resolution_gate',24,
    'promotion_construction_recognition_gate',23,'promotion_structural_pos_gate',18,'promotion_phrase_build_gate',18,
    'promotion_local_pos_gate',21,'promotion_morphology_gate',14,'promotion_lexical_gate',10,'promotion_structural_gate',12,
    'promotion_dependency_gate',7,'promotion_tokenizer_integration_gate',7,'promotion_segmentation_integration_gate',6,
    'promotion_single_sentence_parity',34,'promotion_machine_expectations',18,'promotion_child_only_rules',0
  ) where r.id=v_release_id;

  update public.grammar_shadow_v2_batches b set status='reviewed',metadata=b.metadata||jsonb_build_object(
    'promotion','golden_to_shadow','promotion_gate_version','construction-resolution-shadow-gate-v1',
    'causal_review',jsonb_build_object('reviewed',true,'capability','Construction Resolution V1','comparison',v_parent||' -> '||p_release_code,
      'strict_parity_cases',34,'machine_expectations_passed',18,
      'interpretation','construction_resolution_v1 resolves or preserves recognized candidates additively; Recognition and upstream semantic projection remain unchanged.')
  ),updated_at=now() where b.id=p_batch_id;

  return jsonb_build_object('release_code',p_release_code,'release_status','shadow','parent_release',v_parent,'batch_id',p_batch_id,'batch_status','reviewed',
    'construction_resolution_golden',24,'construction_recognition_golden',23,'structural_pos_golden',18,'phrase_build_golden',18,
    'local_pos_golden',21,'morphology_golden',14,'lexical',10,'structural',12,'dependency',7,'tokenizer_integration',7,
    'segmentation_integration',6,'single_sentence_parity',34,'machine_expectations',18,'active_nrg_rules',0,'child_only_rules',0,
    'promotion_gate_version','construction-resolution-shadow-gate-v1');
end;
$function$
