-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_candidate_code text
CREATE OR REPLACE FUNCTION public.construction_resolution_source_v1(p_release_code text, p_candidate_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce(r.metadata#>array['construction_resolution_compiled_sources',p_candidate_code],'{}'::jsonb)
from public.grammar_runtime_releases r where r.code=p_release_code;
$function$
