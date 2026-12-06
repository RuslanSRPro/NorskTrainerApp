-- live definition (pg_get_functiondef), overloads: 1

-- args: p_template_code text, p_release_code text
CREATE OR REPLACE FUNCTION public.plan_scoped_manifest_batch_dry_run_v2(p_template_code text, p_release_code text DEFAULT 'runtime-structural-v1.33'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare tmpl record; arr jsonb:='[]'::jsonb; cc text; cid uuid; a jsonb; allowed int:=0; blocked int:=0;
begin
 select * into tmpl from public.grammar_scoped_operator_templates_v1 where template_code=p_template_code;
 if tmpl.template_code is null then return jsonb_build_object('status','template_not_found','template_code',p_template_code,'write_performed',false); end if;
 foreach cc in array coalesce(tmpl.candidate_codes,array[]::text[]) loop
   select e.candidate_id into cid from public.grammar_knowledge_candidate_execution_v e where e.candidate_code=cc;
   a:=public.assess_scoped_materialization_applicability_v1(cid,p_template_code,p_release_code);
   if coalesce((a->>'materialization_allowed')::boolean,false) then allowed:=allowed+1; else blocked:=blocked+1; end if;
   arr:=arr||jsonb_build_array(a);
 end loop;
 return jsonb_build_object(
  'version','scoped-manifest-batch-dry-run-v2','template_code',p_template_code,'release_code',p_release_code,'write_performed',false,
  'candidate_count',jsonb_array_length(arr),'materialization_allowed_count',allowed,'materialization_blocked_count',blocked,
  'batch_state',case when blocked=0 and allowed>0 then 'materialization_ready' when allowed>0 then 'partially_blocked' else 'blocked_applicability' end,
  'candidates',arr,
  'safety','Every source applicability requirement must map to a runtime-ready canonical fact before manifests may be created.'
 );
end;
$function$
