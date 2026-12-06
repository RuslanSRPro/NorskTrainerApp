-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rule_id uuid
CREATE OR REPLACE FUNCTION public.assess_runtime_rule_execution_v4(p_rule_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; base jsonb; st text; ready boolean; op text; branch text; closure text; blockers jsonb;
begin
 select gr.* into r from public.grammar_rules gr where gr.id=p_rule_id;
 if r.id is null then return jsonb_build_object('status','rule_not_found','rule_id',p_rule_id); end if;
 base:=public.assess_runtime_rule_execution_v3(p_rule_id);
 st:=base->>'execution_status'; ready:=coalesce((base->>'ready_without_runtime_code_change')::boolean,false);
 blockers:=coalesce(base->'upstream_blockers','[]'::jsonb);
 op:=coalesce(r.pattern->>'graph_operation',r.pattern->>'clause_operation'); branch:=r.pattern->>'branch_id'; closure:=base->>'upstream_closure';
 if r.pattern_type='clause_pattern' and op='assign_schema' and r.pattern->>'schema'='B' then
   st:='executable_via_subordinate_clause_foundation_v1'; ready:=true; closure:='subordinate-clause-foundation-v1'; blockers:='[]'::jsonb;
 elsif r.pattern_type='graph_pattern' and op='assign_field' and r.pattern->>'field'='f' then
   st:='executable_via_subordinate_clause_foundation_v1'; ready:=true; closure:='subordinate-clause-foundation-v1'; blockers:='[]'::jsonb;
 elsif r.pattern_type='relative_order' and branch='B' then
   st:='executable_via_subordinate_clause_foundation_v1'; ready:=true; closure:='subordinate-clause-foundation-v1'; blockers:='[]'::jsonb;
 end if;
 return base||jsonb_build_object(
   'version','runtime-rule-execution-assessment-v4','execution_status',st,'upstream_blockers',blockers,
   'ready_without_runtime_code_change',ready,'upstream_closure',closure
 );
end;
$function$
