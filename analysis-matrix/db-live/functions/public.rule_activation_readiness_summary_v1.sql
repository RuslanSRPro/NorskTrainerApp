-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.rule_activation_readiness_summary_v1(p_release_code text DEFAULT 'runtime-structural-v1.23'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; a jsonb; counts jsonb:='{}'::jsonb; role_counts jsonb; total int:=0; ready int:=0; manifest_cov int:=0; needs int:=0; nonruntime int:=0; blocked int:=0; invalid int:=0;
begin
 for r in select id from public.grammar_knowledge_candidates order by id loop
   a:=public.assess_candidate_activation_readiness_v1(r.id); total:=total+1;
   case a->>'state'
    when 'activation_ready' then ready:=ready+1;
    when 'covered_by_validated_manifest' then manifest_cov:=manifest_cov+1;
    when 'needs_manifest' then needs:=needs+1;
    when 'not_runtime_target' then nonruntime:=nonruntime+1;
    when 'blocked_by_runtime_capability' then blocked:=blocked+1;
    else invalid:=invalid+1;
   end case;
 end loop;
 select coalesce(jsonb_agg(jsonb_build_object('role',role,'count',n,'activation_ready',ar,'needs_manifest',nm,'covered_by_validated_manifest',mc) order by n desc,role),'[]'::jsonb)
 into role_counts
 from (
   select coalesce(e.execution_contract#>>'{execution,role}','<none>') role,count(*) n,
     count(*) filter(where (public.assess_candidate_activation_readiness_v1(c.id)->>'state')='activation_ready') ar,
     count(*) filter(where (public.assess_candidate_activation_readiness_v1(c.id)->>'state')='needs_manifest') nm,
     count(*) filter(where (public.assess_candidate_activation_readiness_v1(c.id)->>'state')='covered_by_validated_manifest') mc
   from public.grammar_knowledge_candidates c left join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
   group by 1
 ) q;
 return jsonb_build_object(
   'version','rule-activation-readiness-v1','release_code',p_release_code,'status','audited',
   'summary',jsonb_build_object('total_candidates',total,'activation_ready',ready,'covered_by_validated_manifest',manifest_cov,'needs_manifest',needs,'not_runtime_target',nonruntime,'blocked_by_runtime_capability',blocked,'source_invalid',invalid,'bulk_activation_ready',false),
   'role_breakdown',role_counts,
   'current_compiled_execution',public.audit_execution_family_closure_v4('runtime-structural-v1.22')->'summary',
   'contract',public.rule_activation_readiness_contract_v1()
 );
end;
$function$
