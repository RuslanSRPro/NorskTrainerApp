-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.universal_operator_capability_matrix_v1(p_release_code text DEFAULT 'runtime-structural-v1.30'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with c as (
 select e.candidate_id,e.runtime_eligible,
        public.assess_candidate_operator_capability_v1(e.candidate_id,p_release_code) a,
        public.assess_candidate_activation_readiness_v2(e.candidate_id,p_release_code) r
 from public.grammar_knowledge_candidate_execution_v e
), g as (
 select a->>'capability_state' capability_state,r->>'readiness_state' readiness_state,count(*) n from c group by 1,2
)
select jsonb_build_object('version','universal-operator-capability-matrix-v1','release_code',p_release_code,
 'summary',jsonb_build_object(
   'total_candidates',(select count(*) from c),
   'runtime_candidates',(select count(*) from c where runtime_eligible),
   'operator_mapped',(select count(*) from c where a->>'capability_state'='operator_mapped'),
   'operator_mapping_ambiguous',(select count(*) from c where a->>'capability_state'='operator_mapping_ambiguous'),
   'operator_mapping_missing',(select count(*) from c where a->>'capability_state'='operator_mapping_missing'),
   'activation_ready',(select count(*) from c where r->>'readiness_state'='activation_ready'),
   'needs_manifest',(select count(*) from c where r->>'readiness_state'='needs_manifest')
 ),
 'state_counts',coalesce((select jsonb_agg(jsonb_build_object('capability_state',capability_state,'readiness_state',readiness_state,'count',n) order by capability_state,readiness_state) from g),'[]'::jsonb));$function$
