-- live definition (pg_get_functiondef), overloads: 1

-- args: p_execution_role text, p_release_code text, p_limit integer
CREATE OR REPLACE FUNCTION public.plan_manifest_batch_dry_run_v1(p_execution_role text, p_release_code text DEFAULT 'runtime-structural-v1.30'::text, p_limit integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare reg jsonb; maps jsonb; candidates jsonb; n int;
begin
 select x into reg from jsonb_array_elements(public.runtime_execution_role_operator_registry_v1(p_release_code)->'roles') x where x->>'execution_role'=p_execution_role limit 1;
 maps:=coalesce(reg->'mappings','[]'::jsonb); n:=jsonb_array_length(maps);
 select coalesce(jsonb_agg(jsonb_build_object('candidate_id',candidate_id,'candidate_code',candidate_code,'source_status',status,'source_section',source_section) order by candidate_code),'[]'::jsonb)
 into candidates
 from (
  select c.id candidate_id,e.candidate_code,c.status,c.source_section
  from public.grammar_knowledge_candidates c join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
  where e.runtime_eligible and e.execution_contract#>>'{execution,role}'=p_execution_role
    and (public.assess_candidate_activation_readiness_v2(c.id,p_release_code)->>'readiness_state')='needs_manifest'
  order by e.candidate_code limit greatest(1,least(coalesce(p_limit,500),2000))
 ) q;
 return jsonb_build_object('version','batch-manifest-factory-dry-run-v1','write_performed',false,'execution_role',p_execution_role,
   'operator_mapping_status',case when n=1 then 'factory_ready_unique_operator_mapping' when n>1 then 'blocked_ambiguous_operator_mapping' else 'blocked_missing_operator_mapping' end,
   'operator_mappings',maps,'candidate_count',jsonb_array_length(candidates),'candidates',candidates,
   'safety','dry-run only; source candidates are immutable; no manifests/rules/releases are written');
end;$function$
