-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate_id uuid
CREATE OR REPLACE FUNCTION public.assess_candidate_activation_readiness_v1(p_candidate_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare c record; e record; rules jsonb:='[]'::jsonb; manifests jsonb:='[]'::jsonb; r record; a jsonb; rule_count int:=0; ready_rules int:=0; blocked_rules int:=0; validated_manifest_count int:=0; state text; blockers jsonb:='[]'::jsonb;
begin
 select * into c from public.grammar_knowledge_candidates where id=p_candidate_id;
 if c.id is null then return jsonb_build_object('version','rule-activation-readiness-v1','candidate_id',p_candidate_id,'state','candidate_not_found'); end if;
 select * into e from public.grammar_knowledge_candidate_execution_v where candidate_id=p_candidate_id;

 for r in
   select gr.id,gr.code,gr.pattern_type,gr.rule_type
   from public.grammar_rule_sources gs join public.grammar_rules gr on gr.id=gs.grammar_rule_id
   where gs.candidate_id=p_candidate_id order by gr.code
 loop
   rule_count:=rule_count+1; a:=public.assess_runtime_rule_execution_v4(r.id);
   if coalesce((a->>'ready_without_runtime_code_change')::boolean,false) then ready_rules:=ready_rules+1; else blocked_rules:=blocked_rules+1; blockers:=blockers||jsonb_build_array(jsonb_build_object('type','runtime_rule','rule_code',r.code,'execution_status',a->>'execution_status','upstream_blockers',a->'upstream_blockers')); end if;
   rules:=rules||jsonb_build_array(jsonb_build_object('rule_id',r.id,'rule_code',r.code,'pattern_type',r.pattern_type,'rule_type',r.rule_type,'assessment',a));
 end loop;

 select coalesce(jsonb_agg(jsonb_build_object('manifest_id',m.id,'manifest_code',m.code,'authoring_status',m.authoring_status,'runtime_family',m.runtime_family,'execution_phase',m.execution_phase) order by m.code),'[]'::jsonb),
        count(*) filter(where m.authoring_status='validated')::int
 into manifests,validated_manifest_count
 from public.grammar_runtime_manifests m
 where m.primary_candidate_id=p_candidate_id
    or exists(select 1 from public.grammar_runtime_manifest_sources ms where ms.manifest_id=m.id and ms.candidate_id=p_candidate_id);

 if c.status not in ('verified','source_verified') then state:='source_invalid'; blockers:=blockers||jsonb_build_array('source_not_verified');
 elsif not coalesce(e.runtime_eligible,false) then state:='not_runtime_target';
 elsif rule_count>0 and ready_rules=rule_count then state:='activation_ready';
 elsif rule_count>0 then state:='blocked_by_runtime_capability';
 elsif validated_manifest_count>0 then state:='covered_by_validated_manifest'; blockers:=blockers||jsonb_build_array('no_direct_materialized_rule_source');
 else state:='needs_manifest'; blockers:=blockers||jsonb_build_array('validated_runtime_manifest_missing'); end if;

 return jsonb_build_object(
  'version','rule-activation-readiness-v1','candidate_id',c.id,'candidate_code',e.candidate_code,'title',c.title,'source_section',c.source_section,
  'source_status',c.status,'runtime_eligible',coalesce(e.runtime_eligible,false),'execution_role',e.execution_contract#>>'{execution,role}',
  'state',state,'rule_count',rule_count,'ready_rule_count',ready_rules,'blocked_rule_count',blocked_rules,
  'validated_manifest_count',validated_manifest_count,'manifests',manifests,'rules',rules,'blockers',blockers,
  'safe_to_activate',state='activation_ready'
 );
end;
$function$
