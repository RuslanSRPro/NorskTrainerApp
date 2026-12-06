-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_id text
CREATE OR REPLACE FUNCTION public.dependency_build_predicate_by_id_v2(p_analysis jsonb, p_id text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select p from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,predicate_build_v1,predicates}','[]'::jsonb)) p
where p->>'id'=p_id limit 1;
$function$
