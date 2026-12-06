-- live definition (pg_get_functiondef), overloads: 1

-- args: p_execution_role text, p_release_code text, p_limit integer
CREATE OR REPLACE FUNCTION public.plan_manifest_batch_dry_run_v2(p_execution_role text, p_release_code text DEFAULT 'runtime-structural-v1.30'::text, p_limit integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare tmpl jsonb; candidates jsonb; tc int;
begin
 select coalesce(jsonb_agg(jsonb_build_object('template_code',template_code,'pattern_type',pattern_type,'rule_type',rule_type,'builder_contract',builder_contract,'required_source_paths',required_source_paths) order by template_code),'[]'::jsonb),count(*)
 into tmpl,tc from public.grammar_operator_templates_v1 where execution_role=p_execution_role and approval_status='approved';
 select coalesce(jsonb_agg(jsonb_build_object('candidate_id',candidate_id,'candidate_code',candidate_code,'source_status',status,'source_section',source_section) order by candidate_code),'[]'::jsonb)
 into candidates from (
   select c.id candidate_id,e.candidate_code,c.status,c.source_section
   from public.grammar_knowledge_candidates c join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
   where e.runtime_eligible and e.execution_contract#>>'{execution,role}'=p_execution_role
     and (public.assess_candidate_activation_readiness_v2(c.id,p_release_code)->>'readiness_state')='needs_manifest'
   order by e.candidate_code limit greatest(1,least(coalesce(p_limit,500),2000))
 ) q;
 return jsonb_build_object('version','batch-manifest-factory-dry-run-v2','write_performed',false,'execution_role',p_execution_role,
   'template_status',case when tc=1 then 'approved_unique_template' when tc>1 then 'blocked_multiple_approved_templates' else 'blocked_no_approved_template' end,
   'approved_templates',tmpl,'candidate_count',jsonb_array_length(candidates),'candidates',candidates,
   'safety','observed historical mappings are diagnostic only; only explicit approved templates may enter automatic manifest authoring');
end;$function$
