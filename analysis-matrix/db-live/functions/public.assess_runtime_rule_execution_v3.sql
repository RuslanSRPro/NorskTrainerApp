-- live definition (pg_get_functiondef), overloads: 1

-- args: p_rule_id uuid
CREATE OR REPLACE FUNCTION public.assess_runtime_rule_execution_v3(p_rule_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare r record; base jsonb; st text; blockers jsonb:='[]'::jsonb; ready boolean:=false; operation text; branch text;
begin
 select gr.*,m.execution_phase,m.runtime_family into r
 from public.grammar_rules gr left join public.grammar_runtime_manifests m on m.id=gr.runtime_manifest_id
 where gr.id=p_rule_id;
 if r.id is null then return jsonb_build_object('status','rule_not_found','rule_id',p_rule_id); end if;
 base:=public.assess_runtime_rule_execution_v2(p_rule_id);
 operation:=coalesce(r.pattern->>'graph_operation',r.pattern->>'clause_operation'); branch:=r.pattern->>'branch_id';

 if r.pattern_type in ('candidate_constraint','phrase_pattern','dependency_pattern') then st:=base->>'execution_status'; ready:=coalesce((base->>'ready_without_runtime_code_change')::boolean,false);
 elsif r.pattern_type='clause_pattern' and operation='build_finite_clause' then st:='executable_via_canonical_clause_equivalent'; ready:=true;
 elsif r.pattern_type='clause_pattern' and operation='assign_schema' and r.pattern->>'schema'='A' then st:='executable_via_clause_field_model_v1'; ready:=true;
 elsif r.pattern_type='clause_pattern' and operation='assign_schema' and r.pattern->>'schema'='B' then st:='registered_but_upstream_blocked'; blockers:=jsonb_build_array('subordinate_clause_foundation_v1');
 elsif r.pattern_type='graph_pattern' and operation='assign_role' and r.pattern->>'role'='predicate' then st:='executable_via_canonical_predicate_equivalent'; ready:=true;
 elsif r.pattern_type='graph_pattern' and operation='create_relation' and r.pattern->>'relation'='agreement_controller' then st:='executable_via_agreement_controller_bridge_v1'; ready:=true;
 elsif r.pattern_type='graph_pattern' and operation='assign_field' and r.pattern->>'field'='midfield_adverbial' then st:='executable_via_clause_field_model_v1'; ready:=true;
 elsif r.pattern_type='graph_pattern' and operation='assign_field' and r.pattern->>'field'='f' then st:='registered_but_upstream_blocked'; blockers:=jsonb_build_array('subordinate_clause_foundation_v1');
 elsif r.pattern_type='feature_unification' then st:='executable_via_agreement_controller_bridge_v1'; ready:=true;
 elsif r.pattern_type='relative_order' and branch='A' then st:='executable_via_clause_field_model_v1'; ready:=true;
 elsif r.pattern_type='relative_order' and branch='B' then st:='registered_but_upstream_blocked'; blockers:=jsonb_build_array('subordinate_clause_foundation_v1');
 else st:=coalesce(base->>'execution_status','unsupported'); blockers:=coalesce(base->'upstream_blockers','[]'::jsonb); ready:=coalesce((base->>'ready_without_runtime_code_change')::boolean,false); end if;

 return base||jsonb_build_object('version','runtime-rule-execution-assessment-v3','execution_status',st,'upstream_blockers',blockers,'ready_without_runtime_code_change',ready,
  'upstream_closure',case when ready and st like '%agreement_controller_bridge_v1%' then 'agreement-controller-bridge-v1' when ready and st like '%clause_field_model_v1%' then 'clause-field-model-v1' else null end);
end;
$function$
