-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.universal_operator_capability_matrix_v2(p_release_code text DEFAULT 'runtime-structural-v1.30'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
with c as (
 select e.candidate_id,e.runtime_eligible,e.execution_contract#>>'{execution,role}' execution_role,
        public.assess_candidate_activation_readiness_v2(e.candidate_id,p_release_code) readiness,
        (select count(*) from public.grammar_operator_templates_v1 t where t.execution_role=e.execution_contract#>>'{execution,role}' and t.approval_status='approved') approved_templates
 from public.grammar_knowledge_candidate_execution_v e
)
select jsonb_build_object('version','universal-operator-capability-matrix-v2','release_code',p_release_code,
 'summary',jsonb_build_object(
   'total_candidates',count(*),
   'runtime_candidates',count(*) filter(where runtime_eligible),
   'activation_ready',count(*) filter(where readiness->>'readiness_state'='activation_ready'),
   'needs_manifest',count(*) filter(where readiness->>'readiness_state'='needs_manifest'),
   'needs_manifest_with_approved_template',count(*) filter(where readiness->>'readiness_state'='needs_manifest' and approved_templates=1),
   'needs_manifest_without_approved_template',count(*) filter(where readiness->>'readiness_state'='needs_manifest' and approved_templates=0),
   'needs_manifest_with_template_ambiguity',count(*) filter(where readiness->>'readiness_state'='needs_manifest' and approved_templates>1)
 ),
 'role_counts',(select coalesce(jsonb_agg(jsonb_build_object('execution_role',execution_role,'needs_manifest',n,'approved_template_count',approved_templates) order by n desc,execution_role),'[]'::jsonb)
   from (select execution_role,max(approved_templates) approved_templates,count(*) n from c where readiness->>'readiness_state'='needs_manifest' group by execution_role) x)
) from c;$function$
