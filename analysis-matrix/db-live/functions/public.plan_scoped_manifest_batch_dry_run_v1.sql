-- live definition (pg_get_functiondef), overloads: 1

-- args: p_template_code text, p_release_code text
CREATE OR REPLACE FUNCTION public.plan_scoped_manifest_batch_dry_run_v1(p_template_code text, p_release_code text DEFAULT 'runtime-structural-v1.31'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare t record; items jsonb; n int;
begin
 select * into t from public.grammar_scoped_operator_templates_v1 where template_code=p_template_code;
 if not found then return jsonb_build_object('version','scoped-manifest-batch-dry-run-v1','status','template_not_found','write_performed',false); end if;
 select coalesce(jsonb_agg(jsonb_build_object('candidate_id',e.candidate_id,'candidate_code',e.candidate_code,'readiness',public.assess_candidate_activation_readiness_v2(e.candidate_id,p_release_code)) order by e.candidate_code),'[]'::jsonb),count(*)
 into items,n
 from public.grammar_knowledge_candidates c join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
 where e.execution_contract#>>'{execution,role}'=t.execution_role
 and (cardinality(t.candidate_codes)=0 or e.candidate_code=any(t.candidate_codes))
 and (t.model_type is null or c.digital_model#>>'{model,type}'=t.model_type)
 and (t.semantic_category is null or c.digital_model#>>'{model,semantic_category}'=t.semantic_category)
 and public.assess_candidate_activation_readiness_v2(e.candidate_id,p_release_code)->>'readiness_state'='needs_manifest';
 return jsonb_build_object('version','scoped-manifest-batch-dry-run-v1','write_performed',false,'release_code',p_release_code,
  'template_code',t.template_code,'template_status',case when t.approval_status='approved' and t.capability_status='ready' then 'approved_ready' else 'blocked' end,
  'pattern_type',t.pattern_type,'rule_type',t.rule_type,'builder_contract',t.builder_contract,'required_capabilities',t.required_capabilities,
  'candidate_count',n,'candidates',items);
end;
$function$
