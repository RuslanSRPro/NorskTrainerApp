-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rule_id uuid
CREATE OR REPLACE FUNCTION public.assess_runtime_rule_execution_v5(p_rule_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; base jsonb;
begin
 select * into r from public.grammar_rules where id=p_rule_id;
 if r.id is null then return jsonb_build_object('status','rule_not_found','rule_id',p_rule_id); end if;
 base:=public.assess_runtime_rule_execution_v4(p_rule_id);
 if r.pattern_type='morphological_inflection' then
   return (base-'reason_code') || jsonb_build_object(
     'status','ready',
     'version','runtime-rule-execution-assessment-v5',
     'execution_status','executable_via_morphological_inflection_operator_v1',
     'ready_without_runtime_code_change',true,
     'upstream_blockers','[]'::jsonb,
     'upstream_closure','morphological-inflection-operator-v1'
   );
 end if;
 return base||jsonb_build_object('version','runtime-rule-execution-assessment-v5');
end;
$function$
