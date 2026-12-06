-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.subordinate_clause_foundation_summary_v1(p_release_code text DEFAULT 'runtime-structural-v1.22'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','subordinate-clause-foundation-summary-v1','release_code',p_release_code,
 'contract',public.subordinate_clause_foundation_contract_v1(),
 'connector_inventory',public.subordinate_connector_inventory_v1(),
 'execution',public.audit_execution_family_closure_v4(p_release_code),
 'representative_suite',public.audit_representative_rule_suite_execution_v4('representative-rule-suite-v1'),
 'inheritance',public.validate_runtime_child_release_inheritance_v1(p_release_code,'runtime-structural-v1.21'),
 'current_compiled_set_structurally_closed',(public.audit_execution_family_closure_v4(p_release_code)#>>'{summary,current_compiled_set_structurally_closed}')::boolean,
 'bulk_activation_ready',false,
 'next_layer','Rule Activation Readiness V1'
);
$function$
