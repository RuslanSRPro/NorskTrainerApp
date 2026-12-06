-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_id text
CREATE OR REPLACE FUNCTION public.interpretation_clause_by_predicate_v2(p_analysis jsonb, p_id text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select x from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,clause_build_v1,clauses}','[]'::jsonb)) x
where x->>'predicate_id'=p_id order by x->>'id' limit 1;
$function$
