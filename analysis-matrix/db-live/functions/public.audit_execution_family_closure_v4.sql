-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.audit_execution_family_closure_v4(p_release_code text DEFAULT 'runtime-structural-v1.22'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare rid uuid; a jsonb; items jsonb:='[]'::jsonb; total int:=0; readyc int:=0; blocked int:=0; unsupported int:=0;
begin
 for rid in select rr.rule_id from public.grammar_runtime_releases rel join public.grammar_runtime_release_rules rr on rr.release_id=rel.id where rel.code=p_release_code and rr.is_enabled order by rr.rule_id loop
   a:=public.assess_runtime_rule_execution_v4(rid); total:=total+1;
   if coalesce((a->>'ready_without_runtime_code_change')::boolean,false) then readyc:=readyc+1;
   elsif a->>'execution_status'='registered_but_upstream_blocked' then blocked:=blocked+1; else unsupported:=unsupported+1; end if;
   items:=items||jsonb_build_array(a);
 end loop;
 return jsonb_build_object('version','execution-family-closure-audit-v4','status','audited','release_code',p_release_code,'items',items,
  'summary',jsonb_build_object('rule_count',total,'ready_without_runtime_code_change',readyc,'registered_but_blocked',blocked,'unsupported_or_unmapped',unsupported,
    'current_compiled_set_structurally_closed',total>0 and readyc=total and blocked=0 and unsupported=0,
    'bulk_activation_ready',false,'remaining_blocker',case when blocked=0 then null else 'unknown' end));
end;
$function$
