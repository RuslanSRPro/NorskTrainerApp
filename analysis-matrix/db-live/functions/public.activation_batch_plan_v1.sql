-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.activation_batch_plan_v1(p_release_code text DEFAULT 'runtime-structural-v1.24'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with scoped as (
  select c.id as candidate_id,
         e.candidate_code,
         c.title,
         c.source_section,
         coalesce(e.execution_contract#>>'{execution,role}','<none>') as execution_role,
         coalesce(m.model_type,'<none>') as model_type,
         coalesce(m.model_subtype,'<none>') as model_subtype
  from public.grammar_knowledge_candidates c
  join public.grammar_knowledge_candidate_execution_v e on e.candidate_id=c.id
  left join public.grammar_knowledge_candidate_model_v m on m.candidate_id=c.id
  where c.status in ('verified','source_verified')
    and e.runtime_eligible
    and not exists(select 1 from public.grammar_rule_sources gs where gs.candidate_id=c.id)
    and not exists(
      select 1 from public.grammar_runtime_manifests rm
      where rm.authoring_status='validated' and (
        rm.primary_candidate_id=c.id or exists(select 1 from public.grammar_runtime_manifest_sources ms where ms.manifest_id=rm.id and ms.candidate_id=c.id)
      )
    )
), tagged as (
  select s.*,
         public.activation_program_family_v1(s.execution_role,s.candidate_code,s.model_type) as program_family
  from scoped s
), grouped as (
  select program_family, execution_role,
         public.activation_batch_priority_v1(program_family) as priority,
         count(*)::int as candidate_count,
         count(distinct model_type)::int as model_type_count,
         count(distinct model_subtype)::int as model_subtype_count,
         (array_agg(candidate_code order by candidate_code))[1:8] as sample_candidate_codes
  from tagged
  group by program_family, execution_role
), fam as (
  select program_family,
         public.activation_batch_priority_v1(program_family) as priority,
         count(*)::int as candidate_count,
         count(distinct execution_role)::int as operator_batch_count
  from tagged group by program_family
)
select jsonb_build_object(
 'version','activation-batch-planning-v1',
 'release_code',p_release_code,
 'activation_allowed',false,
 'summary',jsonb_build_object(
   'candidate_count',(select count(*) from tagged),
   'program_family_count',(select count(*) from fam),
   'operator_batch_count',(select count(*) from grouped),
   'distinct_execution_roles',(select count(distinct execution_role) from tagged),
   'singleton_operator_batches',(select count(*) from grouped where candidate_count=1),
   'largest_operator_batch',(select coalesce(max(candidate_count),0) from grouped)
 ),
 'program_families',coalesce((select jsonb_agg(jsonb_build_object(
    'program_family',program_family,'priority',priority,'candidate_count',candidate_count,'operator_batch_count',operator_batch_count,
    'activation_policy','materialize only in child pilot after dedicated operator contract + golden + comparator'
  ) order by priority,program_family) from fam),'[]'::jsonb),
 'operator_batches',coalesce((select jsonb_agg(jsonb_build_object(
    'batch_id','abp1:'||program_family||':'||execution_role,
    'program_family',program_family,'execution_role',execution_role,'priority',priority,
    'candidate_count',candidate_count,'model_type_count',model_type_count,'model_subtype_count',model_subtype_count,
    'sample_candidate_codes',to_jsonb(sample_candidate_codes),
    'materialization_status','planned',
    'activation_status','not_allowed_v1'
  ) order by priority,candidate_count desc,execution_role) from grouped),'[]'::jsonb)
)
$function$
