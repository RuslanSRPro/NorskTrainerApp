-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.rule_activation_readiness_summary_v2(p_release_code text DEFAULT 'runtime-structural-v1.27'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; a jsonb; total int:=0; ready int:=0; manifests int:=0; needs int:=0; nrt int:=0; blocked int:=0; op_only int:=0; invalid int:=0;
begin
 for r in select id from public.grammar_knowledge_candidates order by id loop
   a:=public.assess_candidate_activation_readiness_v2(r.id,p_release_code); total:=total+1;
   case a->>'readiness_state'
    when 'activation_ready' then ready:=ready+1;
    when 'covered_by_validated_manifest' then manifests:=manifests+1;
    when 'needs_manifest' then needs:=needs+1;
    when 'not_runtime_target' then nrt:=nrt+1;
    when 'blocked_by_runtime_capability' then blocked:=blocked+1;
    when 'operator_ready_not_canonical_integrated' then op_only:=op_only+1;
    else invalid:=invalid+1;
   end case;
 end loop;
 return jsonb_build_object('version','rule-activation-readiness-v2','release_code',p_release_code,'status','audited','summary',jsonb_build_object(
  'total_candidates',total,'activation_ready',ready,'covered_by_validated_manifest',manifests,'needs_manifest',needs,
  'not_runtime_target',nrt,'blocked_by_runtime_capability',blocked,'operator_ready_not_canonical_integrated',op_only,'source_invalid',invalid,
  'bulk_activation_ready',false));
end;
$function$
