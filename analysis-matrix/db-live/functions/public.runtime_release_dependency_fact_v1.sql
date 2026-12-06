-- live definition (pg_get_functiondef), overloads: 1

-- args: p_release_code text, p_fact_type text, p_fact_key text
CREATE OR REPLACE FUNCTION public.runtime_release_dependency_fact_v1(p_release_code text, p_fact_type text, p_fact_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce(jsonb_agg(jsonb_build_object('fact_type',f.fact_type,'fact_key',f.fact_key,'source_kind',f.source_kind,'provenance',f.provenance) order by f.fact_key,f.source_kind),'[]'::jsonb)
from public.grammar_runtime_release_dependency_facts_v1 f join public.grammar_runtime_releases r on r.id=f.release_id
where r.code=p_release_code and f.is_enabled and f.fact_type=p_fact_type and (p_fact_key is null or f.fact_key=p_fact_key);
$function$
