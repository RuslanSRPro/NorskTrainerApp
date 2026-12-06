-- live definition (pg_get_functiondef), overloads: 1

-- args: p_analysis jsonb, p_start integer, p_end integer
CREATE OR REPLACE FUNCTION public.clause_build_surface_range_v1(p_analysis jsonb, p_start integer, p_end integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
select string_agg(t->>'surface',' ' order by (t->>'token_index')::integer) from jsonb_array_elements(coalesce(p_analysis#>'{language_graph,tokens}','[]'::jsonb)) t where (t->>'token_index')::integer between p_start and p_end;
$function$
