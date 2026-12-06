-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text
CREATE OR REPLACE FUNCTION public.runtime_hot_path_isolation_summary_v1(p_release_code text DEFAULT 'runtime-structural-v1.32'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_build_object(
 'version','runtime-hot-path-isolation-summary-v1',
 'release_code',p_release_code,
 'contract',public.runtime_hot_path_contract_v1(),
 'hot_path_audit',public.runtime_hot_path_isolation_audit_v1('analyze_text_structural_shadow_v32',64),
 'diagnostic_path_audit',public.runtime_hot_path_isolation_audit_v1('augment_runtime_document_with_offline_diagnostics_v1',64),
 'runtime_overlay',public.subordinate_connector_inventory_v2(p_release_code),
 'source_graph_hash',public.grammar_source_graph_semantic_hash_v1(),
 'inheritance',public.validate_runtime_child_release_inheritance_v1(p_release_code,'runtime-structural-v1.31')
);
$function$
