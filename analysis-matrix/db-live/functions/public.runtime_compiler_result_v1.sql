-- live definition (pg_get_functiondef), overloads: 1

-- args: p_manifest jsonb, p_manifest_code text
CREATE OR REPLACE FUNCTION public.runtime_compiler_result_v1(p_manifest jsonb, p_manifest_code text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select jsonb_strip_nulls(jsonb_build_object(
 'manifest_code',p_manifest_code,
 'runtime_family',p_manifest->>'runtime_family',
 'constraint_strength',p_manifest->>'constraint_strength',
 'capabilities',p_manifest->'capabilities'
));
$function$
