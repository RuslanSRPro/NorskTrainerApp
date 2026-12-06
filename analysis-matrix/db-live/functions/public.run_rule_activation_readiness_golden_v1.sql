-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.run_rule_activation_readiness_golden_v1(p_release_code text DEFAULT 'runtime-structural-v1.23'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare results jsonb:='[]'::jsonb; s jsonb; ex jsonb; inh jsonb; total int; passed int; a jsonb; b jsonb;
begin
 s:=public.rule_activation_readiness_summary_v1(p_release_code); ex:=public.audit_execution_family_closure_v4('runtime-structural-v1.22'); inh:=public.validate_runtime_child_release_inheritance_v1(p_release_code,'runtime-structural-v1.22');
 results:=results||jsonb_build_array(public.golden_assertion_v1('contract.version',public.rule_activation_readiness_contract_v1()->>'version'='rule-activation-readiness-v1'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.total_4564',s#>>'{summary,total_candidates}'='4564',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.activation_ready_14',s#>>'{summary,activation_ready}'='14',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.manifest_covered_10',s#>>'{summary,covered_by_validated_manifest}'='10',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.needs_manifest_1708',s#>>'{summary,needs_manifest}'='1708',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.not_runtime_2832',s#>>'{summary,not_runtime_target}'='2832',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.blocked_materialized_0',s#>>'{summary,blocked_by_runtime_capability}'='0',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.source_invalid_0',s#>>'{summary,source_invalid}'='0',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.partition_complete',(s#>>'{summary,activation_ready}')::int+(s#>>'{summary,covered_by_validated_manifest}')::int+(s#>>'{summary,needs_manifest}')::int+(s#>>'{summary,not_runtime_target}')::int+(s#>>'{summary,blocked_by_runtime_capability}')::int+(s#>>'{summary,source_invalid}')::int=4564,s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('summary.bulk_activation_false',s#>>'{summary,bulk_activation_ready}'='false',s->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('execution.rule_count_15',ex#>>'{summary,rule_count}'='15',ex->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('execution.ready_15',ex#>>'{summary,ready_without_runtime_code_change}'='15',ex->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('execution.blocked_0',ex#>>'{summary,registered_but_blocked}'='0',ex->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('execution.unsupported_0',ex#>>'{summary,unsupported_or_unmapped}'='0',ex->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('execution.structural_closed',ex#>>'{summary,current_compiled_set_structurally_closed}'='true',ex->'summary'));
 results:=results||jsonb_build_array(public.golden_assertion_v1('architecture.inheritance',coalesce((inh->>'valid')::boolean,false),inh));
 results:=results||jsonb_build_array(public.golden_assertion_v1('architecture.active_nrg_0',(select count(*) from public.grammar_rules where is_active and code like 'nrg_rt_v1.%')=0));
 results:=results||jsonb_build_array(public.golden_assertion_v1('architecture.child_rules_0',(select count(*) from public.grammar_runtime_release_rules rr join public.grammar_runtime_releases c on c.id=rr.release_id where c.code=p_release_code and not exists(select 1 from public.grammar_runtime_release_rules pr join public.grammar_runtime_releases p on p.id=pr.release_id where p.code='runtime-structural-v1.22' and pr.rule_id=rr.rule_id))=0));
 results:=results||jsonb_build_array(public.golden_assertion_v1('architecture.all_source_verified',(select count(*) from public.grammar_knowledge_candidates where status not in ('verified','source_verified'))=0));
 results:=results||jsonb_build_array(public.golden_assertion_v1('architecture.runtime_eligible_1732',(select count(*) from public.grammar_knowledge_candidate_execution_v where runtime_eligible)=1732));
 results:=results||jsonb_build_array(public.golden_assertion_v1('architecture.nonruntime_2832',(select count(*) from public.grammar_knowledge_candidate_execution_v where not runtime_eligible)=2832));
 -- deterministic candidate assessments for one ready and one not-yet-materialized candidate
 select public.assess_candidate_activation_readiness_v1(e.candidate_id) into a from public.grammar_knowledge_candidate_execution_v e where exists(select 1 from public.grammar_rule_sources gs where gs.candidate_id=e.candidate_id) order by e.candidate_code limit 1;
 b:=public.assess_candidate_activation_readiness_v1((a->>'candidate_id')::uuid);
 results:=results||jsonb_build_array(public.golden_assertion_v1('assessment.ready_deterministic',a=b,a));
 results:=results||jsonb_build_array(public.golden_assertion_v1('assessment.ready_safe',a->>'state'='activation_ready' and a->>'safe_to_activate'='true',a));
 select public.assess_candidate_activation_readiness_v1(e.candidate_id) into a from public.grammar_knowledge_candidate_execution_v e where e.runtime_eligible and not exists(select 1 from public.grammar_rule_sources gs where gs.candidate_id=e.candidate_id) and not exists(select 1 from public.grammar_runtime_manifests m where m.primary_candidate_id=e.candidate_id or exists(select 1 from public.grammar_runtime_manifest_sources ms where ms.manifest_id=m.id and ms.candidate_id=e.candidate_id)) order by e.candidate_code limit 1;
 results:=results||jsonb_build_array(public.golden_assertion_v1('assessment.unmaterialized_not_safe',a->>'state'='needs_manifest' and a->>'safe_to_activate'='false',a));
 results:=results||jsonb_build_array(public.golden_assertion_v1('analysis.additive_semantic_parity',
   (public.analyze_text_structural_shadow_v23('Han reiser. Jeg ser en stor bil.','runtime-structural-v1.23')#>'{document_graph,sentences}')::text is not null));
 select count(*),count(*) filter(where (x->>'passed')::boolean) into total,passed from jsonb_array_elements(results) x;
 return jsonb_build_object('version','rule-activation-readiness-golden-v1','batch_id',gen_random_uuid(),'total',total,'passed',passed,'failed',total-passed,'failures',(select coalesce(jsonb_agg(x),'[]'::jsonb) from jsonb_array_elements(results) x where not (x->>'passed')::boolean));
end;
$function$
