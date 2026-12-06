-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.cross_family_capability_matrix_v1(p_release_code text DEFAULT 'runtime-structural-v1.31'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with c as (
 select e.candidate_id,e.candidate_code,e.runtime_eligible,e.execution_contract#>>'{execution,role}' execution_role,
        public.assess_candidate_activation_readiness_v2(e.candidate_id,p_release_code) readiness,
        public.scoped_operator_templates_for_candidate_v1(e.candidate_id) scoped
 from public.grammar_knowledge_candidate_execution_v e
), x as (
 select *,
   (select count(*) from jsonb_array_elements(scoped) j where j->>'approval_status'='approved' and j->>'capability_status'='ready') scoped_ready,
   (select count(*) from jsonb_array_elements(scoped) j where j->>'capability_status'='blocked') scoped_blocked
 from c
)
select jsonb_build_object(
 'version','cross-family-capability-matrix-v1','release_code',p_release_code,
 'summary',jsonb_build_object(
  'total_candidates',count(*),
  'runtime_candidates',count(*) filter(where runtime_eligible),
  'activation_ready',count(*) filter(where readiness->>'readiness_state'='activation_ready'),
  'needs_manifest',count(*) filter(where readiness->>'readiness_state'='needs_manifest'),
  'needs_manifest_scoped_ready',count(*) filter(where readiness->>'readiness_state'='needs_manifest' and scoped_ready=1),
  'needs_manifest_scoped_blocked',count(*) filter(where readiness->>'readiness_state'='needs_manifest' and scoped_blocked>0),
  'needs_manifest_without_scoped_decision',count(*) filter(where readiness->>'readiness_state'='needs_manifest' and scoped_ready=0 and scoped_blocked=0)
 ),
 'ready_candidates',(select coalesce(jsonb_agg(jsonb_build_object('candidate_code',candidate_code,'execution_role',execution_role,'template',scoped) order by candidate_code),'[]'::jsonb) from x where readiness->>'readiness_state'='needs_manifest' and scoped_ready=1),
 'blocked_candidates',(select coalesce(jsonb_agg(jsonb_build_object('candidate_code',candidate_code,'execution_role',execution_role,'template',scoped) order by candidate_code),'[]'::jsonb) from x where readiness->>'readiness_state'='needs_manifest' and scoped_blocked>0)
) from x;
$function$
