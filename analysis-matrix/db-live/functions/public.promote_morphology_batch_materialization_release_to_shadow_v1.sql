-- live definition (pg_get_functiondef), overloads: 1

-- args: p_batch uuid, p_release_code text
CREATE OR REPLACE FUNCTION public.promote_morphology_batch_materialization_release_to_shadow_v1(p_batch uuid, p_release_code text DEFAULT 'runtime-structural-v1.28'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare g jsonb; rel record; completed int; errors int; nonparity int; activec int; childc int;
begin
 select * into rel from public.grammar_runtime_releases where code=p_release_code for update; if rel.status<>'golden' then raise exception 'release must be golden'; end if;
 g:=public.run_morphology_batch_materialization_golden_v1(p_release_code); if (g#>>'{summary,failed}')::int<>0 then raise exception 'batch golden failed'; end if;
 select count(*) filter(where execution_status='completed'),count(*) filter(where execution_status='error'),count(*) filter(where execution_status='completed' and classification<>'parity') into completed,errors,nonparity from public.grammar_shadow_v2_comparisons where batch_id=p_batch;
 if completed<>34 or errors<>0 or nonparity<>0 then raise exception 'comparator gate failed completed=% errors=% nonparity=%',completed,errors,nonparity; end if;
 select count(*) into activec from public.grammar_rules where code like 'nrg_rt_v1.%' and is_active; if activec<>0 then raise exception 'active NRG must remain zero'; end if;
 select count(*) into childc from public.grammar_runtime_release_rules rr join public.grammar_runtime_releases r on r.id=rr.release_id where r.code=p_release_code and not exists(select 1 from public.grammar_runtime_release_rules pr join public.grammar_runtime_releases p on p.id=pr.release_id where p.code='runtime-structural-v1.27' and pr.rule_id=rr.rule_id); if childc<>6 then raise exception 'expected 6 child rules, got %',childc; end if;
 if md5(pg_get_functiondef('public.tokenize_text_simple(text)'::regprocedure))<>'40819fa48cc6e48372cbf42275f2bb0c' or md5(pg_get_functiondef('public.analyze_text_structural_shadow_core_v1(text,text)'::regprocedure))<>'b15193a826907ea6082a1aae52f15fec' or md5(pg_get_functiondef('public.tokenize_text_v2(text)'::regprocedure))<>'f76f85eee4469e74079a101da442ec52' then raise exception 'immutable hash mismatch'; end if;
 update public.grammar_runtime_releases set status='shadow',metadata=metadata||jsonb_build_object('promotion_gate','morphology-batch-materialization-v1-shadow-gate-v1','batch_golden','26/26','forms_tenses_degrees','52/52','comparator_batch',p_batch,'comparator_parity','34/34','activation_ready_candidates',20,'needs_manifest_candidates',1702) where id=rel.id;
 update public.grammar_shadow_v2_batches set status='reviewed' where id=p_batch;
 return jsonb_build_object('status','promoted','release_code',p_release_code,'batch_golden','26/26','forms_tenses_degrees','52/52','parity','34/34','comparator_batch',p_batch);
end;
$function$
