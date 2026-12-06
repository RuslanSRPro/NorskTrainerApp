-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.upstream_capability_closure_summary_v1(p_release_code text DEFAULT 'runtime-structural-v1.21'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object('version','upstream-capability-closure-v1','release_code',p_release_code,
 'execution',public.audit_execution_family_closure_v3(p_release_code),
 'representative_suite',public.audit_representative_rule_suite_execution_v3('representative-rule-suite-v1'),
 'agreement_contract',public.agreement_controller_bridge_contract_v1(),
 'clause_field_contract',public.clause_field_model_contract_v1(),
 'next_layer','Subordinate Clause Foundation V1','bulk_activation_ready',false);
$function$
