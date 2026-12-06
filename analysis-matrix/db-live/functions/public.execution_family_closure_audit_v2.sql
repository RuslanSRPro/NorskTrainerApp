-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.execution_family_closure_audit_v2(p_release_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare rid uuid; a jsonb; items jsonb:='[]'::jsonb; total int:=0; ready int:=0; blocked int:=0; unsupported int:=0; patterns int:=0;
begin
 select id into rid from public.grammar_runtime_releases where code=p_release_code;
 if rid is null then return jsonb_build_object('status','release_not_found','release_code',p_release_code); end if;
 for a in
   select public.assess_runtime_rule_execution_v2(rr.rule_id)
   from public.grammar_runtime_release_rules rr where rr.release_id=rid and rr.is_enabled order by rr.rule_id
 loop
   total:=total+1; items:=items||jsonb_build_array(a);
   if coalesce((a->>'ready_without_runtime_code_change')::boolean,false) then ready:=ready+1;
   elsif a->>'execution_status' like 'registered_but%' then blocked:=blocked+1;
   else unsupported:=unsupported+1; end if;
 end loop;
 select count(distinct x->>'pattern_type') into patterns from jsonb_array_elements(items) x;
 return jsonb_build_object('version','execution-family-closure-audit-v2','release_code',p_release_code,'status','audited','items',items,
  'summary',jsonb_build_object('rule_count',total,'pattern_types_covered',patterns,'ready_without_runtime_code_change',ready,'registered_but_blocked',blocked,'unsupported_or_unmapped',unsupported,'bulk_activation_ready',unsupported=0 and blocked=0));
end;
$function$
