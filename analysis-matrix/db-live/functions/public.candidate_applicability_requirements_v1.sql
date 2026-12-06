-- live definition (pg_get_functiondef), overloads: 1

-- args: p_candidate_id uuid
CREATE OR REPLACE FUNCTION public.candidate_applicability_requirements_v1(p_candidate_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with c as (
 select c.id,e.candidate_code,coalesce(c.extracted_payload->'details','{}'::jsonb) details
 from public.grammar_knowledge_candidates c join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
 where c.id=p_candidate_id
), r as (
 select ar.requirement_code,ar.required_runtime_capability,ar.canonical_fact_path,ar.status,ar.notes
 from c cross join public.grammar_applicability_requirement_registry_v1 ar
 where
   (ar.source_selector ? 'candidate_code' and ar.source_selector->>'candidate_code'=c.candidate_code)
   or
   (ar.source_selector ? 'details_path'
    and c.details->>(ar.source_selector->>'details_path')=ar.source_selector->>'equals')
)
select jsonb_build_object(
 'version','candidate-applicability-requirements-v1',
 'candidate_id',p_candidate_id,
 'requirements',coalesce((select jsonb_agg(jsonb_build_object('requirement_code',requirement_code,'required_runtime_capability',required_runtime_capability,'canonical_fact_path',canonical_fact_path,'status',status,'notes',notes) order by requirement_code) from r),'[]'::jsonb),
 'requirement_count',(select count(*) from r),
 'blocked_requirement_count',(select count(*) from r where status='blocked'),
 'all_requirements_runtime_ready',not exists(select 1 from r where status<>'ready')
);
$function$
