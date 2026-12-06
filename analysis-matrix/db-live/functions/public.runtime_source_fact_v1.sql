-- live definition (pg_get_functiondef), overloads: 1

-- args: p_fact_code text
CREATE OR REPLACE FUNCTION public.runtime_source_fact_v1(p_fact_code text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
select coalesce(jsonb_build_object('fact_code',fact_code,'fact_type',fact_type,'payload',payload,'provenance',provenance),'{}'::jsonb) from public.grammar_runtime_source_facts_v1 where fact_code=p_fact_code;
$function$
