-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate_id uuid, p_template_code text, p_release_code text
CREATE OR REPLACE FUNCTION public.assess_scoped_materialization_applicability_v1(p_candidate_id uuid, p_template_code text, p_release_code text DEFAULT 'runtime-structural-v1.33'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare req jsonb; tmpl record; ready jsonb; v_code text; v_in_scope boolean; v_source_verified boolean; v_result text;
begin
 select * into tmpl from public.grammar_scoped_operator_templates_v1 where template_code=p_template_code;
 if tmpl.template_code is null then return jsonb_build_object('status','template_not_found','template_code',p_template_code); end if;
 select e.candidate_code,(c.status in ('verified','source_verified')) into v_code,v_source_verified from public.grammar_knowledge_candidates c join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id where c.id=p_candidate_id;
 v_in_scope:=v_code=any(coalesce(tmpl.candidate_codes,array[]::text[]));
 req:=public.candidate_applicability_requirements_v1(p_candidate_id);
 ready:=public.assess_candidate_activation_readiness_v2(p_candidate_id,p_release_code);
 v_result:=case
   when not coalesce(v_source_verified,false) then 'blocked_source_not_verified'
   when not v_in_scope then 'blocked_outside_template_scope'
   when tmpl.approval_status<>'approved' then 'blocked_template_not_approved'
   when tmpl.capability_status<>'ready' then 'blocked_operator_capability'
   when coalesce((req->>'blocked_requirement_count')::int,0)>0 then 'blocked_applicability_capability'
   when not coalesce((req->>'all_requirements_runtime_ready')::boolean,false) then 'blocked_applicability_unresolved'
   else 'materialization_ready'
 end;
 return jsonb_build_object(
   'version','scoped-materialization-applicability-v1','candidate_id',p_candidate_id,'candidate_code',v_code,'template_code',p_template_code,'release_code',p_release_code,
   'source_verified',v_source_verified,'in_template_scope',v_in_scope,'operator_template_status',tmpl.capability_status,'requirements',req,
   'readiness_before_materialization',ready,'materialization_state',v_result,'materialization_allowed',v_result='materialization_ready'
 );
end;
$function$
