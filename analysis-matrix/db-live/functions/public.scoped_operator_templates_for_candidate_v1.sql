-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate_id uuid
CREATE OR REPLACE FUNCTION public.scoped_operator_templates_for_candidate_v1(p_candidate_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce(jsonb_agg(jsonb_build_object(
 'template_code',t.template_code,'execution_role',t.execution_role,'pattern_type',t.pattern_type,'rule_type',t.rule_type,
 'builder_contract',t.builder_contract,'capability_status',t.capability_status,'required_capabilities',t.required_capabilities,
 'approval_status',t.approval_status,'notes',t.notes
) order by t.template_code),'[]'::jsonb)
from public.grammar_knowledge_candidates c
join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
join public.grammar_scoped_operator_templates_v1 t
  on t.execution_role=e.execution_contract#>>'{execution,role}'
 and (cardinality(t.candidate_codes)=0 or e.candidate_code=any(t.candidate_codes))
 and (t.model_type is null or c.digital_model#>>'{model,type}'=t.model_type)
 and (t.semantic_category is null or c.digital_model#>>'{model,semantic_category}'=t.semantic_category)
where c.id=p_candidate_id;
$function$
