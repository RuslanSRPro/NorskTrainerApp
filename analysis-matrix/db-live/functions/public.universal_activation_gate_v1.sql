-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.universal_activation_gate_v1(p_release_code text DEFAULT 'runtime-structural-v1.30'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare rel record; src_hash text; base_hash text; missing_sources int; invalid_patterns int; active_nrg int; inh jsonb; matrix jsonb; parent_code text;
begin
 select * into rel from public.grammar_runtime_releases where code=p_release_code;
 parent_code:=rel.metadata->>'parent_release';
 select semantic_hash into base_hash from public.grammar_source_graph_snapshots_v1 where snapshot_code='source-graph-4564-v1';
 src_hash:=public.grammar_source_graph_semantic_hash_v1();
 select count(*) into missing_sources from public.grammar_runtime_release_rules rr join public.grammar_runtime_releases r on r.id=rr.release_id join public.grammar_rules gr on gr.id=rr.rule_id
 where r.code=p_release_code and rr.is_enabled and not exists(select 1 from public.grammar_rule_sources gs where gs.grammar_rule_id=gr.id and gs.verification_status='source_verified');
 select count(*) into invalid_patterns from public.grammar_runtime_release_rules rr join public.grammar_runtime_releases r on r.id=rr.release_id join public.grammar_rules gr on gr.id=rr.rule_id
 where r.code=p_release_code and rr.is_enabled and not public.validate_grammar_rule_pattern_v2(gr.pattern_type,gr.pattern);
 select count(*) into active_nrg from public.grammar_rules where code like 'nrg_rt_v1.%' and is_active;
 inh:=case when parent_code is null then jsonb_build_object('status','root_or_parent_unknown') else public.validate_runtime_child_release_inheritance_v1(p_release_code,parent_code) end;
 matrix:=public.universal_operator_capability_matrix_v2(p_release_code);
 return jsonb_build_object('version','universal-activation-gate-v1','release_code',p_release_code,
  'checks',jsonb_build_object('source_graph_immutable',src_hash=base_hash,'source_graph_hash',src_hash,'baseline_source_graph_hash',base_hash,
    'missing_source_provenance_rules',missing_sources,'invalid_rule_patterns',invalid_patterns,'global_active_nrg_rules',active_nrg,'inheritance',inh,'operator_matrix',matrix),
  'gate_pass',src_hash=base_hash and missing_sources=0 and invalid_patterns=0 and active_nrg=0,
  'bulk_activation_ready',false,
  'note','Release integrity gate only. Automatic batch authoring requires one explicitly approved operator template per execution role plus batch-specific semantic/corpus/false-positive evidence.');
end;$function$
