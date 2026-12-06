-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_release_code text
CREATE OR REPLACE FUNCTION public.resolve_interpretation_v2(p_analysis jsonb, p_release_code text DEFAULT 'runtime-structural-v1.14'::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select public.normalize_interpretation_output_v2(public.resolve_interpretation_core_v2(p_analysis,p_release_code),p_analysis);
$function$
