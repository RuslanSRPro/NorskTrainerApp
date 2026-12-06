-- live definition (pg_get_functiondef), overloads: 1

-- args: p_doc jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.apply_compiler_execution_closure_v2(p_doc jsonb, p_release_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select jsonb_set(p_doc,'{document_graph,runtime_build_audit_v2}',public.compiler_execution_closure_summary_v2(p_release_code),true);
$function$
