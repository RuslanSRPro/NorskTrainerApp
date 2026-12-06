-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.runtime_execution_role_operator_registry_v1(p_release_code text DEFAULT 'runtime-structural-v1.30'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with mapped as (
 select e.execution_contract#>>'{execution,role}' execution_role,
        gr.pattern_type,gr.rule_type,count(distinct gr.id) rule_count
 from public.grammar_knowledge_candidate_execution_v e
 join public.grammar_rule_sources gs on gs.candidate_id=e.candidate_id
 join public.grammar_rules gr on gr.id=gs.grammar_rule_id
 join public.grammar_runtime_release_rules rr on rr.rule_id=gr.id
 join public.grammar_runtime_releases rel on rel.id=rr.release_id
 where rel.code=p_release_code and rr.is_enabled and e.execution_contract#>>'{execution,role}' is not null
 group by 1,2,3
), role_rows as (
 select execution_role,
        jsonb_agg(jsonb_build_object('pattern_type',pattern_type,'rule_type',rule_type,'rule_count',rule_count) order by pattern_type,rule_type) mappings,
        count(distinct pattern_type) pattern_type_count
 from mapped group by execution_role
)
select jsonb_build_object('version','runtime-execution-role-operator-registry-v1','release_code',p_release_code,
 'roles',coalesce(jsonb_agg(jsonb_build_object('execution_role',execution_role,'mapping_status',case when pattern_type_count=1 then 'unique_existing_mapping' else 'multi_pattern_existing_mapping' end,'mappings',mappings) order by execution_role),'[]'::jsonb))
from role_rows;$function$
